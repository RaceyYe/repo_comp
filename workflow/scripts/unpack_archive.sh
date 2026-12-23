#!/usr/bin/env bash
# Join, decompress and untar an archive's parts, then check every restored file.
#   unpack_archive.sh --parts NAME.parts.ALGO --files NAME.files.ALGO --name NAME
#                     --threads N --dest DIR --report OUT
# Run verify_hashes.sh on --parts first. The folder appears in DIR only after all its files
# match; an existing folder of the same name is never overwritten.
here=$(dirname "$(readlink -f "$0")")
source "$here/common.sh"
parse_args "parts files name threads dest report" "$@"

src=$(dirname "$parts")
mapfile -t names < <(sed -E 's/^[0-9a-f]+  //' "$parts" | grep -E '\.part-[a-z]+$')
((${#names[@]})) || die "$parts lists no archive parts"
case "${names[0]}" in
  "$name".tar.zst.part-*) decompress=(zstd -q -d -c) ;;
  "$name".tar.gz.part-*)  decompress=(pigz -d -c) ;;
  *) die "unknown archive format: ${names[0]}" ;;
esac

mkdir -p "$dest"
work="$dest/.$name.partial"
rm -rf "$work"; mkdir "$work"
trap 'rm -rf "$work"' EXIT

say "restoring ${#names[@]} part(s) of $name"
(cd "$src" && cat -- "${names[@]}") | "${decompress[@]}" \
  | tar --extract --file=- --directory="$work" --preserve-permissions --no-same-owner

bash "$here/verify_hashes.sh" --manifest "$files" --dir "$work" --threads "$threads" --report ""
found=$(find "$work" -type f -printf x | wc -c)
[[ $found -eq $(wc -l < "$files") ]] || die "$found files restored, $(wc -l < "$files") in $files"

top=$(find "$work" -mindepth 1 -maxdepth 1 -printf '%f\n')
[[ ! -e $dest/$top && ! -L $dest/$top ]] || die "$dest/$top already exists; move it away or change unpack.outdir"
mv -T -- "$work/$top" "$dest/$top"
say "restored $dest/$top: $found files match $(basename "$files")" | tee "$report"
