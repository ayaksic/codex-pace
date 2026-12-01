"""Exercise the bundled update script against local Git history and a signed fixture."""
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import tempfile
import unittest

HELPER = Path(__file__).resolve().parents[1] / "Scripts/prepare-update.sh"
ORIGIN = "https://github.com/ayaksic/codex-pace.git"

class SourceUpdateTests(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.root = Path(scratch.name)
        self.upstream = self.root / "upstream"
        self.checkout = self.root / "working checkout"
        self.staged = self.root / "staged.app"
        self.installed = self.root / "installed-fixture"
        shutil.copy("/usr/bin/true", self.installed)
        subprocess.run(["codesign", "--force", "--sign", "-", self.installed], check=True, capture_output=True)
        self.env = dict(os.environ, HOME=str(self.root), GIT_CONFIG_NOSYSTEM="1",
                        GIT_CONFIG_GLOBAL="/dev/null", GIT_ALLOW_PROTOCOL="file",
                        GIT_AUTHOR_NAME="Fixture", GIT_COMMITTER_NAME="Fixture",
                        GIT_AUTHOR_EMAIL="fixture@example.invalid", GIT_COMMITTER_EMAIL="fixture@example.invalid")
        self.git(self.root, "init", "-b", "main", self.upstream)
        scripts = self.upstream / "Scripts"
        scripts.mkdir()
        build = scripts / "build-app.sh"
        build.write_text("""#!/bin/zsh
set -eu
app='dist/Codex Pace.app'
mkdir -p "$app/Contents/MacOS"
cp Fixture.plist "$app/Contents/Info.plist"
plutil -insert CodexPaceSourceRevision -string "$(git rev-parse HEAD)" "$app/Contents/Info.plist"
cp /usr/bin/true "$app/Contents/MacOS/Fixture"
codesign --force --sign - "$app"
""")
        build.chmod(0o755)
        (self.upstream / "Fixture.plist").write_bytes(plistlib.dumps(dict(
            CFBundleIdentifier="com.andrew.codex-pace", CFBundleExecutable="Fixture",
            CFBundlePackageType="APPL", CFBundleVersion="1", CodexPaceSourceState="clean")))
        (self.upstream / ".gitignore").write_text("dist/\n")
        self.git(self.upstream, "add", ".")
        self.git(self.upstream, "commit", "-m", "fixture base")
        self.git(self.root, "clone", self.upstream, self.checkout)
        self.git(self.checkout, "remote", "set-url", "origin", ORIGIN)
        self.git(self.checkout, "config", f"url.{self.upstream.as_uri()}.insteadOf", ORIGIN)
        self.old = self.git(self.checkout, "rev-parse", "HEAD")
        self.git(self.upstream, "commit", "--allow-empty", "-m", "update")
        self.new = self.git(self.upstream, "rev-parse", "HEAD")

    def git(self, cwd, *args):
        return subprocess.run(["git", "-C", cwd, *args], env=self.env, check=True,
                              capture_output=True, text=True).stdout.strip()

    def prepare(self, error=None, target=None, staged_on_error=False):
        result = subprocess.run(["/bin/zsh", "-f", HELPER, self.checkout, self.old,
                                 target or self.new, self.staged, self.installed], env=self.env, capture_output=True, text=True)
        if error:
            self.assertNotEqual(result.returncode, 0)
            self.assertIn(error, result.stdout)
            self.assertEqual(self.staged.exists(), staged_on_error)
        else:
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            info = plistlib.loads((self.staged / "Contents/Info.plist").read_bytes())
            self.assertEqual(info["CodexPaceSourceRevision"], self.new)

    def test_fast_forward_and_already_pulled(self):
        self.prepare()
        self.assertEqual(self.git(self.checkout, "rev-parse", "HEAD"), self.new)
        self.staged = self.root / "retry.app"
        self.prepare()

    def test_protects_dirty_checkout_other_branch_and_local_commit(self):
        pending = self.checkout / "local work"
        pending.write_text("keep")
        self.prepare("local changes")
        self.assertEqual(pending.read_text(), "keep")
        pending.unlink()
        self.git(self.checkout, "switch", "-c", "work")
        self.prepare("Switch the checkout")
        self.git(self.checkout, "switch", "main")
        self.git(self.checkout, "commit", "--allow-empty", "-m", "unpublished")
        local = self.git(self.checkout, "rev-parse", "HEAD")
        self.prepare("has diverged")
        self.assertEqual(self.git(self.checkout, "rev-parse", "HEAD"), local)

    def test_rejects_stale_target_and_wrong_remote(self):
        self.prepare("Main has changed", target="a" * 40)
        self.git(self.checkout, "remote", "set-url", "origin", self.upstream)
        self.prepare("origin does not point")
        self.assertEqual(self.git(self.checkout, "rev-parse", "HEAD"), self.old)

    def test_signed_install_rejects_an_ad_hoc_update(self):
        # The system executable has a certificate-backed designated requirement.
        self.installed = Path("/usr/bin/true")
        self.prepare("different signing identity", staged_on_error=True)

    def test_build_failure_allows_retry_after_fast_forward(self):
        build = self.upstream / "Scripts/build-app.sh"
        build.write_text("#!/bin/zsh\nexit 1\n")
        self.git(self.upstream, "commit", "-am", "broken build")
        self.new = self.git(self.upstream, "rev-parse", "HEAD")
        self.prepare("Build failed")
        self.assertEqual(self.git(self.checkout, "rev-parse", "HEAD"), self.new)

if __name__ == "__main__":
    unittest.main()
