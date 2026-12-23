#!/usr/bin/env bash
# End-to-end tests on small generated folders; the cases run in parallel, each in its own folder.
#   .test/run_tests.sh [parent folder for the test data, default: $TMPDIR or /tmp]
# Needs the images (workflow/containers/build.sh). Logs are kept if a case fails.
set -uo pipefail
cd "$(dirname "$(readlink -f "$0")")/.."
ROOT=$PWD
WORK=$(mktemp -d "${1:-${TMPDIR:-/tmp}}/repo_comp_test.XXXXXX")
S=$ROOT/workflow/scripts

smk() {   # case-folder snakemake-args...
  local d=$1; shift
  uv run --no-sync snakemake --directory "$d" --configfile "$d/config.yaml" --cores 3 \
    --apptainer-prefix "$ROOT/.snakemake/singularity" "$@"
}
check() { if "${@:2}"; then echo "  ok: $1"; else echo "  FAILED: $1"; return 1; fi; }
fails() { ! "$@"; }

fixture() {   # folder
  mkdir -p "$1"/{data/raw,data/keep,empty,.venv/lib,'odd [x]'}
  head -c 5000000 /dev/urandom > "$1/data/raw/random.bin"
  seq 200000 > "$1/data/keep/numbers.txt"
  echo secret > "$1/.venv/lib/blocked.txt"
  echo a > "$1/odd [x]/star*.txt"; echo b > "$1/odd [x]/star_kept.txt"
  echo c > "$1/new"$'\n'"line"; echo d > "$1/-dash"; : > "$1/zero"
  ln "$1/-dash" "$1/hardlink"
  echo backslash > "$1/literal\n"
  echo '#!/bin/sh' > "$1/run.sh"; chmod 750 "$1/run.sh"
  ln -s data/keep/numbers.txt "$1/link"; ln -s nowhere "$1/broken"
  touch -d '2020-01-02 03:04:05.123456789' "$1/zero"
}
meta() { (cd "$1" && find . ! -type d -printf '%p %y %m %s %T@ %l\n' | sort); }

case_zst_sha256() {
  local d=$1 p="$1/results/packed/repo" src
  src=$d/src/repo; fixture "$src"
  printf '# comment\r\n./.venv/\r\nodd [x]//./star*.txt\r\nnot_there' > "$d/block.txt"
  cat > "$d/config.yaml" <<C
pack: {split_size: 1MB, blacklist: $d/block.txt, folders: [$src]}
unpack: {archives: [$p]}
C
  smk "$d" pack || return 1
  check "several parts, 1 MB each" test "$(stat -c %s "$p/repo.tar.zst.part-aa")" = 1000000 -a -e "$p/repo.tar.zst.part-af" || return 1
  check "unmatched blacklist line is reported" grep -q "not_there' matches nothing" "$d/logs/pack/repo.hash_files.log" || return 1
  mkdir -p "$d/results/unpacked/.repo.partial"
  echo unrelated > "$d/results/unpacked/.repo.partial/keep"
  smk "$d" unpack || return 1
  check "pre-existing partial directory preserved" grep -qx unrelated "$d/results/unpacked/.repo.partial/keep" || return 1
  cp -a "$src" "$d/expected"; rm -r "$d/expected/.venv" "$d/expected/odd [x]/star*.txt"
  check "restored content" diff -r --no-dereference "$d/expected" "$d/results/unpacked/repo" || return 1
  check "restored modes, mtimes, links" diff <(meta "$d/expected") <(meta "$d/results/unpacked/repo") || return 1
  check "manual recovery without the pipeline" bash -c "cd '$p' && sha256sum -c --quiet repo.parts.sha256 && mkdir '$d/manual' &&
    cat repo.tar.zst.part-* | zstd -dc | tar -xf - -C '$d/manual' && cd '$d/manual' && sha256sum -c --quiet '$p/repo.files.sha256'" || return 1
  check "an existing folder is not overwritten" fails smk "$d" unpack --forcerun unpack_archive || return 1
  check "existing folder untouched" diff -r --no-dereference "$d/expected" "$d/results/unpacked/repo" || return 1
  rm -r "$src"
  smk "$d" pack || return 1
  check "independent verification without original" smk "$d" verify || return 1
  check "archive kept after the source is deleted" test -e "$p/repo.parts.sha256" -a -e "$p/repo.tar.zst.part-aa"
}

case_gz_md5() {
  local d=$1
  fixture "$d/src/my repo"
  cat > "$d/config.yaml" <<C
hash: md5
pack: {format: tar.gz, level: 9, split_size: 2M, folders: [{path: "$d/src/my repo", name: renamed}]}
unpack: {archives: [$d/results/packed/renamed]}
C
  smk "$d" pack && smk "$d" unpack || return 1
  check "restored content" diff -r --no-dereference "$d/src/my repo" "$d/results/unpacked/my repo"
}

