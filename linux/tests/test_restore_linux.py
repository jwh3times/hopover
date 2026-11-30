"""Unit tests for linux/restore_linux.py. Standard library only, like the script:

python -m unittest discover -s linux/tests
"""

import io
import json
import os
import sys
import tempfile
import unittest
import zipfile
from pathlib import Path
from types import SimpleNamespace
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

import restore_linux  # noqa: E402

UBUNTU = SimpleNamespace(id="ubuntu", base="debian", family="apt")
FEDORA = SimpleNamespace(id="fedora", base="fedora", family="dnf")


class PickTests(unittest.TestCase):
    def test_plain_value_applies_everywhere(self):
        self.assertEqual(restore_linux.pick("git", UBUNTU), "git")

    def test_distro_id_wins_over_family_and_default(self):
        spec = {"ubuntu": "a", "apt": "b", "default": "c"}
        self.assertEqual(restore_linux.pick(spec, UBUNTU), "a")

    def test_id_key_wins_over_bare_id(self):
        spec = {"id:ubuntu": "x", "ubuntu": "y"}
        self.assertEqual(restore_linux.pick(spec, UBUNTU), "x")

    def test_falls_back_to_default(self):
        spec = {"apt": "b", "default": "c"}
        self.assertEqual(restore_linux.pick(spec, FEDORA), "c")

    def test_no_match_is_none(self):
        self.assertIsNone(restore_linux.pick({"apt": "b"}, FEDORA))

    def test_any_spec_is_returned_whole(self):
        spec = {"any": ["a", "b"]}
        self.assertEqual(restore_linux.pick(spec, UBUNTU), spec)


class NamesOfTests(unittest.TestCase):
    def test_shapes(self):
        self.assertEqual(restore_linux.names_of("git"), ("all", ["git"]))
        self.assertEqual(restore_linux.names_of(["a", "b"]), ("all", ["a", "b"]))
        self.assertEqual(restore_linux.names_of({"any": ["a", "b"]}), ("any", ["a", "b"]))
        self.assertIsNone(restore_linux.names_of(None))
        self.assertIsNone(restore_linux.names_of({"apt": "x"}))


class KindOfTests(unittest.TestCase):
    def test_first_known_method_key(self):
        self.assertEqual(restore_linux.kind_of({"distro": "git", "flatpak": "x"}), "distro")
        self.assertIsNone(restore_linux.kind_of({"note": "manual"}))


class GroupsTests(unittest.TestCase):
    """catalog/groups.json, the groups the page, Restore.ps1 and this restore share."""

    def test_puts_every_step_in_exactly_one_group_and_names_no_other(self):
        grouped = [s for g in restore_linux.load_groups() for s in g["linux"]]
        self.assertEqual(sorted(grouped), sorted(name for name, _ in restore_linux.STEPS))
        self.assertEqual(len(set(grouped)), len(grouped))

    def test_lists_each_step_with_its_group(self):
        with (
            mock.patch.object(sys, "argv", ["restore_linux.py", "--list"]),
            mock.patch("sys.stdout", new_callable=io.StringIO) as out,
        ):
            self.assertEqual(restore_linux.main(), 0)
        lines = {line.split()[0]: line.split()[1] for line in out.getvalue().splitlines()}
        self.assertEqual(lines["packages"], "apps")
        self.assertEqual(lines["repos"], "developer-tools")


class LoadOptionsTests(unittest.TestCase):
    """Options: the data folder's config.json, then ~/.config/hopover/options.json over it."""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        root = Path(self.tmp.name)
        self.data = root / "data"
        self.data.mkdir()
        self.config_home = root / "config"
        (self.config_home / "hopover").mkdir(parents=True)
        self.options_file = self.config_home / "hopover" / "options.json"
        env = mock.patch.dict(os.environ, {"XDG_CONFIG_HOME": str(self.config_home)})
        env.start()
        self.addCleanup(env.stop)
        self.addCleanup(self.tmp.cleanup)

    def write(self, path, obj):
        path.write_text(json.dumps(obj), encoding="utf-8")

    def test_no_files_means_no_options(self):
        self.assertEqual(restore_linux.load_options(self.data), {})

    def test_reads_options_json_from_the_config_folder(self):
        self.write(self.options_file, {"devRoot": "D:\\code", "linux": {"aur": "never"}})
        opt = restore_linux.load_options(self.data)
        self.assertEqual(opt["devRoot"], "D:\\code")
        self.assertEqual(opt["linux"], {"aur": "never"})

    def test_reads_config_json_when_there_is_no_options_json(self):
        self.write(self.data / "config.json", {"migrationRoot": "E:\\Hopover"})
        self.assertEqual(restore_linux.load_options(self.data)["migrationRoot"], "E:\\Hopover")

    def test_options_json_wins_key_by_key_one_level_deep(self):
        self.write(
            self.data / "config.json",
            {"devRoot": "D:\\code", "linux": {"aur": "never", "nodeMajor": 22}, "_comment": "x"},
        )
        self.write(
            self.options_file,
            {"linux": {"aur": "auto", "_aur": "y", "$id": "w"}, "$schema": "z"},
        )
        opt = restore_linux.load_options(self.data)
        self.assertEqual(opt["devRoot"], "D:\\code")
        self.assertEqual(opt["linux"], {"aur": "auto", "nodeMajor": 22})
        self.assertNotIn("_comment", opt)
        self.assertNotIn("$schema", opt)

    def test_reads_the_options_file_hopover_options_names(self):
        # As the elevated helper does: it runs as whoever approved the prompt, not the user.
        self.write(self.options_file, {"devRoot": "/admin"})
        users = Path(self.tmp.name) / "users-options.json"
        self.write(users, {"devRoot": "/work"})
        with mock.patch.dict(os.environ, {"HOPOVER_OPTIONS": str(users)}):
            self.assertEqual(restore_linux.options_path(), users)
            self.assertEqual(restore_linux.load_options(self.data)["devRoot"], "/work")

    def test_defaults_to_dot_config_without_xdg_config_home(self):
        home = Path(self.tmp.name) / "home"
        (home / ".config" / "hopover").mkdir(parents=True)
        self.write(home / ".config" / "hopover" / "options.json", {"repoDepth": 4})
        with mock.patch.dict(os.environ, {"HOME": str(home), "USERPROFILE": str(home)}):
            os.environ.pop("XDG_CONFIG_HOME")
            self.assertEqual(restore_linux.load_options(self.data)["repoDepth"], 4)


