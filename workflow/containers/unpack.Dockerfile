# syntax=docker/dockerfile:1
# The unpack rules: GNU tar + zstd + pigz from workflow/envs/unpack.yaml (the same file the rules'
# conda: directive names). coreutils (split, sha256sum, md5sum) and findutils come from the base.
# Build context = workflow/envs/. Build through workflow/containers/build.sh.
ARG BASE_CONDA=local/base-conda:u24
FROM ${BASE_CONDA}

COPY unpack.yaml /tmp/env.yaml
RUN micromamba install -y -n base -f /tmp/env.yaml \
 && conda-slim \
 && rm /tmp/env.yaml

USER app
