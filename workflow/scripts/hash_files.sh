#!/usr/bin/env bash
# Hash every regular file of a folder (minus the blacklist) before it is packed.
#   hash_files.sh --source DIR --blacklist FILE|"" --algo sha256|md5 --threads N
#                 --manifest OUT --list OUT --stat OUT
# manifest: `sha256sum -c` format, paths as <folder name>/<path>
# list:     every path to archive (NUL-separated), for tar
# stat:     sizes and mtimes, to detect changes made while packing
here=$(dirname "$(readlink -f "$0")")
source "$here/common.sh"
parse_args "source blacklist algo threads manifest list stat" "$@"

manifest=$(realpath -m "$manifest")
bash "$here/list_files.sh" --source "$source" --blacklist "$blacklist" --mode paths > "$list"
bash "$here/list_files.sh" --source "$source" --blacklist "$blacklist" --mode stat > "$stat" 2>/dev/null
list=$(realpath "$list")

cd "$(dirname "$source")"
# Only regular files have content to hash; links are stored by tar as links.
while IFS= read -r -d '' f; do
  if [[ -f $f && ! -L $f ]]; then printf '%s\0' "$f"; fi
done < "$list" | xargs -0 -r -n 32 -P "$threads" "${algo}sum" -- | sort -k2 > "$manifest"

say "$source: hashed $(wc -l < "$manifest") files ($algo), $(tr -dc '\0' < "$list" | wc -c) entries to pack"