class PasswordsAndKeysTests(unittest.TestCase):
    """A Backup's unpacked copy that holds passwords and keys, restored into a scratch home: the
    exports redacted under data/settings, their originals under secrets/settings, and the .ssh
    folder as the extras item app-ssh, beside Windows app data."""

    TOKEN = "npm_PlantedNpmToken0123456789abcdefghij"

    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.tmp = Path(tmp.name)
        self.home = self.tmp / "home"
        self.home.mkdir()
        env = mock.patch.dict(os.environ, {"HOPOVER_OPTIONS": str(self.tmp / "no-options.json")})
        env.start()
        self.addCleanup(env.stop)

    def make_copy(self, name, secrets=True):
        root = self.tmp / name
        dev = root / "data" / "settings" / "dev"
        dev.mkdir(parents=True)
        (root / "hopover.json").write_text('{ "formatVersion": 1 }', encoding="utf-8")
        (dev / "gitconfig").write_text("[user]\n\tname = Planted User\n", encoding="utf-8")
        (dev / "npmrc").write_text(
            "//registry.npmjs.org/:_authToken=<redacted>\n", encoding="utf-8"
        )
        extras = root / "extras"
        extras.mkdir()
        items = [{"Name": "app-obs", "File": "app-obs.zip", "Status": "ok"}]
        with zipfile.ZipFile(extras / "app-obs.zip", "w") as z:
            z.writestr("basic/scene.json", "{}")
        if secrets:
            whole = root / "secrets" / "settings" / "dev"
            whole.mkdir(parents=True)
            (whole / "npmrc").write_text(
                f"//registry.npmjs.org/:_authToken={self.TOKEN}\n", encoding="utf-8"
            )
            with zipfile.ZipFile(extras / "app-ssh.zip", "w") as z:
                z.writestr(".ssh/id_ed25519", "PLANTEDSSHKEYMATERIAL")
                z.writestr(".ssh/id_ed25519.pub", "ssh-ed25519 AAAA planted")
            items.append({"Name": "app-ssh", "File": "app-ssh.zip", "Status": "ok"})
        (extras / "manifest.json").write_text(json.dumps({"Items": items}), encoding="utf-8")
        return root

    def ctx(self, root):
        args = SimpleNamespace(
            data=str(root / "data"),
            extras=str(root),
            dry_run=False,
            event_log=None,
            prefer=None,
            no_flatpak=False,
            aur=None,
            dev_root=str(self.tmp / "dev"),
            ignore_plan=not (root / "data" / "restore-plan.json").exists(),
            no_overwrite=False,
        )
        # os.geteuid is Linux's own; these tests run on Windows too.
        with mock.patch.object(restore_linux.os, "geteuid", create=True, return_value=1000):
            ctx = restore_linux.Ctx(args)
        ctx.sys.home = self.home
        ctx.tool = lambda name: False
        return ctx

    def codes(self, ctx):
        return [i["code"] for i in ctx.items]

    def test_finds_the_part_beside_a_backups_data_folder_only(self):
        root = self.make_copy("with")
        self.assertEqual(restore_linux.secrets_dir(root / "data"), (root / "secrets").resolve())
        self.assertIsNone(
            restore_linux.secrets_dir(self.make_copy("without", secrets=False) / "data")
        )
        (self.tmp / "plain" / "data").mkdir(parents=True)
        (self.tmp / "plain" / "secrets").mkdir()
        self.assertIsNone(restore_linux.secrets_dir(self.tmp / "plain" / "data"))

    def test_puts_npmrc_back_whole_instead_of_asking_for_npm_login(self):
        ctx = self.ctx(self.make_copy("with"))
        restore_linux.step_git_config(ctx)
        self.assertIn(self.TOKEN, (self.home / ".npmrc").read_text(encoding="utf-8"))
        self.assertNotIn("todo-npm-login", self.codes(ctx))

    def test_asks_for_npm_login_when_the_backup_holds_only_the_redacted_npmrc(self):
        ctx = self.ctx(self.make_copy("without", secrets=False))
        restore_linux.step_git_config(ctx)
        self.assertFalse((self.home / ".npmrc").exists())
        self.assertIn("todo-npm-login", self.codes(ctx))

    def test_puts_the_ssh_keys_in_dot_ssh_readable_by_you_alone(self):
        ctx = self.ctx(self.make_copy("with"))
        restore_linux.step_git_config(ctx)
        key = self.home / ".ssh" / "id_ed25519"
        self.assertEqual(key.read_text(encoding="utf-8"), "PLANTEDSSHKEYMATERIAL")
        if os.name == "posix":
            self.assertEqual((self.home / ".ssh").stat().st_mode & 0o777, 0o700)
            self.assertEqual(key.stat().st_mode & 0o777, 0o600)
            self.assertEqual((self.home / ".ssh" / "id_ed25519.pub").stat().st_mode & 0o777, 0o644)

    def test_leaves_the_ssh_keys_off_the_windows_app_data_to_do(self):
        ctx = self.ctx(self.make_copy("with"))
        restore_linux.step_dev_extras(ctx)
        left = [i for i in ctx.items if i["code"] == "todo-linux-app-data"]
        self.assertEqual(left[0]["details"]["items"], ["app-obs"])

    def test_copies_an_export_the_backup_keeps_no_original_of_from_data_settings(self):
        ctx = self.ctx(self.make_copy("with"))
        restore_linux.step_git_config(ctx)
        self.assertIn("Planted User", (self.home / ".gitconfig").read_text(encoding="utf-8"))

    def test_copies_a_config_file_from_its_original_rather_than_the_redacted_copy(self):
        root = self.make_copy("with")
        (root / "data" / "settings" / "claude").mkdir()
        (root / "data" / "settings" / "claude" / "settings.json").write_text(
            '{ "env": { "API_TOKEN": "<redacted>" } }', encoding="utf-8"
        )
        (root / "secrets" / "settings" / "claude").mkdir()
        (root / "secrets" / "settings" / "claude" / "settings.json").write_text(
            '{ "env": { "API_TOKEN": "a planted token" } }', encoding="utf-8"
        )
        # One the leak scan took out of the exports, whose original only the Backup keeps.
        (root / "secrets" / "settings" / "claude" / "keybindings.json").write_text(
            '[ "a planted token" ]', encoding="utf-8"
        )
        ctx = self.ctx(root)
        for name in ("settings.json", "keybindings.json"):
            target = self.home / ".claude" / name
            restore_linux.copy_or_park(ctx, f"claude/{name}", target)
            self.assertIn("a planted token", target.read_text(encoding="utf-8"))

    def test_leaves_the_ssh_keys_out_when_the_plan_unticks_them(self):
        root = self.make_copy("with")
        (root / "data" / "restore-plan.json").write_text(
            json.dumps({"Skip": {"extras": ["app-ssh"]}}), encoding="utf-8"
        )
        restore_linux.step_git_config(self.ctx(root))
        self.assertFalse((self.home / ".ssh").exists())

    def test_restores_npmrc_and_the_ssh_keys_when_the_old_pc_had_no_gitconfig(self):
        root = self.make_copy("with")
        (root / "data" / "settings" / "dev" / "gitconfig").unlink()
        ctx = self.ctx(root)
        restore_linux.step_git_config(ctx)
        self.assertIn(self.TOKEN, (self.home / ".npmrc").read_text(encoding="utf-8"))
        self.assertTrue((self.home / ".ssh" / "id_ed25519").is_file())
        self.assertFalse((self.home / ".gitconfig").exists())

    @unittest.skipUnless(os.name == "posix", "file modes are Linux's")
    def test_leaves_the_files_already_in_dot_ssh_as_they_were(self):
        ssh = self.home / ".ssh"
        ssh.mkdir(mode=0o755)
        ssh.chmod(0o755)
        hosts = ssh / "known_hosts"
        hosts.write_text("example.invalid ssh-ed25519 AAAA", encoding="utf-8")
        hosts.chmod(0o664)
        restore_linux.step_git_config(self.ctx(self.make_copy("with")))
        self.assertEqual(ssh.stat().st_mode & 0o777, 0o755)
        self.assertEqual(hosts.stat().st_mode & 0o777, 0o664)
        self.assertEqual((ssh / "id_ed25519").stat().st_mode & 0o777, 0o600)


if __name__ == "__main__":
    unittest.main()
