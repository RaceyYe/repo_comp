"""Check the decompressed tar stream against the pre-pack GNU checksum file."""

import hashlib
import os
import re
import sys
import tarfile
from pathlib import Path


def read_manifest(path):
    # GNU *sum escapes special filenames and prefixes those lines with a backslash.
    escapes = {b"n": b"\n", b"r": b"\r", b"\\": b"\\"}
    expected = {}
    with path.open("rb") as records:
        for line in records:
            digest, name = line.removesuffix(b"\n").split(b"  ", 1)
            if digest.startswith(b"\\"):
                digest = digest[1:]
                name = re.sub(rb"\\([nr\\])", lambda m: escapes[m[1]], name)
            if name in expected:
                raise ValueError(f"duplicate file in {path}: {name!r}")
            expected[name] = digest.decode("ascii")
    return expected


def verify(stream, manifest):
    algo = manifest.suffix[1:]
    expected = read_manifest(manifest)
    checked = {}
    # No extraction and no seeking. Hard links refer to earlier members.
    # The pack image uses Python 3.13. The host-side script tests also support 3.12.
    options = {"stream": True} if sys.version_info >= (3, 13) else {}
    with tarfile.open(fileobj=stream, mode="r|", bufsize=256 * 1024, **options) as archive:
        for member in archive:
            name = os.fsencode(member.name)
            if member.isfile():
                with archive.extractfile(member) as contents:
                    digest = hashlib.file_digest(contents, algo).hexdigest()
            elif member.islnk() and os.fsencode(member.linkname) in checked:
                digest = checked[os.fsencode(member.linkname)]
            else:
                continue
            if expected.pop(name, None) != digest:
                raise ValueError(f"unexpected file or content mismatch: {member.name!r}")
            checked[name] = digest
    # Consume tar padding so the decompressor can finish and check its trailer.
    while stream.read(256 * 1024):
        pass
    if expected:
        raise ValueError(f"missing file in archive: {next(iter(expected))!r}")
    print(f"verified {len(checked)} archived files against {manifest.name}")


if __name__ == "__main__":
    try:
        verify(sys.stdin.buffer, Path(sys.argv[1]))
    except (ValueError, OSError, tarfile.TarError) as exc:
        sys.exit(f"Archive verification failed: {exc}")
