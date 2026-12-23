#!/usr/bin/env bash
# Build the rule images FROM local/base-conda:u24 (/mnt/e/Claude/docker/base-images).
#   workflow/containers/build.sh [pack|unpack ...]      default: both
# Tags must match container_for() in workflow/rules/common.smk.
set -euo pipefail
cd "$(dirname "$(readlink -f "$0")")/../.."

declare -A versions=([pack]=0.2.0 [unpack]=0.1.0)

# Snakemake caches each image as .snakemake/singularity/<md5 of the URI>.simg and never
# re-converts it, so a rebuilt tag would keep running the old SIF: drop it.
drop_stale_sif() {
  local sif
  sif=".snakemake/singularity/$(printf '%s' "docker-daemon:$1" | md5sum | cut -d' ' -f1).simg"
  if [[ -f $sif ]]; then rm -f "$sif" && echo "removed stale $sif ($1)"; fi
}

targets=("$@"); ((${#targets[@]})) || targets=(pack unpack)
for t in "${targets[@]}"; do
  case "$t" in
    pack|unpack) ;;
    *) echo "usage: $0 [pack|unpack ...]" >&2; exit 1 ;;
  esac
  tag="local/repocomp-$t:${VERSION:-${versions[$t]}}"
  docker build -f "workflow/containers/$t.Dockerfile" -t "$tag" workflow/envs
  drop_stale_sif "$tag"
  docker run --rm "$tag" bash -c \
    'type tar zstd pigz split sha256sum; tar --version | head -1; zstd --version; pigz --version' 2>&1 | sed "s/^/  [$t] /"
done
docker images --filter=reference='local/repocomp-*'
