#!/usr/bin/env bash
# One NUL-delimited record per entry: type, size, mtime, ctime, ./folder/path.
#   list_files.sh --source DIR --blacklist FILE|""
# Paths are literal. Ignore blank lines and comments beginning with #.
source "$(dirname "$(readlink -f "$0")")/common.sh"
parse_args "source blacklist" "$@"

[[ -d $source ]] || die "$source is not a folder (or not bound into the container: see --bind in profiles/default)"
base=$(basename "$source")
[[ -z $blacklist ]] || blacklist=$(readlink -e "$blacklist") || die "blacklist file not found"
cd "$(dirname "$source")"

prune=()
if [[ -n $blacklist ]]; then
  while IFS= read -r line || [[ -n $line ]]; do
    line=${line%$'\r'}
    [[ -z ${line//[[:space:]]/} || $line == \#* ]] && continue
    [[ $line != /* && "/$line/" != */../* ]] || die "blacklist: '$line' is not a path inside the folder"
    # Normalize separators and dot components without following symlinks.
    IFS=/ read -ra components <<< "$line"
    path=
    for component in "${components[@]}"; do
      [[ -z $component || $component == . ]] || path+=${path:+/}$component
    done
    [[ -n $path ]] || die "blacklist: '$line' is not a path inside the folder"
    if [[ ! -e ./$base/$path && ! -L ./$base/$path ]]; then
      say "WARNING: blacklist: '$line' matches nothing in $source" >&2
    fi
    # find -path takes a glob: escape its special characters
    pattern=$(printf '%s' "$base/$path" | sed 's/[][*?\\]/\\&/g')
    ((${#prune[@]})) && prune+=(-o)
    prune+=(-path "./$pattern")
  done < "$blacklist"
fi
((${#prune[@]})) && prune=(\( "${prune[@]}" \) -prune -o)

# Include directories so additions, removals and metadata changes are visible.
find "./$base" "${prune[@]}" ! -type s -printf '%y %s %T@ %C@ %p\0' | sort -z -k5
