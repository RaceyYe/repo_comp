# Config validation, containers, and the lists of folders to pack / archives to unpack.
import re
from pathlib import Path

from snakemake.exceptions import WorkflowError
from snakemake.io import IOFile
from snakemake.logging import logger
from snakemake.utils import min_version, validate

min_version("9.27")

validate(config, schema="../schemas/config.schema.yaml", set_default=True)

HASH = config["hash"]
LOGS = config["logdir"]
FORMAT = config["pack"]["format"]
PACK_OUT = config["pack"]["outdir"]
UNPACK_OUT = config["unpack"]["outdir"]
SCRIPTS = Path(workflow.basedir) / "scripts"

if FORMAT == "tar.gz" and (config["pack"]["level"] or 1) > 9:
    raise WorkflowError("pack.level: tar.gz allows 1-9")

# Built by workflow/containers/build.sh.
IMAGE_VERSION = {"pack": "0.2.0", "unpack": "0.1.0"}


def container_for(name):
    return config["containers"][name] or f"docker-daemon:local/repocomp-{name}:{IMAGE_VERSION[name]}"


wildcard_constraints:
    name=r"[^/]+",
    algo=r"sha256|md5",


def read_folders():
    """pack.folders -> {archive name: {path, blacklist}}."""
    out = {}
    for f in config["pack"]["folders"]:
        f = {"path": f} if isinstance(f, str) else f
        path = Path(f["path"]).expanduser().resolve()
        name = f.get("name", path.name)
        if not re.fullmatch(r"[^/\\\n{}.-][^/\\\n{}]*", name):
            raise WorkflowError(
                f"pack.folders: {name!r} cannot be an archive name; set `name:` for {path} "
                "(no / \\ { }, no leading . or -)"
            )
        if name in out:
            raise WorkflowError(f"pack.folders: two folders are named {name!r}; set `name:` for one")
        if Path(PACK_OUT).resolve().is_relative_to(path):
            raise WorkflowError(f"pack.outdir ({PACK_OUT}) lies inside the packed folder {path}")
        out[name] = {"path": str(path), "blacklist": f.get("blacklist", config["pack"]["blacklist"])}
    return out


FOLDERS = read_folders()


def pack_targets(wildcards):
    if not FOLDERS:
        raise WorkflowError("nothing to pack: set pack.folders in config/config.yaml")
    out = []
    settings = workflow.dag_settings
    force = settings.forceall or {"hash_files", "pack_folder"}.intersection(settings.forcerun)
    for name, f in FOLDERS.items():
        done = f"{PACK_OUT}/{name}/{name}.verified.txt"
        # A packed folder may have been deleted since: keep its archive and do not try again.
        if not Path(f["path"]).is_dir():
            if not Path(done).exists():
                raise WorkflowError(f"pack.folders: {f['path']} is not a folder")
            logger.warning(f"{f['path']} no longer exists; keeping its archive {PACK_OUT}/{name}")
            continue
        # The previous workflow recorded different inputs for the report. That
        # metadata change alone must never cause an existing backup to be replaced.
        if not force and Path(done).is_file() and workflow.persistence.rule(IOFile(done)) == "verify_parts":
            logger.warning(f"Keeping legacy archive {PACK_OUT}/{name}. Repack with --forcerun hash_files.")
            continue
        out.append(done)
    return out


def read_archives(folders=None):
    """unpack.archives -> {archive name: (folder, hash algorithm)}, from <name>.parts.<algo>."""
    if folders is None:
        folders = config["unpack"]["archives"]
    if not folders:
        raise WorkflowError("nothing to unpack: set unpack.archives in config/config.yaml")
    out = {}
    for a in folders:
        folder = Path(a).expanduser().resolve()
        found = [p for algo in ("sha256", "md5") for p in folder.glob(f"*.parts.{algo}")]
        if len(found) != 1:
            raise WorkflowError(f"unpack.archives: expected one *.parts.sha256|md5 in {folder}, found {len(found)}")
        name, algo = found[0].name.rsplit(".parts.", 1)
        if name in out:
            raise WorkflowError(f"unpack.archives: two archives are named {name!r}; unpack them separately")
        out[name] = (folder, algo)
    return out


def archive_file(kind):
    """Input function: the archive's <name>.<kind>.<algo> hash file."""

    def get(wildcards):
        archives = read_archives()
        if wildcards.name not in archives:
            raise WorkflowError(f"{wildcards.name} is not in unpack.archives")
        folder, algo = archives[wildcards.name]
        if kind == "parts":
            return checked_manifest(folder, wildcards.name, algo)
        return str(folder / f"{wildcards.name}.{kind}.{algo}")

    return get


def packed_folders():
    return [Path(PACK_OUT) / name for name in FOLDERS]


def checked_manifest(folder, name, algo, *, check_files=False):
    """Check the structure even for an empty or truncated parts manifest."""
    manifest = folder / f"{name}.parts.{algo}"
    with manifest.open() as records:
        entries = [line.rstrip("\n").partition("  ")[2] for line in records]
    if len(entries) < 2 or entries[-1] != f"{name}.files.{algo}":
        raise WorkflowError(f"Invalid archive manifest: {manifest}")
    parts = entries[:-1]
    part_pattern = re.compile(re.escape(name) + r"\.tar\.(gz|zst)\.part-[a-z]+")
    if not all(map(part_pattern.fullmatch, parts)) or parts != sorted(set(parts)):
        raise WorkflowError(f"Invalid or unordered part names: {manifest}")
    if check_files:
        for entry in entries:
            if not (folder / entry).is_file():
                raise WorkflowError(f"Missing archive file: {folder / entry}")
    return str(manifest)


def verify_manifests(wildcards):
    folders = config["unpack"]["archives"] or packed_folders()
    return [checked_manifest(folder, name, algo) for name, (folder, algo) in read_archives(folders).items()]
