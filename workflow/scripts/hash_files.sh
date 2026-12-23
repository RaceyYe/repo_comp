#!/usr/bin/env bash
# Hash every regular file of a folder (minus the blacklist) before it is packed.
#   hash_files.sh --source DIR --blacklist FILE|"" --algo sha256|md5 --threads N
#                 --manifest OUT --list OUT --stat OUT
# manifest: sha256sum -c format, paths as <folder name>/<path>
# list:     every path to archive (NUL-separated), for tar
# stat:     complete inventory to compare after tar
here=$(dirname "$(readlink -f "$0")")
source "$here/common.sh"
parse_args "source blacklist algo threads manifest list stat" "$@"

# Derive both lists from the same walk. A second walk here could silently
# include a new file in the comparison baseline but omit it from tar.
bash "$here/list_files.sh" --source "$source" --blacklist "$blacklist" > "$stat"
sed -zE 's|^([^ ]+ ){4}\./||' "$stat" > "$list"
manifest=$(realpath -m "$manifest")
stat=$(realpath "$stat")
cd "$(dirname "$source")"
sed -znE 's|^f ([^ ]+ ){3}\./||p' "$stat" \
  | xargs -0 -r -n 32 -P "$threads" "${algo}sum" -- | sort -k2 > "$manifest"

say "$source: hashed $(wc -l < "$manifest") files ($algo), $(tr -dc '\0' < "$stat" | wc -c) entries to pack"
