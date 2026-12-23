# repo_comp

Snakemake pipeline with two functions, each in its own Apptainer container:

| Target | What it does | Image |
|---|---|---|
| `pack` | hash every file → `tar \| zstd \| split` → hash the parts → read the parts back and check them | `local/repocomp-pack:0.1.0` |
| `unpack` | check the parts → join, decompress, untar → check every restored file | `local/repocomp-unpack:0.1.0` |

## Setup (once)

```bash
uv sync
workflow/containers/build.sh      # both images, FROM local/base-conda:u24
```

## Pack

Set `pack.folders` in `config/config.yaml`, then:

```bash
uv run snakemake -n pack          # dry-run
uv run snakemake pack
# or without editing the config:
uv run snakemake pack --config 'pack={folders: [/mnt/e/some/stale_repo], outdir: /mnt/e/archives}'
```

Result, in `<pack.outdir>/<name>/`:

```
stale_repo.files.sha256           hash of every file, taken before packing
stale_repo.tar.zst.part-aa, -ab … parts of split_size (default 3500MB = 3.5 × 10⁹ bytes)
stale_repo.parts.sha256           hashes of the parts and of stale_repo.files.sha256
stale_repo.verified.txt           written after the parts were read back and matched
```

Keep all of these together. `hash: md5` and `format: tar.gz` are the alternatives.

**Blacklist**: a text file with one path per line, relative to the packed folder
(`config/blacklist.example.txt`). A folder blocks everything in it. Paths are literal, without
wildcards. A line that matches nothing gives a warning. Set it per folder, or as
`pack.blacklist` for all of them.

Good to know:

- Packing fails if files change between hashing and the end of `tar`.
- Later edits to a packed folder are not noticed. Repack with `--forcerun hash_files`.
- If a packed folder has been deleted, its archive is kept and the folder is skipped.
- Symbolic links are stored as links; their targets are not packed. Sockets are left out.

## Unpack

List the archive folders in `unpack.archives`, then:

```bash
uv run snakemake unpack
```

The folder appears under its original name in `unpack.outdir` only after all its files match.
An existing folder is never overwritten. To restore again after deleting a restored folder, add
`--forcerun unpack_archive`.

Without this pipeline, inside an archive folder:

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

`.test/run_tests.sh [folder for test data]` runs round trips, damaged and missing parts, changes
while packing, and write errors on small generated folders (about a minute).
