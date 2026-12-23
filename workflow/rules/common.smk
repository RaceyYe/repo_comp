# Config validation, containers, and the lists of folders to pack / archives to unpack.
import re
from pathlib import Path

from snakemake.exceptions import WorkflowError
from snakemake.logging import logger
from snakemake.utils import min_version, validate

min_version("9.0")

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
IMAGE_VERSION = "0.1.0"


def container_for(name):
    return config["containers"][name] or f"docker-daemon:local/repocomp-{name}:{IMAGE_VERSION}"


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
    for name, f in FOLDERS.items():
        done = f"{PACK_OUT}/{name}/{name}.verified.txt"
        # A packed folder may have been deleted since: keep its archive and do not try again.
        if not Path(f["path"]).is_dir():
            if not Path(done).exists():
                raise WorkflowError(f"pack.folders: {f['path']} is not a folder")
            logger.warning(f"{f['path']} no longer exists; keeping its archive {PACK_OUT}/{name}")
            continue
        out.append(done)
    return out


def read_archives():
    """unpack.archives -> {archive name: (folder, hash algorithm)}, from <name>.parts.<algo>."""
    if not config["unpack"]["archives"]:
        raise WorkflowError("nothing to unpack: set unpack.archives in config/config.yaml")
    out = {}
    for a in config["unpack"]["archives"]:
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
        return str(folder / f"{wildcards.name}.{kind}.{algo}")

    return get
