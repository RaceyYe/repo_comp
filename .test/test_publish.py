"""Exercise the two-rename fallback even on filesystems with atomic exchange."""

import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "workflow/scripts"))
import publish


@patch.object(publish, "exchange", return_value=False)
class PublicationTests(unittest.TestCase):
    def setUp(self):
        work = tempfile.TemporaryDirectory()
        self.addCleanup(work.cleanup)
        self.live = Path(work.name) / "repo"
        self.live.mkdir()
        self.part = self.live / "repo.tar.gz.part-aa"
        self.part.write_text("original")
        (self.live / "repo.parts.md5").write_text(f"{'0' * 32}  {self.part.name}\n")
        self.staged = Path(work.name) / "new"

    def test_rollback(self, exchange):
        # Missing staged directory forces failure after the original was moved.
        with self.assertRaises(FileNotFoundError):
            publish.publish(self.staged, self.live, "repo")
        exchange.assert_called_once()
        self.assertEqual(self.part.read_text(), "original")
        self.assertFalse((self.live.parent / "previous").exists())

    def test_replacement(self, exchange):
        self.staged.mkdir()
        (self.staged / self.part.name).write_text("replacement")
        publish.publish(self.staged, self.live, "repo")
        exchange.assert_called_once()
        self.assertEqual(self.part.read_text(), "replacement")
        self.assertEqual(list(self.live.parent.iterdir()), [self.live])


if __name__ == "__main__":
    unittest.main()
