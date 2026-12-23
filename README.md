# repo_comp

Snakemake workflow for packing, checking and restoring split archives with Apptainer.

| Target | What it does | Image |
|---|---|---|
| `pack` | hash files → `tar \| zstd \| split` → verify parts and archived contents → publish | `local/repocomp-pack:0.2.0` |
| `verify` | recheck every part and the file manifest without restoring files | `local/repocomp-unpack:0.1.0` |
| `unpack` | check the parts → join, decompress, untar → check every restored file | `local/repocomp-unpack:0.1.0` |

## Setup (once)

```bash
uv sync
workflow/containers/build.sh      # both images, FROM local/base-conda:u24
```

When upgrading from 0.1.0, run `workflow/containers/build.sh pack` to get the Python
stream verifier. Existing archives remain readable. To replace an older archive with
a newly verified copy, run `uv run snakemake pack --forcerun hash_files`.

## Pack

Set `pack.folders` in `config/config.yaml` and run the following commands.

```bash
uv run snakemake -n pack          # dry-run
uv run snakemake pack
# or without editing the config:
uv run snakemake pack --config 'pack={folders: [/mnt/e/some/stale_repo], outdir: /mnt/e/archives}'
```

The archive lives in `<pack.outdir>/<name>/`.

```
stale_repo.files.sha256           hash of every file, taken before packing
stale_repo.tar.zst.part-aa, -ab … parts of split_size (default 3500MB = 3.5 × 10⁹ bytes)
stale_repo.parts.sha256           hashes of the parts and of stale_repo.files.sha256
stale_repo.verified.txt           results of the part and archived content checks
```

Keep all of these together. `hash: md5` and `format: tar.gz` are the alternatives.

**Blacklist** entries go in a text file, one path per line relative to the packed folder
(`config/blacklist.example.txt`). A folder blocks everything in it. Paths are literal, without
wildcards. A line that matches nothing gives a warning. Set it per folder, or as
`pack.blacklist` for all of them. Repeated slashes and `.` components are normalized.
Absolute paths and `..` components are rejected.

### How packing protects existing data

Pack a quiet folder. One scan supplies the list for tar and the initial file hashes.
The workflow compares the inventory again after tar finishes, including directory
entries and change times. It checks each part on disk, then decompresses the archive
as a stream to compare file contents against the original hashes. This second read
needs no extra space for an extracted copy. Symlinks are stored as links. Sockets
are omitted.

Repacking needs space for both generations until verification succeeds. Keep each
archive directory dedicated to its archive. Repacking stops if it finds unrelated
entries. A successful replacement retires the previous parts and manifests, including
when you change the hash algorithm.

The workflow swaps directories atomically where supported. On filesystems without
directory exchange, it moves the old archive aside and rolls back if the second
rename fails. If interrupted between those renames, look under
`<pack.outdir>/.repo_comp.pack.*/previous/` for the old archive.

Later source edits require `--forcerun hash_files`. If the source has been deleted,
the workflow keeps its archive. A cached `pack` checks that listed files still exist.

## Verify

```bash
uv run snakemake verify
```

Every invocation reads and hashes all parts and the file manifest. It uses
`unpack.archives` when set, otherwise the archive directories for `pack.folders`.
It works after the sources have been removed. To test full recovery, run `unpack`
into an empty destination and compare the restored folder before deleting the original.

## Unpack

List the archive folders in `unpack.archives` and run the following command.

```bash
uv run snakemake unpack
```

The folder appears under its original name in `unpack.outdir` only after all its files match.
An existing folder is never overwritten. To restore again after deleting a restored folder, add
`--forcerun unpack_archive`.

For manual recovery, run these commands inside an archive folder.

```bash
sha256sum -c stale_repo.parts.sha256
mkdir -p ~/restore && cat stale_repo.tar.zst.part-* | zstd -dc | tar -xf - -C ~/restore
archive=$PWD; cd ~/restore && sha256sum -c --quiet "$archive/stale_repo.files.sha256"
```

## Containers

- `profiles/default` binds `/mnt` and `/home`. For folders elsewhere, add a bind with
  `--apptainer-args "--cleanenv --bind /mnt,/home,/other"`.
- On a machine without Docker, copy a SIF file and set `containers.unpack` to its path:
  `apptainer build repocomp-unpack.sif docker-daemon:local/repocomp-unpack:0.1.0`

## Tests

`.test/run_tests.sh [folder for test data]` checks round trips, damaged and missing parts,
source changes, write errors, hash changes and rollback on small generated folders.
