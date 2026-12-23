#!/usr/bin/env bash
# List a folder's contents without the blacklisted paths, NUL-separated and sorted.
#   list_files.sh --source DIR --blacklist FILE|"" --mode paths|stat
# paths: every entry as <folder name>/<path>    stat: type, size, mtime and path of non-folders
# Blacklist: one literal path per line, relative to DIR; # comments and blank lines are ignored.
source "$(dirname "$(readlink -f "$0")")/common.sh"
parse_args "source blacklist mode" "$@"

[[ -d $source ]] || die "$source is not a folder (or not bound into the container: see --bind in profiles/default)"
base=$(basename "$source")
[[ -z $blacklist ]] || blacklist=$(readlink -e "$blacklist") || die "blacklist file not found"
cd "$(dirname "$source")"

prune=()
if [[ -n $blacklist ]]; then
  while IFS= read -r line || [[ -n $line ]]; do
    line=${line%$'\r'}
    [[ -z ${line//[[:space:]]/} || $line == \#* ]] && continue
    while [[ $line == ./* ]]; do line=${line#./}; done
    while [[ $line == */ && $line != / ]]; do line=${line%/}; done
    [[ -n $line && $line != . && $line != /* && "/$line/" != */../* ]] \
      || die "blacklist: '$line' is not a path inside the folder"
    if [[ ! -e ./$base/$line && ! -L ./$base/$line ]]; then
      say "WARNING: blacklist: '$line' matches nothing in $source" >&2
      continue
    fi
    # find -path takes a glob: escape its special characters
    pattern=$(printf '%s' "$base/$line" | sed 's/[][*?\\]/\\&/g')
    ((${#prune[@]})) && prune+=(-o)
    prune+=(-path "./$pattern")
  done < "$blacklist"
fi
((${#prune[@]})) && prune=(\( "${prune[@]}" \) -prune -o)

case "$mode" in   # sockets cannot be archived
  paths) find "./$base" "${prune[@]}" ! -type s -print0 | sed -z 's|^\./||' ;;
  stat)  find "./$base" "${prune[@]}" ! -type s ! -type d -printf '%y %s %T@ %P\0' ;;
  *)     die "--mode: paths or stat" ;;
esac | sort -z