case_repack() {
  local d=$1 name=repo.part-1
  local src="$d/src/$name" p="$d/results/packed/$name"
  mkdir -p "$src"
  echo original > "$src/file"
  echo "pack: {folders: [$src]}" > "$d/config.yaml"
  smk "$d" pack || return 1
  check "verify defaults to pack folders" smk "$d" verify || return 1
  echo changed > "$src/file"
  echo unrelated > "$p/other.part-aa"
  cp -a "$p" "$d/before"
  check "refuse to delete unrelated entries" fails smk "$d" pack --forcerun hash_files || return 1
  check "failure occurred during publication" grep -q "other.part-aa" "$d/logs/pack/$name.pack_folder.log" || return 1
  check "failed repack leaves prior archive intact" diff -r "$d/before" "$p" || return 1
  rm "$p/other.part-aa"
  echo "hash: md5" >> "$d/config.yaml"
  smk "$d" pack || return 1
  check "old manifests retired" test ! -e "$p/$name.parts.sha256" -a ! -e "$p/$name.files.sha256" || return 1
  check "new manifests published" test -e "$p/$name.parts.md5" -a -e "$p/$name.files.md5" || return 1
  echo "unpack: {archives: [$p]}" >> "$d/config.yaml"
  smk "$d" unpack || return 1
  check "new generation restores after algorithm change" diff -r "$src" "$d/results/unpacked/$name"
}

damaged() {   # case-folder damage-command
  local d=$1; fixture "$d/src/repo"
  cat > "$d/config.yaml" <<C
pack: {split_size: 1MB, folders: [$d/src/repo]}
unpack: {archives: [$d/results/packed/repo]}
C
  smk "$d" pack || return 1
  smk "$d" verify || return 1
  (cd "$d/results/packed/repo" && eval "$2")
  check "verify rechecks damaged archive" fails smk "$d" verify || return 1
  if [[ $3 == part-af ]]; then
    check "cached pack detects missing part" fails smk "$d" pack || return 1
  fi
  check "unpack fails" fails smk "$d" unpack || return 1
  check "log names the bad file" grep -q "$3" "$d/logs/unpack/repo.verify_archive.log" || return 1
  check "nothing restored" test ! -e "$d/results/unpacked/repo"
}
case_corrupt_part() { damaged "$1" 'printf XXXX | dd of=repo.tar.zst.part-ac bs=1 seek=500 conv=notrunc status=none' 'part-ac: FAILED'; }
case_missing_part() { damaged "$1" 'rm repo.tar.zst.part-af' 'part-af'; }

case_scripts() {   # failures that are awkward to provoke through Snakemake
  local d=$1; local src=$d/src/repo; fixture "$src"; mkdir "$d/out"; cd "$d" || return 1
  hash() { bash "$S/hash_files.sh" --source "$src" --blacklist "${1:-}" --algo sha256 --threads 2 --manifest m.files.sha256 --list l --stat s; }
  pack() { bash "$S/pack_folder.sh" --source "$src" --blacklist "" --list l --stat s --manifest m.files.sha256 --name repo \
             --format tar.zst --level default --split-size 1MB --algo sha256 --threads 2 --out out/repo.parts.sha256; }
  # Add a file immediately after find has enumerated the original entries.
  # With separate path and stat scans, this used to produce a silent omission.
  find() { command find "$@" && touch ./repo/late-file; }
  export -f find
  hash || return 1
  unset -f find
  check "file added after enumeration is caught" fails pack || return 1
  hash || return 1
  echo more >> "$src/data/keep/numbers.txt"
  check "change after hashing is caught" fails pack || return 1
  check "no parts left behind" test -z "$(ls -A out)" || return 1
  hash || return 1
  mkdir "$src/new-empty-directory"
  check "added directory is caught" fails pack || return 1
  hash || return 1
  touch -r "$src/-dash" saved-time
  echo e > "$src/-dash"
  touch -r saved-time "$src/-dash"
  # Simulate storage where stat cannot distinguish writes of equal size.
  bash "$S/list_files.sh" --source "$src" --blacklist "" > s || return 1
  check "archive content mismatch is caught" fails pack > mismatch.log 2>&1 || return 1
  check "rejected by streamed file check" grep -q 'content mismatch' mismatch.log || return 1
  check "no report or parts published" test -z "$(ls -A out)" || return 1
  hash || return 1
  check "write error (file size limit) is caught" fails bash -c "trap '' XFSZ; ulimit -f 500; $(declare -f pack); src='$src' S='$S'; pack" || return 1
  check "no parts left behind" test -z "$(ls -A out)" || return 1
  echo ../other > b; check "blacklist path outside the folder is refused" fails hash b || return 1
  : > b; check "empty blacklist works" hash b
}

python3 .test/test_publish.py || exit 1

# Convert the images once, so that the parallel cases do not race for it.
mkdir -p .snakemake/singularity
declare -A versions=([pack]=0.2.0 [unpack]=0.1.0)
for i in pack unpack; do
  uri="docker-daemon:local/repocomp-$i:${versions[$i]}"
  sif=.snakemake/singularity/$(printf %s "$uri" | md5sum | cut -d' ' -f1).simg
  [[ -f $sif ]] || apptainer build "$sif" "$uri" > "$WORK/$i.sif.log" 2>&1 &
done
wait

declare -A pid
for c in zst_sha256 gz_md5 repack corrupt_part missing_part scripts; do
  mkdir "$WORK/$c"
  "case_$c" "$WORK/$c" > "$WORK/$c.log" 2>&1 & pid[$c]=$!
done
bad=0
for c in "${!pid[@]}"; do
  if wait "${pid[$c]}"; then echo "PASS $c"; else echo "FAIL $c ($WORK/$c.log)"; bad=1; fi
  grep -E '^  (ok|FAILED):' "$WORK/$c.log"
done
((bad)) || rm -rf "$WORK"
exit $bad
