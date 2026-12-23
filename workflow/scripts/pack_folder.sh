#!/usr/bin/env bash
# Stage, verify and publish a complete archive alongside the destination.
#   pack_folder.sh --source DIR --blacklist FILE|"" --list FILE --stat FILE --manifest FILE
#                  --name NAME --format tar.zst|tar.gz --level N|default --split-size SIZE
#                  --algo sha256|md5 --threads N --out NAME.parts.ALGO
here=$(dirname "$(readlink -f "$0")")
source "$here/common.sh"
parse_args "source blacklist list stat manifest name format level split-size algo threads out" "$@"

flag=(); [[ $level == default ]] || flag=("-$level")
case "$format" in
  tar.zst) compress=(zstd -q -c "-T$threads" "${flag[@]}"); decompress=(zstd -q -dc) ;;
  tar.gz)  compress=(pigz -c -p "$threads" "${flag[@]}"); decompress=(pigz -dc) ;;
  *)       die "--format: tar.zst or tar.gz" ;;
esac

dir=$(dirname "$out")
work=$(mktemp -d -- "$(dirname "$dir")/.repo_comp.pack.XXXXXXXX")
stage="$work/new"
mkdir "$stage"
trap 'rm -rf -- "$stage"; rmdir -- "$work"' EXIT
files="$stage/$name.files.$algo"
cp -- "$manifest" "$files"
export ALGO=$algo HASHES="$stage/$name.parts.$algo"
say "packing $source -> $name.$format.part-* ($split_size each)"
# split runs the filter once per part, one after the other, with $FILE = the part's path
tar --create --file=- --format=posix --directory="$(dirname "$source")" \
    --no-recursion --null --files-from="$list" \
  | "${compress[@]}" \
  | SHELL=$(command -v bash) split -b "$split_size" --filter='
      set -eo pipefail
      h=$(tee "$FILE" | "${ALGO}sum")
      printf "%s  %s\n" "${h%% *}" "${FILE##*/}" >> "$HASHES"
    ' - "$stage/$name.$format.part-"

# pipefail also catches a failed second walk, even if it printed a matching prefix.
if ! bash "$here/list_files.sh" --source "$source" --blacklist "$blacklist" | cmp -s "$stat" -; then
  die "files in $source changed while it was being packed; run again when nothing writes to it"
fi

(cd "$stage" && "${algo}sum" -- "$name.files.$algo") >> "$HASHES"
report="$stage/$name.verified.txt"
bash "$here/verify_hashes.sh" --manifest "$HASHES" --threads "$threads" --report "$report"
# Read back the actual archive. Metadata alone cannot prove that tar read the hashed bytes.
cat -- "$stage/$name.$format.part-"* | "${decompress[@]}" \
  | python3 "$here/verify_contents.py" "$files" | tee -a "$report"

python3 "$here/publish.py" "$stage" "$dir" "$name"
trap - EXIT
rmdir -- "$work" || say "WARNING: check leftover directory $work"
say "published $dir"
