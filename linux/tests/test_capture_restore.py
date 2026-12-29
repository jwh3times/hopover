"""A round trip of a Back up's developer items on Linux (#33): linux/export_settings.py and
linux/extras.py capture a scratch home and dev root into a staging tree laid out as a Backup is
(data/settings, extras, secrets), and restore_linux.py's dev steps put it back into another
scratch home and dev root. It catches the capture writing what the restore doesn't read, which
restoring a Linux Backup on Linux (#35) relies on. Standard library only:

    python3 -m unittest discover -s linux/tests
"""

import io
import json
import os
import subprocess
import sys
import tempfile
import unittest
import zipfile
from pathlib import Path
from types import SimpleNamespace
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

import backup  # noqa: E402
import export_settings  # noqa: E402
import extras  # noqa: E402
import restore_linux  # noqa: E402

NPM_TOKEN = "npm_" + "Q1w2E3r4T5y6U7i8O9p0A1s2D3f4G5h6"
GH_TOKEN = "ghp_" + "Z9y8X7w6V5u4T3s2R1q0P9o8N7m6L5k4J3i2"


class RoundTrip(unittest.TestCase):
    def setUp(self):
        # TemporaryDirectory retries read-only Git objects on Windows and reports cleanup errors.
        scratch = tempfile.TemporaryDirectory(prefix="hopover-roundtrip-")
        self.addCleanup(scratch.cleanup)
        self.root = Path(scratch.name)
        self.old_home = self.root / "old"
        self.old_dev = self.old_home / "dev"
        self.new_home = self.root / "new"
        self.new_dev = self.new_home / "dev"
        self.staging = self.root / "staging"
        for p in (self.old_dev, self.new_home):
            p.mkdir(parents=True)
        env = mock.patch.dict(os.environ, {"HOPOVER_OPTIONS": str(self.root / "no-options.json")})
        env.start()
        self.addCleanup(env.stop)

    def git_env(self):
        env = dict(os.environ)
        env.update(
            HOME=str(self.old_home),
            XDG_CONFIG_HOME=str(self.old_home / ".config"),
            GIT_CONFIG_NOSYSTEM="1",
            GIT_AUTHOR_NAME="Test",
            GIT_AUTHOR_EMAIL="test@example.invalid",
            GIT_COMMITTER_NAME="Test",
            GIT_COMMITTER_EMAIL="test@example.invalid",
        )
        env.pop("GIT_CONFIG_GLOBAL", None)
        return env

    def run_tool(self, args):
        if args[0] != "git":
            return 127, ""
        r = subprocess.run(args, capture_output=True, text=True, env=self.git_env(), timeout=60)
        return r.returncode, r.stdout

    def write(self, path, text):
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text, encoding="utf-8", newline="\n")

    def old_pc(self):
        h, d = self.old_home, self.old_dev
        self.write(h / ".gitconfig", "[user]\n\tname = Someone\n")
        self.write(h / ".npmrc", f"//registry.npmjs.org/:_authToken={NPM_TOKEN}\n")
        self.write(h / ".config/Code/User/settings.json", '{ "editor.fontSize": 14 }\n')
        self.write(h / ".claude/CLAUDE.md", "# Mine\n")
        self.write(h / ".claude/settings.json", "{}\n")
        self.write(h / ".claude/projects/-work-app/memory/MEMORY.md", "- a fact\n")
        self.write(h / ".codex/config.toml", 'model = "gpt"\n')
        self.write(h / ".bashrc", f"export GITHUB_TOKEN={GH_TOKEN}\n")
        self.write(h / ".ssh/id_ed25519", "a private key\n")
        self.write(h / ".ssh/id_ed25519.pub", "a public key\n")
        self.write(d / "notes/plan.txt", "a plan\n")
        app = d / "app"
        app.mkdir()
        for args in (
            ["init", "-q", "-b", "main"],
            ["remote", "add", "origin", "https://example.invalid/app.git"],
        ):
            subprocess.run(["git", *args], cwd=app, check=True, env=self.git_env(), timeout=60)
        self.write(app / ".gitignore", ".env\n")
        self.write(app / "README.md", "hi\n")
        subprocess.run(["git", "add", "-A"], cwd=app, check=True, env=self.git_env(), timeout=60)
        subprocess.run(
            ["git", "commit", "-q", "-m", "first"],
            cwd=app,
            check=True,
            env=self.git_env(),
            timeout=60,
        )
        self.write(app / ".env", "KEY=1\n")
        self.write(app / "README.md", "changed\n")

    def capture(self):
        settings = self.staging / "data" / "settings"
        leaks = export_settings.export(
            settings,
            home=self.old_home,
            dev_root=self.old_dev,
            secrets_dir=self.staging / "secrets",
            run=self.run_tool,
        )
        self.assertEqual(leaks, [])
        # A Backup that includes passwords and keys adds the .ssh folder, as New-Backup.ps1 adds
        # $SecretAppData.
        extras.backup_extras(
            self.staging / "extras",
            dev_root=self.old_dev,
            settings_dir=settings,
            home=self.old_home,
            include=["app-ssh"],
            run=self.run_tool,
        )
        # What make_backup writes into the staging tree before it packs it.
        backup.write_manifest(self.staging, True, True, ["settings", "extras"], [])

    def ctx(self):
        args = SimpleNamespace(
            data=str(self.staging / "data"),
            extras=str(self.staging),
            dry_run=False,
            event_log=None,
            prefer=None,
            no_flatpak=False,
            aur=None,
            dev_root=str(self.new_dev),
            ignore_plan=True,
            no_overwrite=False,
        )
        # os.geteuid is Linux's own; these tests run on Windows too.
        with mock.patch.object(restore_linux.os, "geteuid", create=True, return_value=1000):
            ctx = restore_linux.Ctx(args)
        ctx.sys.home = self.new_home
        ctx.tool = lambda name: False
        return ctx

    def test_your_files_follow_the_new_xdg_folders_and_capture_choices(self):
        self.write(self.old_home / ".config/user-dirs.dirs", 'XDG_DOCUMENTS_DIR="$HOME/Papers"\n')
        self.write(self.new_home / ".config/user-dirs.dirs", 'XDG_DOCUMENTS_DIR="$HOME/Docs"\n')
        self.write(self.old_home / "Papers/loose", "old")
        self.write(self.old_home / "Papers/notes/café.txt", "keep")
        self.write(self.old_home / "Papers/Taxes/private", "omit")
        self.write(self.old_home / "Pictures/image", "omit")
        self.write(self.new_home / "Docs/loose", "new")
        extras.backup_extras(
            self.staging / "extras",
            self.old_dev,
            self.staging / "data/settings",
            home=self.old_home,
            only=["files-*"],
            plan={"Skip": {"extras": ["files-pictures"], "your-files": ["Documents/Taxes"]}},
        )
        restore_linux.step_your_files(self.ctx())
        self.assertEqual((self.new_home / "Docs/notes/café.txt").read_text(), "keep")
        self.assertEqual((self.new_home / "Docs/loose").read_text(), "new")
        self.assertFalse((self.new_home / "Docs/Taxes").exists())
        self.assertFalse((self.new_home / "Pictures").exists())

    def test_the_linux_restore_puts_back_what_the_capture_saved(self):
        self.old_pc()
        self.capture()
        ctx = self.ctx()
        for step in (
            restore_linux.step_git_config,
            restore_linux.step_dev_extras,
            restore_linux.step_vscode,
            restore_linux.step_claude,
            restore_linux.step_codex,
        ):
            step(ctx)
        n = self.new_home
        self.assertIn("name = Someone", (n / ".gitconfig").read_text(encoding="utf-8"))
        # The Backup kept .npmrc whole in its passwords and keys part.
        self.assertIn(NPM_TOKEN, (n / ".npmrc").read_text(encoding="utf-8"))
        self.assertEqual(
            (n / ".config/Code/User/settings.json").read_text(encoding="utf-8"),
            '{ "editor.fontSize": 14 }\n',
        )
        self.assertEqual((n / ".claude/CLAUDE.md").read_text(encoding="utf-8"), "# Mine\n")
        self.assertEqual(
            (n / ".claude/projects/-work-app/memory/MEMORY.md").read_text(encoding="utf-8"),
            "- a fact\n",
        )
        self.assertEqual((n / ".codex/config.toml").read_text(encoding="utf-8"), 'model = "gpt"\n')
        self.assertEqual((self.new_dev / "notes/plan.txt").read_text(encoding="utf-8"), "a plan\n")
        self.assertEqual((self.new_dev / "app/.env").read_text(encoding="utf-8"), "KEY=1\n")
        patches = self.new_dev / "_restored-patches"
        self.assertIn("+changed", (patches / "app.patch").read_text(encoding="utf-8"))

    def test_the_linux_restore_puts_back_the_passwords_and_keys(self):
        self.old_pc()
        self.capture()
        ctx = self.ctx()
        restore_linux.step_env_user(ctx)
        restore_linux.step_git_config(ctx)
        n = self.new_home
        self.assertIn(
            f"export GITHUB_TOKEN={GH_TOKEN}",
            (n / ".config/hopover/secret-env.sh").read_text(encoding="utf-8"),
        )
        self.assertEqual((n / ".ssh/id_ed25519").read_text(encoding="utf-8"), "a private key\n")
        self.assertEqual((n / ".ssh/id_ed25519.pub").read_text(encoding="utf-8"), "a public key\n")
        if os.name == "posix":
            self.assertEqual((n / ".ssh/id_ed25519").stat().st_mode & 0o777, 0o600)

    def test_a_backup_without_passwords_and_keys_holds_none_of_them(self):
        self.old_pc()
        self.capture()
        backup.remove_secrets(self.staging)
        for f in self.staging.rglob("*"):
            if not f.is_file():
                continue
            if f.suffix == ".zip":
                with zipfile.ZipFile(f) as z:
                    texts = [z.read(i).decode("utf-8", "replace") for i in z.namelist()]
            else:
                texts = [f.read_text(encoding="utf-8", errors="replace")]
            for text in texts:
                self.assertNotIn(GH_TOKEN, text, f)
                self.assertNotIn(NPM_TOKEN, text, f)
                self.assertNotIn("a private key", text, f)
        self.assertFalse((self.staging / "extras/app-ssh.zip").exists())
        self.assertFalse((self.staging / "secrets").exists())

    def test_the_repos_step_would_clone_each_repo_into_the_new_dev_root(self):
        self.old_pc()
        self.capture()
        repos = json.loads(
            (self.staging / "data/settings/dev/repos.json").read_text(encoding="utf-8")
        )
        self.assertEqual(
            [(r["Path"], r["Url"]) for r in repos], [("app", "https://example.invalid/app.git")]
        )
        ctx = self.ctx()
        ctx.dry = ctx.run.dry = True
        ctx.tool = lambda name: name == "git"
        with mock.patch("sys.stdout", new_callable=io.StringIO) as out:
            restore_linux.step_repos(ctx)
        self.assertIn(str(self.new_dev / "app"), out.getvalue())

    def test_the_backup_holds_the_developer_tools_group(self):
        self.old_pc()
        self.capture()
        manifest = json.loads((self.staging / "hopover.json").read_text(encoding="utf-8"))
        self.assertIn("developer-tools", manifest["groups"])
        self.assertTrue(manifest["includesPasswordsAndKeys"])

    def test_the_extras_are_zips_the_restore_can_open(self):
        self.old_pc()
        self.capture()
        manifest = json.loads((self.staging / "extras/manifest.json").read_text(encoding="utf-8"))
        for item in manifest["Items"]:
            if item["File"] and item["File"].endswith(".zip"):
                with zipfile.ZipFile(self.staging / "extras" / item["File"]) as z:
                    self.assertIsNone(z.testzip(), item["Name"])


if __name__ == "__main__":
    unittest.main()
