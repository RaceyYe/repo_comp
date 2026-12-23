#!/usr/bin/env bash
# Check files against a hash manifest (the algorithm is its extension: .sha256 or .md5).
#   verify_hashes.sh --manifest FILE --threads N --report OUT|"" [--dir DIR]
# Paths in the manifest are relative to DIR (default: the manifest's folder).
[[ " $* " == *" --dir"[\ =]* ]] || set -- "$@" --dir ""
source "$(dirname "$(readlink -f "$0")")/common.sh"
parse_args "manifest threads report dir" "$@"

[[ -f $manifest ]] || die "$manifest not found"
algo=${manifest##*.}
[[ $algo == sha256 || $algo == md5 ]] || die "$manifest: expected a .sha256 or .md5 file"
manifest=$(realpath "$manifest")
n=$(wc -l < "$manifest")
batch=$((n / (threads * 4) + 1)); ((batch <= 256)) || batch=256

export ALGO=$algo
(
  cd "${dir:-$(dirname "$manifest")}"
  xargs -r -d '\n' -n "$batch" -P "$threads" \
    bash -c 'printf "%s\n" "$@" | "${ALGO}sum" --check --strict --quiet -' _ < "$manifest"
) || die "$(basename "$manifest"): some files are missing or do not match (listed above)"

msg="$(basename "$manifest"): all $n files match ($algo)"
say "$msg"
[[ -z $report ]] || say "$msg" > "$report"
