"""Replace an archive only after every part and archived file has been verified."""

import ctypes
import errno
import os
import re
import sys
from pathlib import Path


def old_files(folder, name):
    """Only retire exact filenames owned by the previous archive."""
    if folder.is_symlink():
        raise ValueError(f"refusing to replace symlink {folder}")
    if not folder.exists():
        return set()

    owned = set()
    for algo in ("sha256", "md5"):
        manifest = folder / f"{name}.parts.{algo}"
        if not manifest.is_file() or manifest.is_symlink():
            continue
        owned.update((manifest.name, f"{name}.files.{algo}", f"{name}.verified.txt"))
        with manifest.open() as records:
            for line in records:
                part = line.rstrip("\n").partition("  ")[2]
                if re.fullmatch(re.escape(name) + r"\.tar\.(gz|zst)\.part-[a-z]+", part):
                    owned.add(part)

    for entry in folder.iterdir():
        if entry.name not in owned or entry.is_symlink() or not entry.is_file():
            raise ValueError(f"refusing to replace {folder}: move unrelated entry {entry.name!r} first")
    return owned


def exchange(first, second):
    """Try a single Linux directory swap. Some mounted filesystems lack it."""
    rename = getattr(ctypes.CDLL(None, use_errno=True), "renameat2", None)
    if rename is None:
        return False
    at_fdcwd, rename_exchange = -100, 2
    if rename(at_fdcwd, os.fsencode(first), at_fdcwd, os.fsencode(second), rename_exchange) == 0:
        return True
    error = ctypes.get_errno()
    if error in (errno.ENOSYS, errno.EINVAL, errno.EOPNOTSUPP):
        return False
    raise OSError(error, os.strerror(error), second)


def publish(stage, destination, name):
    owned = old_files(destination, name)
    if not owned:
        stage.rename(destination)  # absent or empty
        return

    if exchange(stage, destination):
        previous = stage
    else:
        # Keep the backup outside the shell's cleanup path, even if rollback fails.
        previous = stage.parent / "previous"
        destination.rename(previous)
        try:
            stage.rename(destination)
        except BaseException:
            try:
                previous.rename(destination)
            except OSError as exc:
                raise OSError(f"rollback failed, original archive at {previous}") from exc
            raise

    # A cleanup failure must never invalidate the newly published archive.
    try:
        for filename in owned:
            (previous / filename).unlink(missing_ok=True)
        previous.rmdir()
    except OSError as exc:
        print(f"WARNING: previous archive remains at {previous}: {exc}", file=sys.stderr)


if __name__ == "__main__":
    try:
        publish(Path(sys.argv[1]), Path(sys.argv[2]), sys.argv[3])
    except (OSError, ValueError) as exc:
        sys.exit(f"Archive publication failed: {exc}")
