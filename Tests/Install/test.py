"""Exercise the real installer with temporary app bundles, never /Applications."""
from pathlib import Path
import plistlib
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]


class InstallTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        tmp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(tmp.cleanup)
        cls.installer = Path(tmp.name) / "install"
        subprocess.run(["swiftc", ROOT / "Tools/Install.swift", "-o", cls.installer], check=True)

    def setUp(self):
        tmp = tempfile.TemporaryDirectory(suffix=".noindex")
        self.addCleanup(tmp.cleanup)
        self.source = Path(tmp.name) / "product"
        self.apps = Path(tmp.name) / "Test Applications"
        self.apps.mkdir()
        self.current = self.apps / "PhonoCove.app"
        self.legacy = self.apps / "留声湾.app"
        self.previous = self.apps / "Tingyu.app"
        self.bundle(self.source, "2.2.1", "19")

    def bundle(self, path, version="2.1", build="15", identifier="app.tingyu.privateplayer", program=None):
        if program is None:
            program = "Tingyu" if path in (self.legacy, self.previous) else "phonocove"
        contents = path / "Contents"
        (contents / "MacOS").mkdir(parents=True)
        info = dict(CFBundleIdentifier=identifier, CFBundleShortVersionString=version,
                    CFBundleVersion=build, CFBundleExecutable=program)
        (contents / "Info.plist").write_bytes(plistlib.dumps(info))
        executable = contents / "MacOS" / program
        executable.write_text(version)
        executable.chmod(0o755)

    def install(self, success=True, preserved=()):
        result = subprocess.run([self.installer, self.source, self.apps], capture_output=True, text=True)
        self.assertEqual(result.returncode, 0 if success else 1, result.stderr)
        if success:
            self.assertCountEqual(self.apps.iterdir(), [self.current, *preserved])
            for name in ("Contents/Info.plist", "Contents/MacOS/phonocove"):
                self.assertEqual((self.current / name).read_bytes(), (self.source / name).read_bytes())

    def test_new_install_and_repeat(self):
        self.install()
        inode = self.current.stat().st_ino
        self.install()
        self.assertEqual(self.current.stat().st_ino, inode)

    def test_update_all_filenames(self):
        for path in (self.legacy, self.previous, self.current):
            with self.subTest(path=path.name):
                self.bundle(path)
                self.install()
                shutil.rmtree(self.current)

    def test_localized_legacy_bundle_identity(self):
        other = self.apps / "其他.app"
        self.bundle(other, identifier="other.app", program="Tingyu")
        legacy = self.apps / "旧版.app"
        self.bundle(legacy, program="Tingyu")
        self.install(preserved=[other])
        self.assertFalse(legacy.exists())
        self.assertTrue(other.exists())

    def test_identical_legacy_copy_still_changes_name(self):
        shutil.copytree(self.source, self.legacy)
        self.install()

    def test_keep_both_copies_on_conflict(self):
        for pair in [(self.legacy, self.previous), (self.previous, self.current), (self.legacy, self.current)]:
            with self.subTest(pair=pair):
                for path in pair:
                    self.bundle(path)
                self.install(success=False)
                self.assertEqual(set(self.apps.iterdir()), set(pair))
                for path in pair:
                    name = "phonocove" if path == self.current else "Tingyu"
                    self.assertEqual((path / "Contents/MacOS" / name).read_text(), "2.1")
                    shutil.rmtree(path)

    def test_preserve_unrelated_apps_and_prevent_downgrades(self):
        for path in (self.legacy, self.previous, self.current):
            for change in (dict(identifier="other.app"), dict(program="other"), dict(version="2.10.0"), dict(build="20")):
                with self.subTest(path=path.name, change=change):
                    self.bundle(path, **change)
                    info = path / "Contents/Info.plist"
                    before = info.read_bytes()
                    self.install(success=False)
                    self.assertEqual(list(self.apps.iterdir()), [path])
                    self.assertEqual(info.read_bytes(), before)
                    shutil.rmtree(path)

    def test_reject_live_and_dangling_links(self):
        for path in (self.legacy, self.previous, self.current):
            for target in (self.source, self.source.parent / "absent"):
                with self.subTest(path=path.name, target=target.name):
                    path.symlink_to(target)
                    self.install(success=False)
                    self.assertEqual(list(self.apps.iterdir()), [path])
                    self.assertTrue(path.is_symlink())
                    path.unlink()

    def test_failed_staging_leaves_old_name_and_content(self):
        self.bundle(self.legacy)
        # Only Contents is staged. An extra source file fails the copy check.
        (self.source / "unexpected").touch()
        self.install(success=False)
        self.assertEqual(list(self.apps.iterdir()), [self.legacy])
        self.assertEqual((self.legacy / "Contents/MacOS/Tingyu").read_text(), "2.1")


if __name__ == "__main__":
    unittest.main()
