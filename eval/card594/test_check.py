"""Host guards and a portable score check. The Linux fixture itself stays in self-test."""

import hashlib
import os
import stat
import tempfile
import unittest
from pathlib import Path

import check


class HostRefusal(unittest.TestCase):
    def test_non_linux_creates_nothing(self) -> None:
        original = check.sys.platform
        with tempfile.TemporaryDirectory(prefix="leita-card594-plat-") as raw:
            parent = Path(raw)
            dest = parent / "new-fixture"
            check.sys.platform = "win32"
            try:
                with self.assertRaises(check.FixtureRefusal):
                    check.build_fixture(dest)
                self.assertFalse(dest.exists())
            finally:
                check.sys.platform = original

    def test_root_creates_nothing(self) -> None:
        original = check.os.geteuid
        check.os.geteuid = lambda: 0
        try:
            with tempfile.TemporaryDirectory(prefix="leita-card594-root-") as raw:
                dest = Path(raw) / "new-fixture"
                with self.assertRaises(check.FixtureRefusal):
                    check.build_fixture(dest)
                self.assertFalse(dest.exists())
                with self.assertRaises(check.FixtureRefusal):
                    check.measure(dest)
                with self.assertRaises(check.FixtureRefusal):
                    check.scan_leita(Path("unused-binary"), dest)
                self.assertFalse(dest.exists())
        finally:
            check.os.geteuid = original

    def test_preexisting_tree_and_symlink_stay(self) -> None:
        with tempfile.TemporaryDirectory(prefix="leita-card594-keep-") as raw:
            root = Path(raw)
            project = root / "project"
            project.mkdir()
            precious = project / "precious.txt"
            precious.write_bytes(b"keep-precious\n")
            os.chmod(precious, 0o640)
            digest = hashlib.sha256(precious.read_bytes()).hexdigest()
            mode = stat.S_IMODE(precious.lstat().st_mode)
            outside = root / "outside-target"
            outside.write_bytes(b"outside")
            link = project / "escape"
            link.symlink_to(outside)
            target = os.readlink(link)
            with self.assertRaises(check.FixtureRefusal):
                # Expected: the generator refuses this preexisting tree.
                check.build_fixture(project)
            self.assertEqual(hashlib.sha256(precious.read_bytes()).hexdigest(), digest)
            self.assertEqual(stat.S_IMODE(precious.lstat().st_mode), mode)
            self.assertEqual(os.readlink(link), target)
            self.assertEqual(outside.read_bytes(), b"outside")

    def test_null_exact_free_scores_and_zero_does_not(self) -> None:
        good = {"file": "tracked.bin", "charged_bytes": 2097152, "exact_free_bytes": None}
        self.assertTrue(check.score_task("D1", good)["pass"])
        copied = dict(good, exact_free_bytes=0)
        scored = check.score_task("D1", copied)
        self.assertFalse(scored["pass"])
        self.assertIn("exact free bytes must be null", scored["reasons"])


if __name__ == "__main__":
    unittest.main()
