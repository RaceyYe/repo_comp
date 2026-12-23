#!/usr/bin/env bash
# tar | compress | split a listed folder, hashing every part as it is written.
#   pack_folder.sh --source DIR --blacklist FILE|"" --list FILE --stat FILE --manifest FILE
#                  --name NAME --format tar.zst|tar.gz --level N|default --split-size SIZE
#                  --algo sha256|md5 --threads N --out NAME.parts.ALGO
# Writes NAME.FORMAT.part-aa, -ab, ... beside --out. Existing parts are replaced only once the
# new ones are complete. --out also lists the file manifest, so that it is protected too.
here=$(dirname "$(readlink -f "$0")")
source "$here/common.sh"
parse_args "source blacklist list stat manifest name format level split-size algo threads out" "$@"

flag=(); [[ $level == default ]] || flag=("-$level")
case "$format" in
  tar.zst) compress=(zstd -q -c "-T$threads" "${flag[@]}") ;;
  tar.gz)  compress=(pigz -c -p "$threads" "${flag[@]}") ;;
  *)       die "--format: tar.zst or tar.gz" ;;
esac

dir=$(dirname "$out")
work="$dir/.partial"
rm -rf "$work"; mkdir -p "$work"
trap 'rm -rf "$work"' EXIT

export ALGO=$algo HASHES="$work/hashes"
say "packing $source -> $name.$format.part-* ($split_size each)"
# split runs the filter once per part, one after the other, with $FILE = the part's path
tar --create --file=- --format=posix --directory="$(dirname "$source")" \
    --no-recursion --null --files-from="$list" \
  | "${compress[@]}" \
  | SHELL=$(command -v bash) split -b "$split_size" --filter='
      set -eo pipefail
      h=$(tee "$FILE" | "${ALGO}sum")
      printf "%s  %s\n" "${h%% *}" "${FILE##*/}" >> "$HASHES"
    ' - "$work/$name.$format.part-"

# The hashes were taken before tar read the files: both must have seen the same content.
if ! cmp -s "$stat" <(bash "$here/list_files.sh" --source "$source" --blacklist "$blacklist" --mode stat 2>/dev/null); then
  die "files in $source changed while it was being packed; run again when nothing writes to it"
fi

(cd "$(dirname "$manifest")" && "${algo}sum" -- "$(basename "$manifest")") >> "$HASHES"
find "$dir" -maxdepth 1 -type f -name '*.part-*' -delete      # parts of an earlier run
mv -- "$work/$name.$format.part-"* "$dir/"
mv -- "$HASHES" "$out"
say "$(($(wc -l < "$out") - 1)) part(s), $(du -ch --apparent-size -- "$dir/$name.$format.part-"* | tail -n 1 | cut -f 1) in $dir"
