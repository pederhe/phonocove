"""Release metadata and packaging policy checks using synthetic inputs."""
import hashlib
from pathlib import Path
import plistlib
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "Scripts"))
import release


class ReleaseTests(unittest.TestCase):
    def test_renamed_app_keeps_its_identity(self):
        info = plistlib.loads((release.ROOT / "Resources/Info.plist").read_bytes())
        self.assertEqual(info["CFBundleIdentifier"], "app.tingyu.privateplayer")
        self.assertEqual(info["CFBundleName"], "PhonoCove")
        self.assertEqual(info["CFBundleDisplayName"], "PhonoCove")
        self.assertEqual(info["CFBundleExecutable"], "phonocove")

    def test_archive_location(self):
        with patch.dict("os.environ", {"GITHUB_ACTIONS": "false"}):
            self.assertEqual(release.default_output(), release.ROOT / "dist/release.noindex")
        with patch.dict("os.environ", {"GITHUB_ACTIONS": "true"}):
            self.assertEqual(release.default_output(), release.ROOT / "dist/release")

    def test_source_and_tag_versions(self):
        for tag, expected in [(None, "2.2.0"), ("v2.2.0", "2.2.0"), ("v2.10.0", "2.10.0")]:
            self.assertEqual(release.release_version(tag, "2.2.0"), expected)
        for invalid in ("", "v2", "2.2.1", "v2.2.0-rc.1", "v2.2.3+test", "v02.3.1",
                        "v2.2.0/extra", "v2.1.9", "v2.2.3\n", "v2.2.3;exit"):
            with self.assertRaises(ValueError):
                release.release_version(invalid, "2.2.0")

    def test_notes_use_only_the_exact_version(self):
        changes = "## 1.0.10\nLater\n## 1.0.1 — Update\nNew\n### 简体中文\n新增\n## 1.0.0\nOld\n"
        title, notes = release.release_notes(changes, "1.0.1", "14.0", "app.zip")
        self.assertEqual(title, "PhonoCove 1.0.1 — Update")
        for text in ["New", "新增", "app.zip", "14.0", "SHA256SUMS.txt", "`PhonoCove.app`", "Replace", "替换"]:
            self.assertIn(text, notes)
        for text in ["Later", "Old", "Tingyu"]:
            self.assertNotIn(text, notes)
        title, notes = release.release_notes(changes, "1.1.0", "14.0", "app.zip")
        self.assertEqual(title, "PhonoCove 1.1.0")
        self.assertNotIn("新增", notes)
        self.assertIn("Intel", notes)

    def test_matching_ffmpeg_is_required(self):
        with tempfile.TemporaryDirectory() as tmp:
            source = Path(tmp) / "ffmpeg-1.0.tar.xz"
            source.write_bytes(b"fixture")
            digest = hashlib.sha256(source.read_bytes()).hexdigest()
            notice = f"FFmpeg 1.0\nSHA-256  {digest}\n"
            self.assertEqual(release.ffmpeg_source(notice, Path(tmp)), source)
            source.write_bytes(b"changed")
            with self.assertRaises(ValueError):
                release.ffmpeg_source(notice, Path(tmp))


if __name__ == "__main__":
    unittest.main()
