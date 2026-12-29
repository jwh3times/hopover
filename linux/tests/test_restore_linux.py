"""Unit tests for linux/restore_linux.py. Standard library only, like the script:

python -m unittest discover -s linux/tests
"""

import io
import json
import os
import shutil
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


class LinuxDefaultsTests(unittest.TestCase):
    def test_config_example_gives_each_linux_option_its_default(self):
        example = json.loads(
            (restore_linux.TOOL / "config.example.json").read_text(encoding="utf-8")
        )["linux"]
        self.assertEqual(example, {k: restore_linux.DEFAULT_LINUX.get(k) for k in example})
        self.assertIn("wipedDrives", example)


class UnpackedCopyCase(unittest.TestCase):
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

    def ctx(self, root, dry_run=False):
        args = SimpleNamespace(
            data=str(root / "data"),
            extras=str(root),
            dry_run=dry_run,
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


class LinuxSourceTests(UnpackedCopyCase):
    def test_ubuntu_apps_use_destination_packages_and_keep_unmapped_apps_for_the_report(self):
        root = self.make_copy("ubuntu")
        apps = [
            {"apt": "firefox", "catalogKey": "Mozilla.Firefox"},
            {"apt": "git", "catalogKey": "Git.Git"},
            {"launcher": "GitHub.cli", "catalogKey": None},
        ]
        (root / "hopover.json").write_text(json.dumps({"sourceOs": "linux", "apps": apps}))
        for family in ("dnf", "pacman"):
            with self.subTest(family=family):
                ctx = self.ctx(root, dry_run=True)
                ctx.args.only = None
                ctx.sys.family = family
                ctx.sys.tags = {family}
                ctx.skip["linux-packages"] = {"git.git"}
                ctx.pm.available = lambda name: None
                chosen = restore_linux.resolve_all(ctx, restore_linux.Catalog())
                self.assertEqual([(c.kind, c.packages) for c in chosen], [("distro", ["firefox"])])
                self.assertEqual(ctx.report["unmapped"], ["GitHub.cli"])
                self.assertEqual(ctx.report["planned"], ["Git.Git"])


class YourFilesTests(UnpackedCopyCase):
    """Your files: a Windows Backup's Documents, put into this account's XDG folders."""

    def copy_with_documents(self, plan=None):
        root = self.make_copy("your-files", secrets=False)
        with zipfile.ZipFile(root / "extras" / "files-documents.zip", "w") as z:
            z.writestr("letter.txt", "old letter")
            z.writestr("Taxes/2025.txt", "old taxes")
        manifest = root / "extras" / "manifest.json"
        m = json.loads(manifest.read_text(encoding="utf-8"))
        m["Items"].append(
            {
                "Name": "files-documents",
                "Kind": "user-folder",
                "File": "files-documents.zip",
                "Status": "ok",
                "Folder": "Documents",
                "RestoreTo": "%USERPROFILE%\\Documents",
            }
        )
        manifest.write_text(json.dumps(m), encoding="utf-8")
        if plan is not None:
            (root / "data" / "restore-plan.json").write_text(json.dumps(plan), encoding="utf-8")
        return root

    def test_puts_a_folder_into_the_xdg_folder_the_desktop_names(self):
        config = self.home / ".config"
        config.mkdir()
        (config / "user-dirs.dirs").write_text(
            '# written by xdg-user-dirs-update\nXDG_DOCUMENTS_DIR="$HOME/Dokumente"\n',
            encoding="utf-8",
        )
        ctx = self.ctx(self.copy_with_documents())
        status = restore_linux.step_your_files(ctx)
        self.assertEqual((self.home / "Dokumente" / "Taxes" / "2025.txt").read_text(), "old taxes")
        self.assertEqual(status, "restored 2 file(s) into 1 folder(s)")

    def test_puts_it_into_the_home_folder_of_its_name_when_xdg_turns_that_folder_off(self):
        # xdg-user-dirs turns a folder off by naming the home folder itself.
        config = self.home / ".config"
        config.mkdir()
        (config / "user-dirs.dirs").write_text('XDG_DOCUMENTS_DIR="$HOME/"\n', encoding="utf-8")
        ctx = self.ctx(self.copy_with_documents())
        restore_linux.step_your_files(ctx)
        self.assertEqual((self.home / "Documents" / "letter.txt").read_text(), "old letter")
        self.assertFalse((self.home / "letter.txt").exists())

    def test_puts_it_into_the_home_folder_of_its_name_without_xdg_user_dirs(self):
        ctx = self.ctx(self.copy_with_documents())
        restore_linux.step_your_files(ctx)
        self.assertEqual((self.home / "Documents" / "letter.txt").read_text(), "old letter")

    def test_never_replaces_a_file_already_there_and_counts_it(self):
        (self.home / "Documents").mkdir()
        (self.home / "Documents" / "letter.txt").write_text("newer letter")
        ctx = self.ctx(self.copy_with_documents())
        status = restore_linux.step_your_files(ctx)
        self.assertEqual((self.home / "Documents" / "letter.txt").read_text(), "newer letter")
        self.assertEqual(status, "restored 1 file(s) into 1 folder(s); 1 already there, kept")

    def test_leaves_out_a_folder_inside_one_that_the_plan_unticks(self):
        plan = {"SkipSteps": [], "Skip": {"your-files": ["Documents/Taxes"]}}
        ctx = self.ctx(self.copy_with_documents(plan))
        restore_linux.step_your_files(ctx)
        self.assertTrue((self.home / "Documents" / "letter.txt").exists())
        self.assertFalse((self.home / "Documents" / "Taxes").exists())

    def test_changes_nothing_in_a_dry_run(self):
        ctx = self.ctx(self.copy_with_documents(), dry_run=True)
        status = restore_linux.step_your_files(ctx)
        self.assertFalse((self.home / "Documents").exists())
        self.assertEqual(status, "would restore 2 file(s) into 1 folder(s)")


class WifiTests(UnpackedCopyCase):
    """Wi-Fi networks: a Windows Backup's profiles, added to NetworkManager for every user."""

    KEY = "PlantedWifiKey0123456789"

    def profile(self, name, auth="WPA2PSK", encryption="AES", key=KEY, hidden=False, onex=False):
        shared = (
            "<sharedKey><keyType>passPhrase</keyType><protected>false</protected>"
            f"<keyMaterial>{key}</keyMaterial></sharedKey>"
            if key
            else ""
        )
        return (
            '<?xml version="1.0"?>\n'
            '<WLANProfile xmlns="http://www.microsoft.com/networking/WLAN/profile/v1">'
            f"<name>{name}</name><SSIDConfig><SSID><name>{name}</name></SSID>"
            + ("<nonBroadcast>true</nonBroadcast>" if hidden else "")
            + "</SSIDConfig><MSM><security><authEncryption>"
            f"<authentication>{auth}</authentication><encryption>{encryption}</encryption>"
            f"<useOneX>{'true' if onex else 'false'}</useOneX></authEncryption>{shared}"
            "</security></MSM></WLANProfile>"
        )

    def copy_with_networks(self, networks, plan=None):
        """networks: (name, profile xml) pairs, archived as Backup-Extras.ps1 archives them."""
        root = self.make_copy("wifi", secrets=False)
        listed = []
        with zipfile.ZipFile(root / "extras" / "wifi.zip", "w") as z:
            # Files named by position: a name's backslash would be a folder in a zip.
            for i, (name, xml) in enumerate(networks):
                z.writestr(f"Wi-Fi-{i}.xml", xml)
                listed.append({"Name": name, "File": f"Wi-Fi-{i}.xml", "LeftOut": False})
        manifest = root / "extras" / "manifest.json"
        m = json.loads(manifest.read_text(encoding="utf-8"))
        m["Items"].append(
            {"Name": "wifi", "Kind": "wifi", "File": "wifi.zip", "Status": "ok", "Networks": listed}
        )
        manifest.write_text(json.dumps(m), encoding="utf-8")
        if plan is not None:
            (root / "data" / "restore-plan.json").write_text(json.dumps(plan), encoding="utf-8")
        return root

    def wifi_step(self, ctx, have=(), nmcli=True):
        """The step with NetworkManager (or not) knowing the connections `have`: the files it
        wrote as root, the commands it ran, what it printed, and its status."""
        written, calls = {}, []
        ctx.tool = lambda name: nmcli and name == "nmcli"
        ctx.run.query = lambda cmd, cwd=None: restore_linux.Proc(0, "".join(f"{n}\n" for n in have))
        real_write, real_run = ctx.run.write_root_file, ctx.run.run

        def write(dest, content, mode="644"):
            if ctx.dry:
                return real_write(dest, content, mode)
            written[str(dest)] = (content, mode)
            return True

        def run(cmd, **kw):
            if ctx.dry:
                return real_run(cmd, **kw)
            calls.append(cmd)
            return restore_linux.Proc(0, "")

        ctx.run.write_root_file, ctx.run.run = write, run
        out = io.StringIO()
        with mock.patch("sys.stdout", out):
            status = restore_linux.step_wifi(ctx)
        return written, calls, out.getvalue(), status

    def by_hand(self, ctx):
        return [
            n for i in ctx.items if i["code"] == "todo-wifi-by-hand" for n in i["details"]["names"]
        ]

    def connection(self, written, name):
        return written[f"/etc/NetworkManager/system-connections/{name}.nmconnection"]

    def test_adds_each_personal_network_for_every_user_with_its_key_in_a_root_only_file(self):
        root = self.copy_with_networks(
            [("Home", self.profile("Home")), ("Cabin", self.profile("Cabin", auth="WPA3SAE"))]
        )
        written, calls, _, status = self.wifi_step(self.ctx(root))
        home, mode = self.connection(written, "Home")
        self.assertEqual(mode, "600")
        # As bytes, which NetworkManager reads whatever the name holds.
        self.assertIn("\nssid=72;111;109;101;\n", home)
        self.assertIn("\nkey-mgmt=wpa-psk\n", home)
        self.assertIn(f"\npsk={self.KEY}\n", home)
        self.assertNotIn("permissions=", home)
        self.assertIn("\nkey-mgmt=sae\n", self.connection(written, "Cabin")[0])
        self.assertEqual(calls, [["nmcli", "connection", "reload"]])
        self.assertEqual(status, "added 2 network(s)")

    def test_never_puts_the_key_on_a_command_line_or_in_what_it_prints(self):
        root = self.copy_with_networks([("Home", self.profile("Home"))])
        _, calls, out, _ = self.wifi_step(self.ctx(root))
        self.assertNotIn(self.KEY, json.dumps(calls))
        self.assertNotIn(self.KEY, out)
        _, _, dry_out, _ = self.wifi_step(self.ctx(root, dry_run=True))
        self.assertNotIn(self.KEY, dry_out)

    def test_writes_a_key_or_name_with_a_backslash_or_a_leading_space_as_networkmanager_reads_it(
        self,
    ):
        root = self.copy_with_networks(
            [("Back\\Slash", self.profile("Back\\Slash", key=" key\\one"))]
        )
        written, _, _, _ = self.wifi_step(self.ctx(root))
        text = self.connection(written, "Back_Slash")[0]
        self.assertIn("\nid=Back\\\\Slash\n", text)
        self.assertIn("\npsk=\\skey\\\\one\n", text)

    def test_gives_networks_whose_names_differ_only_in_punctuation_a_file_each(self):
        root = self.copy_with_networks(
            [("My Net", self.profile("My Net")), ("My_Net", self.profile("My_Net"))]
        )
        written, _, _, status = self.wifi_step(self.ctx(root))
        self.assertEqual(len(written), 2)
        self.assertEqual(status, "added 2 network(s)")

    def test_knows_a_connection_already_there_whose_name_nmcli_escapes(self):
        root = self.copy_with_networks([("Cafe:5G", self.profile("Cafe:5G"))])
        written, _, _, status = self.wifi_step(self.ctx(root), have=["Cafe\\:5G"])
        self.assertEqual(written, {})
        self.assertEqual(status, "added 0 network(s); 1 already there, kept")

    def test_adds_an_enhanced_open_network(self):
        root = self.copy_with_networks([("Airport", self.profile("Airport", auth="OWE", key=""))])
        written, _, _, _ = self.wifi_step(self.ctx(root))
        text = self.connection(written, "Airport")[0]
        self.assertIn("\nkey-mgmt=owe\n", text)
        self.assertNotIn("psk=", text)

    def test_adds_an_open_network_with_no_key_and_keeps_a_hidden_one_hidden(self):
        root = self.copy_with_networks(
            [
                ("Library", self.profile("Library", auth="open", encryption="none", key="")),
                ("Attic", self.profile("Attic", hidden=True)),
            ]
        )
        written, _, _, _ = self.wifi_step(self.ctx(root))
        self.assertNotIn("[wifi-security]", self.connection(written, "Library")[0])
        self.assertIn("\nhidden=true\n", self.connection(written, "Attic")[0])

    def test_adds_nothing_when_the_plan_unticks_the_whole_item(self):
        plan = {"SkipSteps": [], "Skip": {"extras": ["wifi"]}}
        root = self.copy_with_networks([("Home", self.profile("Home"))], plan)
        written, calls, _, status = self.wifi_step(self.ctx(root))
        self.assertEqual((written, calls), ({}, []))
        self.assertTrue(status.startswith("skipped"), status)

    def test_never_tries_a_network_the_back_up_left_out(self):
        root = self.copy_with_networks([("Home", self.profile("Home"))])
        manifest = root / "extras" / "manifest.json"
        m = json.loads(manifest.read_text(encoding="utf-8"))
        wifi = next(i for i in m["Items"] if i["Name"] == "wifi")
        # Unticked when the Backup was made, so its profile isn't in the archive.
        wifi["Networks"].append({"Name": "Cafe", "File": "Wi-Fi-Cafe.xml", "LeftOut": True})
        manifest.write_text(json.dumps(m), encoding="utf-8")
        written, _, _, status = self.wifi_step(self.ctx(root))
        self.assertEqual(
            list(written), ["/etc/NetworkManager/system-connections/Home.nmconnection"]
        )
        self.assertEqual(status, "added 1 network(s)")

    def test_keeps_a_connection_already_there_and_counts_it(self):
        root = self.copy_with_networks(
            [("Home", self.profile("Home")), ("Cafe", self.profile("Cafe"))]
        )
        written, _, _, status = self.wifi_step(self.ctx(root), have=["Home"])
        self.assertEqual(
            list(written), ["/etc/NetworkManager/system-connections/Cafe.nmconnection"]
        )
        self.assertEqual(status, "added 1 network(s); 1 already there, kept")
        # With every one already there, NetworkManager has nothing new to read.
        _, calls, _, _ = self.wifi_step(self.ctx(root), have=["Home", "Cafe"])
        self.assertEqual(calls, [])

    def test_leaves_work_or_school_and_wep_networks_to_join_by_hand(self):
        root = self.copy_with_networks(
            [
                ("Office", self.profile("Office", auth="WPA2", key="", onex=True)),
                ("Old", self.profile("Old", auth="open", encryption="WEP", key="abcde")),
                ("Home", self.profile("Home")),
            ]
        )
        ctx = self.ctx(root)
        written, _, _, status = self.wifi_step(ctx)
        self.assertEqual(
            list(written), ["/etc/NetworkManager/system-connections/Home.nmconnection"]
        )
        self.assertEqual(sorted(self.by_hand(ctx)), ["Office", "Old"])
        self.assertEqual(status, "added 1 network(s); 2 to join by hand")

    def test_leaves_every_network_to_join_by_hand_without_networkmanager(self):
        root = self.copy_with_networks([("Home", self.profile("Home"))])
        ctx = self.ctx(root)
        written, calls, _, status = self.wifi_step(ctx, nmcli=False)
        self.assertEqual((written, calls), ({}, []))
        self.assertEqual(self.by_hand(ctx), ["Home"])
        self.assertTrue(status.startswith("skipped"), status)

    def test_leaves_out_a_network_the_plan_unticks(self):
        plan = {"SkipSteps": [], "Skip": {"wifi": ["Cafe"]}}
        root = self.copy_with_networks(
            [("Home", self.profile("Home")), ("Cafe", self.profile("Cafe"))], plan
        )
        written, _, _, _ = self.wifi_step(self.ctx(root))
        self.assertEqual(
            list(written), ["/etc/NetworkManager/system-connections/Home.nmconnection"]
        )

    def test_says_what_it_would_add_in_a_dry_run_and_adds_nothing(self):
        root = self.copy_with_networks([("Home", self.profile("Home"))])
        written, calls, out, status = self.wifi_step(self.ctx(root, dry_run=True))
        self.assertEqual((written, calls), ({}, []))
        self.assertIn("would: write /etc/NetworkManager/system-connections/Home.nmconnection", out)
        self.assertEqual(status, "would add 1 network(s)")


class PasswordsAndKeysTests(UnpackedCopyCase):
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


class SecretEnvironmentTests(UnpackedCopyCase):
    """The env-user step: the secret user environment variables an encrypted Backup with
    passwords and keys holds, set for the user on Linux, by name only on screen."""

    VALUE = "PlantedEnvTokenValue0123456789 with 'quotes'"
    HELD = "HOPOVER_TEST_HELD_TOKEN"
    NOT_KEPT = "HOPOVER_TEST_NOT_KEPT"

    def make_copy(self, name, secrets=True):
        root = super().make_copy(name, secrets)
        windows = root / "data" / "settings" / "windows"
        windows.mkdir()
        (windows / "env-user.json").write_text(
            json.dumps(
                {"Variables": {"EDITOR": "notepad"}, "SecretNames": [self.HELD, self.NOT_KEPT]}
            ),
            encoding="utf-8",
        )
        if secrets:
            (root / "secrets" / "env-user.json").write_text(
                json.dumps({"Variables": {self.HELD: self.VALUE}}), encoding="utf-8"
            )
        return root

    def env_step(self, ctx):
        out = io.StringIO()
        with mock.patch("sys.stdout", out), mock.patch.dict(os.environ, {}, clear=False):
            for n in (self.HELD, self.NOT_KEPT):
                os.environ.pop(n, None)
            status = restore_linux.step_env_user(ctx)
        return status, out.getvalue()

    def secret_names(self, ctx):
        return [n for i in ctx.items if i["code"] == "todo-secrets" for n in i["details"]["names"]]

    def sourced(self):
        """What a login shell gets from ~/.profile: the variables it exports."""
        env_file = self.home / ".config" / "hopover" / "secret-env.sh"
        profile = (self.home / ".profile").read_text(encoding="utf-8")
        self.assertIn(restore_linux.SECRET_ENV_START, profile)
        self.assertIn("$HOME/.config/hopover/secret-env.sh", profile)
        return env_file

    def test_sets_the_secret_variables_the_backup_holds_and_prints_their_names_only(self):
        ctx = self.ctx(self.make_copy("with"))
        status, out = self.env_step(ctx)
        env_file = self.sourced()
        text = env_file.read_text(encoding="utf-8")
        self.assertIn(f"export {self.HELD}=", text)
        self.assertNotIn("EDITOR", text, "the other variables are Windows' own")
        self.assertIn(self.HELD, out)
        self.assertNotIn("PlantedEnvTokenValue", out + status)
        self.assertEqual(self.secret_names(ctx), [self.NOT_KEPT])

    @unittest.skipUnless(os.name == "posix", "bash and file modes are Linux's")
    def test_writes_each_value_so_a_shell_reads_it_back_exactly_and_only_you_can(self):
        import subprocess

        self.env_step(self.ctx(self.make_copy("with")))
        env_file = self.sourced()
        self.assertEqual(env_file.stat().st_mode & 0o777, 0o600)
        got = subprocess.run(
            ["bash", "-c", f'. "{env_file}"; printf %s "${self.HELD}"'],
            capture_output=True,
            text=True,
            check=True,
        ).stdout
        self.assertEqual(got, self.VALUE)

    def test_lists_every_secret_variable_to_do_when_the_backup_holds_none(self):
        ctx = self.ctx(self.make_copy("without", secrets=False))
        self.env_step(ctx)
        self.assertFalse((self.home / ".config" / "hopover" / "secret-env.sh").exists())
        self.assertEqual(self.secret_names(ctx), [self.HELD, self.NOT_KEPT])

    def test_keeps_what_an_earlier_restore_set_and_writes_one_block_in_the_profile(self):
        root = self.make_copy("with")
        self.env_step(self.ctx(root))
        env_file = self.sourced()
        env_file.write_text(
            env_file.read_text(encoding="utf-8") + "export HOPOVER_TEST_EARLIER='kept'\n",
            encoding="utf-8",
        )
        self.env_step(self.ctx(root))
        text = env_file.read_text(encoding="utf-8")
        self.assertIn("HOPOVER_TEST_EARLIER='kept'", text)
        self.assertEqual(text.count(f"export {self.HELD}="), 1)
        profile = (self.home / ".profile").read_text(encoding="utf-8")
        self.assertEqual(profile.count(restore_linux.SECRET_ENV_START), 1)

    def test_changes_nothing_in_a_dry_run_and_prints_no_value(self):
        ctx = self.ctx(self.make_copy("with"), dry_run=True)
        status, out = self.env_step(ctx)
        self.assertFalse((self.home / ".profile").exists())
        self.assertFalse((self.home / ".config").exists())
        self.assertIn(self.HELD, out)
        self.assertNotIn("PlantedEnvTokenValue", out + status)

    def test_leaves_out_a_variable_the_plan_unticks(self):
        root = self.make_copy("with")
        (root / "data" / "restore-plan.json").write_text(
            json.dumps({"Skip": {"env-user": [self.HELD]}}), encoding="utf-8"
        )
        self.env_step(self.ctx(root))
        self.assertFalse((self.home / ".config" / "hopover" / "secret-env.sh").exists())

    def test_leaves_a_name_a_shell_cant_export_and_a_value_of_two_lines_to_do(self):
        root = self.make_copy("with")
        odd = {"HOPOVER_TEST_TWO_LINES": "first\nsecond", "HOPOVER-TEST-DASHED": "a value"}
        # The export, written afresh from its names: CodeQL reads a value taken back out of
        # SecretNames and written to a file as a secret stored in clear text.
        names = [self.HELD, self.NOT_KEPT, *odd]
        (root / "data" / "settings" / "windows" / "env-user.json").write_text(
            json.dumps({"Variables": {"EDITOR": "notepad"}, "SecretNames": names}), encoding="utf-8"
        )
        (root / "secrets" / "env-user.json").write_text(
            json.dumps({"Variables": {self.HELD: self.VALUE, **odd}}), encoding="utf-8"
        )
        ctx = self.ctx(root)
        self.env_step(ctx)
        text = self.sourced().read_text(encoding="utf-8")
        for name in odd:
            self.assertNotIn(name, text)
        self.assertEqual(self.secret_names(ctx), [self.NOT_KEPT, *odd])

    @unittest.skipUnless(os.name == "posix", "file modes are Linux's")
    def test_narrows_a_file_an_earlier_restore_left_readable_by_others(self):
        env_file = self.home / ".config" / "hopover" / "secret-env.sh"
        env_file.parent.mkdir(parents=True)
        env_file.write_text("export HOPOVER_TEST_EARLIER='kept'\n", encoding="utf-8")
        env_file.chmod(0o644)
        self.env_step(self.ctx(self.make_copy("with")))
        self.assertEqual(env_file.stat().st_mode & 0o777, 0o600)


class McpServerTests(UnpackedCopyCase):
    """The claude step adding the user MCP servers, with the header and env values a Backup with
    passwords and keys keeps, and leaving the ones it can't add on the to-do list."""

    HEADER = "PlantedMcpHeaderValue0123456789"
    ENV = "PlantedMcpEnvValue0123456789"
    REWRITTEN = 'Bearer "100%" ^a&b|c<d>e!'

    def make_copy(self, name, secrets=True):
        root = super().make_copy(name, secrets)

        def servers(header, value):
            return {
                "user": {
                    "planted-http": {
                        "type": "http",
                        "url": "https://example.invalid/mcp",
                        "headers": {"Authorization": header},
                    },
                    # As Claude Code on Windows writes one: started through cmd /c.
                    "planted-stdio": {
                        "type": "stdio",
                        "command": "cmd",
                        "args": ["/c", "npx", "-y", "planted-server"],
                        "env": {"PLANTED_KEY": value},
                    },
                    "plain-http": {"type": "http", "url": "https://example.invalid/plain"},
                    "percent-http": {
                        "type": "http",
                        "url": "https://example.invalid/percent",
                        "headers": {
                            "Authorization": self.REWRITTEN if header != "<redacted>" else header
                        },
                    },
                    "percent-stdio": {
                        "command": "npx",
                        "args": ["planted%server&!"],
                        "env": {
                            "PLANTED_RAW": self.REWRITTEN if header != "<redacted>" else header
                        },
                    },
                    "untyped-http": {"url": "https://example.invalid/untyped"},
                    "refused-http": {"type": "http", "url": "https://example.invalid/refused"},
                    "bad name&": {"type": "http", "url": "https://example.invalid/bad"},
                    # Commands written for Windows, each in one way only.
                    "windows-shell": {"command": "powershell", "args": ["-NoProfile"]},
                    "windows-script": {"command": "planted.ps1"},
                    "windows-drive": {"command": "C:/Tools/planted"},
                    "windows-path": {"command": "Tools\\planted"},
                },
                "projects": {},
            }

        claude = root / "data" / "settings" / "claude"
        claude.mkdir()
        (claude / "mcp-servers.json").write_text(
            json.dumps(servers("<redacted>", "<redacted>")), encoding="utf-8"
        )
        if secrets:
            whole = root / "secrets" / "settings" / "claude"
            whole.mkdir(parents=True)
            (whole / "mcp-servers.json").write_text(
                json.dumps(servers(f"Bearer {self.HEADER}", self.ENV)), encoding="utf-8"
            )
        return root

    def claude_step(self, ctx):
        """The step with claude installed, listing no servers and refusing refused-http; what it
        ran, and printed. self.servers: the JSON each add-json read on standard input, by name."""
        calls = []
        self.servers = {}
        ctx.tool = lambda name: name == "claude"
        ctx.run.query = lambda cmd, cwd=None: restore_linux.Proc(0, "")
        real = ctx.run.run

        def run(cmd, **kw):
            if not ctx.dry:
                # What claude prints may hold the values: it is captured, never shown.
                self.assertTrue(kw.get("capture"), cmd[:4])
                calls.append(cmd)
                if kw.get("stdin") is not None:
                    self.servers[cmd[3]] = json.loads(kw["stdin"])
                return restore_linux.Proc(1 if cmd[3] == "refused-http" else 0, "")
            return real(cmd, **kw)

        ctx.run.run = run
        out = io.StringIO()
        with mock.patch("sys.stdout", out):
            status = restore_linux.step_claude(ctx)
        return calls, out.getvalue(), status

    def by_hand(self, ctx):
        return [
            n for i in ctx.items if i["code"] == "todo-mcp-servers" for n in i["details"]["names"]
        ]

    def test_adds_each_server_with_its_header_and_env_values_on_standard_input(self):
        ctx = self.ctx(self.make_copy("with"))
        calls, _, status = self.claude_step(ctx)
        self.assertIn(["claude", "mcp", "add-json", "planted-http", "-", "--scope", "user"], calls)
        s = self.servers
        self.assertEqual(
            s["planted-http"],
            {
                "type": "http",
                "url": "https://example.invalid/mcp",
                "headers": {"Authorization": f"Bearer {self.HEADER}"},
            },
        )
        # Linux runs the command itself, not through cmd /c.
        self.assertEqual(s["planted-stdio"]["command"], "npx")
        self.assertEqual(s["planted-stdio"]["args"], ["-y", "planted-server"])
        self.assertEqual(s["planted-stdio"]["env"], {"PLANTED_KEY": self.ENV})
        self.assertEqual(s["plain-http"]["url"], "https://example.invalid/plain")
        self.assertEqual(s["percent-http"]["headers"]["Authorization"], self.REWRITTEN)
        self.assertEqual(s["percent-stdio"]["args"], ["planted%server&!"])
        self.assertEqual(s["percent-stdio"]["env"], {"PLANTED_RAW": self.REWRITTEN})
        self.assertEqual(s["untyped-http"]["type"], "http")
        self.assertEqual(s["percent-stdio"]["type"], "stdio")
        self.assertIn("6 MCP server(s) added", status)

    def test_leaves_a_server_claude_refuses_or_with_a_name_it_cannot_take_to_do_by_hand(self):
        ctx = self.ctx(self.make_copy("with"))
        calls, _, _ = self.claude_step(ctx)
        self.assertNotIn("bad name&", [c[3] for c in calls])
        self.assertIn("refused-http", self.by_hand(ctx))
        self.assertIn("bad name&", self.by_hand(ctx))

    WINDOWS_ONLY = ["windows-shell", "windows-script", "windows-drive", "windows-path"]

    def test_leaves_each_server_written_for_windows_to_do_by_hand(self):
        ctx = self.ctx(self.make_copy("with"))
        calls, _, _ = self.claude_step(ctx)
        self.assertEqual([c[3] for c in calls if c[3] in self.WINDOWS_ONLY], [])
        self.assertEqual(self.by_hand(ctx), ["refused-http", "bad name&", *self.WINDOWS_ONLY])

    def test_prints_neither_value_nor_a_commands_arguments_even_in_a_dry_run(self):
        _, out, _ = self.claude_step(self.ctx(self.make_copy("with"), dry_run=True))
        self.assertIn("planted-http", out)
        self.assertIn("planted-stdio", out)
        self.assertNotIn(self.HEADER, out)
        self.assertNotIn(self.ENV, out)
        self.assertNotIn("planted-server", out)
        self.assertNotIn("100%", out)
        self.assertNotIn(self.REWRITTEN, out)
        self.assertNotIn("planted%server", out)
        self.assertIn(
            "claude mcp add-json planted-stdio --scope user: stdio npx (2 argument(s) not shown)"
            " (with 1 header and env value(s), not shown)",
            out,
        )

    def test_adds_only_the_servers_with_no_values_withheld_from_the_redacted_copy(self):
        ctx = self.ctx(self.make_copy("without", secrets=False))
        calls, _, _ = self.claude_step(ctx)
        self.assertEqual([c[3] for c in calls], ["plain-http", "untyped-http", "refused-http"])
        self.assertEqual(
            self.by_hand(ctx),
            ["planted-http", "planted-stdio", "percent-http", "percent-stdio", "refused-http"]
            + ["bad name&"]
            + self.WINDOWS_ONLY,
        )


class RunnerTests(unittest.TestCase):
    def test_prints_the_label_in_place_of_a_command_that_carries_a_secret(self):
        runner = restore_linux.Runner(SimpleNamespace(is_root=False), dry=True)
        out = io.StringIO()
        with mock.patch("sys.stdout", out):
            runner.run(["tool", "--token", "a planted secret"], label="tool (token not shown)")
        self.assertIn("tool (token not shown)", out.getvalue())
        self.assertNotIn("planted", out.getvalue())

    def test_gives_a_command_its_standard_input_and_never_prints_it(self):
        runner = restore_linux.Runner(SimpleNamespace(is_root=False), dry=False)
        echo = [sys.executable, "-c", "import sys; sys.stdout.write(sys.stdin.read()[::-1])"]
        out = io.StringIO()
        with mock.patch("sys.stdout", out):
            proc = runner.run(echo, label="echo (input not shown)", capture=True, stdin="planted")
        self.assertEqual((proc.code, proc.out), (0, "detnalp"))
        self.assertNotIn("planted", out.getvalue())

    def test_a_question_with_a_time_limit_ends_without_an_answer(self):
        runner = restore_linux.Runner(SimpleNamespace(is_root=False), dry=False)
        proc = runner.query([sys.executable, "-c", "import time; time.sleep(60)"], timeout=1)
        self.assertEqual(proc, restore_linux.Proc(restore_linux.NO_ANSWER, ""))


class DockerVolumesTests(UnpackedCopyCase):
    """The docker-volumes step, over a Backup with two volumes, one of them already here."""

    def restore(self, info=0, volumes=0, skip=()):
        root = self.make_copy("copy")
        folder = root / "extras" / "docker-volumes"
        folder.mkdir()
        for v in ("here", "new"):
            (folder / f"{v}.tgz").write_bytes(b"volume")
        ctx = self.ctx(root)
        ctx.tool = lambda name: info is not None and name == "docker"
        ctx.skip["docker-volumes"] = skip
        self.waits, self.ran = [], []

        def query(cmd, cwd=None, timeout=None):
            self.waits.append(timeout)
            if cmd[1:3] == ["volume", "inspect"]:
                self.inspected.append(cmd[-1])
                return restore_linux.Proc(0, getattr(self, "owner", ""))
            code = info if cmd[1] == "info" else volumes
            names = "here\n" + ("new\n" if getattr(self, "owner", "") else "")
            return restore_linux.Proc(code, "" if code or cmd[1] == "info" else names)

        def run(cmd, **kw):
            self.ran.append(cmd[1:])
            if cmd[1:3] in (["volume", "create"], ["volume", "rm"]):
                self.waits.append(kw.get("timeout"))
                if cmd[2] == "create":
                    if getattr(self, "create_fails", False):
                        return restore_linux.Proc(restore_linux.NO_ANSWER, "")
                    self.owner = cmd[4].partition("=")[2] if "--label" in cmd else ""
                    if getattr(self, "lost_race", False):
                        self.owner = "another-client"
                elif getattr(self, "cleanup_fails", False):
                    return restore_linux.Proc(1, "")
                else:
                    self.owner = ""
            if cmd[1] == "run" and getattr(self, "run_fails", False):
                return restore_linux.Proc(restore_linux.NO_ANSWER, "")
            return restore_linux.Proc(0, "")

        self.inspected = []
        ctx.run.query, ctx.run.run = query, run
        return ctx, restore_linux.step_docker_volumes(ctx)

    def test_a_stuck_create_never_runs_tar_and_names_the_unrestored_volume(self):
        self.create_fails = True
        ctx, status = self.restore()
        self.assertIn("failed: new", status)
        self.assertEqual(self.codes(ctx), ["todo-docker-failed"])
        self.assertEqual(ctx.items[0]["details"], {"names": ["new"]})
        self.assertEqual(len(self.ran), 1)
        self.assertEqual(self.inspected, ["new"])
        self.assertEqual(set(self.waits), {restore_linux.DOCKER_SECONDS})

    def test_no_fill_or_cleanup_when_another_client_created_the_volume_first(self):
        self.lost_race = True
        ctx, status = self.restore()
        self.assertIn("failed: new", status)
        self.assertEqual(self.codes(ctx), ["todo-docker-failed"])
        self.assertEqual(len(self.ran), 1)

    def test_restore_runner_limits_create_and_monitors_volume_transfers(self):
        runner = restore_linux.Runner(SimpleNamespace(is_root=False), dry=False)
        with (
            mock.patch.object(
                restore_linux.subprocess,
                "run",
                side_effect=restore_linux.subprocess.TimeoutExpired("docker", 1),
            ) as run,
            mock.patch.object(restore_linux, "run_volume", return_value=0) as transfer,
        ):
            result = runner.run(["docker", "volume", "create", "new"], timeout=1)
            self.assertEqual(result.code, restore_linux.NO_ANSWER)
            self.assertEqual(run.call_args.kwargs["timeout"], 1)
            runner.run(["docker", "run", "--rm"])
            transfer.assert_called_once_with(["docker", "run", "--rm"])

    def test_failed_fill_removes_only_the_new_volume_and_retries_after_an_outage(self):
        self.run_fails = self.cleanup_fails = True
        ctx, status = self.restore()
        self.assertIn("failed: new", status)
        self.assertEqual(self.ran[-1], ["volume", "rm", "new"])
        self.assertEqual(set(self.waits), {restore_linux.DOCKER_SECONDS})
        self.run_fails = self.cleanup_fails = False
        self.ran.clear()
        self.assertEqual(restore_linux.step_docker_volumes(ctx), "restored 1 of 2")
        self.assertEqual(self.ran[0], ["volume", "rm", "new"])
        self.assertEqual(self.ran[-1][0], "run")
        self.ran.clear()
        self.assertEqual(restore_linux.step_docker_volumes(ctx), "restored 0 of 2")
        self.assertEqual(self.ran, [])

    def test_a_volume_replaced_after_a_failed_restore_is_left_alone(self):
        self.run_fails = self.cleanup_fails = True
        ctx, status = self.restore()
        self.assertIn("failed: new", status)
        self.owner = "another-attempt"
        self.ran.clear()
        self.assertEqual(restore_linux.step_docker_volumes(ctx), "restored 0 of 2")
        self.assertEqual(self.ran, [])

    def test_restores_only_the_volumes_not_here_yet(self):
        ctx, status = self.restore()
        self.assertEqual(status, "restored 1 of 2")
        self.assertEqual(self.ran[0][:3], ["volume", "create", "--label"])
        self.assertEqual(self.ran[0][-1], "new")
        self.assertEqual(self.inspected, ["new"])
        self.assertEqual(set(self.waits), {restore_linux.DOCKER_SECONDS})
        self.assertEqual(len(self.ran), 2)
        self.assertEqual(self.codes(ctx), [])

    def test_only_selected_volumes_need_attention_when_docker_is_missing_or_refuses_access(self):
        for info in (None, 1, 125):
            with self.subTest(info=info):
                shutil.rmtree(self.tmp / "copy", ignore_errors=True)
                ctx, _ = self.restore(info=info, skip=("here",))
                self.assertEqual(self.codes(ctx), ["todo-linux-start-docker"])
                self.assertEqual(ctx.items[0]["details"], {"volumes": 1})
                self.assertIn("log out", ctx.manual[0])
                self.assertEqual(self.ran, [])
                self.assertEqual(self.waits, [] if info is None else [restore_linux.DOCKER_SECONDS])

    def test_leaving_all_volumes_out_needs_no_docker_or_to_do(self):
        ctx, _ = self.restore(info=1, skip=("here", "new"))
        self.assertEqual(self.waits, [])
        self.assertEqual(self.codes(ctx), [])
        self.assertEqual(ctx.plan_hits, 2)

    def test_puts_them_on_the_to_do_list_when_docker_gives_no_answer_or_no_list(self):
        # Without the list, a volume already here would be restored over.
        silent = restore_linux.NO_ANSWER
        for answers in ({"info": silent}, {"volumes": silent}, {"volumes": 1}):
            with self.subTest(answers=answers):
                shutil.rmtree(self.tmp / "copy", ignore_errors=True)
                ctx, status = self.restore(**answers)
                self.assertTrue(status.startswith("skipped: Docker didn't answer"), status)
                self.assertEqual(self.codes(ctx), ["todo-docker-no-answer"])
                self.assertEqual(ctx.items[0]["details"], {"volumes": 2})
                self.assertEqual(self.ran, [])
                self.assertEqual(set(self.waits), {restore_linux.DOCKER_SECONDS})


class BrowsersTests(UnpackedCopyCase):
    """Browser bookmarks and extension lists, and printers: a Windows Backup's browsers item and
    printers.json, put back as Restore.ps1's browsers and printers steps put them back."""

    CHROME = {
        "roots": {
            "bookmark_bar": {
                "type": "folder",
                "name": "Bookmarks bar",
                "children": [{"type": "url", "name": "Docs", "url": "https://example.com/"}],
            }
        }
    }

    def copy_with_browsers(self, plan=None, printers=None, name="browsers"):
        root = self.make_copy(name, secrets=False)
        with zipfile.ZipFile(root / "extras" / "browsers.zip", "w") as z:
            z.writestr("chrome-Default/Bookmarks", json.dumps(self.CHROME))
            z.writestr(
                "chrome-Default/bookmarks.html", "<!DOCTYPE NETSCAPE-Bookmark-file-1> chrome"
            )
            z.writestr("chrome-Default/extensions.html", "<ul>chrome extensions</ul>")
            z.writestr(
                "firefox-default-release/bookmarks.html",
                "<!DOCTYPE NETSCAPE-Bookmark-file-1> firefox",
            )
        profiles = [
            {
                "Key": "chrome/Default",
                "Browser": "chrome",
                "Profile": "Default",
                "Name": "Person 1",
                "Folder": "chrome-Default",
                "Bookmarks": 1,
                "Importable": True,
                "Extensions": 2,
                "LeftOut": False,
            },
            {
                "Key": "firefox/default-release",
                "Browser": "firefox",
                "Profile": "default-release",
                "Name": "default-release",
                "Folder": "firefox-default-release",
                "Bookmarks": 3,
                "Extensions": 0,
                "AsOf": "2026-12-14",
                "LeftOut": False,
            },
        ]
        manifest = root / "extras" / "manifest.json"
        m = json.loads(manifest.read_text(encoding="utf-8"))
        m["Items"].append(
            {
                "Name": "browsers",
                "Kind": "browsers",
                "File": "browsers.zip",
                "Status": "ok",
                "Profiles": profiles,
            }
        )
        manifest.write_text(json.dumps(m), encoding="utf-8")
        if printers is not None:
            folder = root / "data" / "settings" / "windows"
            folder.mkdir(parents=True, exist_ok=True)
            (folder / "printers.json").write_text(json.dumps(printers), encoding="utf-8")
        if plan is not None:
            (root / "data" / "restore-plan.json").write_text(json.dumps(plan), encoding="utf-8")
        return root

    def state(self, installed=True, running=False):
        """Chrome as the restore sees it here, in the scratch home's own folder."""
        chrome = self.home / ".config" / "google-chrome"
        return lambda ctx: {
            "chrome": {"installed": installed, "running": running, "user_data": chrome},
            "edge": {
                "installed": False,
                "running": False,
                "user_data": self.home / ".config" / "microsoft-edge",
            },
        }

    def run_step(self, root, state=None, dry_run=False):
        ctx = self.ctx(root, dry_run=dry_run)
        with mock.patch.object(restore_linux, "browser_state", state or self.state()):
            status = restore_linux.step_browsers(ctx)
        return ctx, status

    def saved(self):
        return self.home / "Documents" / "Bookmarks from your old PC"

    def todos(self, ctx):
        return sorted(
            f"{i['code']}|{i['details'].get('browser', i['details'].get('name'))}"
            for i in ctx.items
        )

    def test_imports_the_main_profile_into_a_chrome_with_none_and_saves_the_rest_as_files(self):
        ctx, status = self.run_step(self.copy_with_browsers())
        self.assertEqual(
            json.loads(
                (self.home / ".config" / "google-chrome" / "Default" / "Bookmarks").read_text()
            ),
            self.CHROME,
        )
        self.assertEqual(
            sorted(
                str(p.relative_to(self.saved())).replace("\\", "/")
                for p in self.saved().rglob("*")
                if p.is_file()
            ),
            [
                "Chrome - Person 1/bookmarks.html",
                "Chrome - Person 1/extensions.html",
                "Firefox - default-release/bookmarks.html",
            ],
        )
        self.assertEqual(
            self.todos(ctx),
            [
                "todo-browser-bookmarks|Firefox",
                "todo-browser-extensions|Chrome",
                "todo-browser-sync|Chrome",
                "todo-browser-sync|Firefox",
            ],
        )
        self.assertTrue(
            status.startswith("imported 1 profile(s)' bookmarks; saved 3 file(s) in "), status
        )

    def test_never_replaces_bookmarks_a_browser_already_has(self):
        mine = self.home / ".config" / "google-chrome" / "Default" / "Bookmarks"
        mine.parent.mkdir(parents=True)
        have = {
            "roots": {
                "bookmark_bar": {
                    "type": "folder",
                    "children": [{"type": "url", "name": "Mine", "url": "https://mine.example/"}],
                }
            }
        }
        mine.write_text(json.dumps(have), encoding="utf-8")
        ctx, _ = self.run_step(self.copy_with_browsers())
        self.assertEqual(json.loads(mine.read_text()), have)
        self.assertIn("todo-browser-bookmarks|Chrome", self.todos(ctx))

    def test_imports_into_a_profile_that_has_no_bookmarks_yet(self):
        empty = self.home / ".config" / "google-chrome" / "Default" / "Bookmarks"
        empty.parent.mkdir(parents=True)
        empty.write_text(
            json.dumps({"roots": {"bookmark_bar": {"type": "folder", "children": []}}}),
            encoding="utf-8",
        )
        ctx, _ = self.run_step(self.copy_with_browsers())
        self.assertEqual(json.loads(empty.read_text()), self.CHROME)
        self.assertNotIn("todo-browser-bookmarks|Chrome", self.todos(ctx))

    def test_leaves_a_running_browser_or_one_not_installed_alone(self):
        for n, state in enumerate((self.state(running=True), self.state(installed=False))):
            with self.subTest(state=state):
                ctx, _ = self.run_step(self.copy_with_browsers(name=f"browsers-{n}"), state=state)
                self.assertFalse((self.home / ".config" / "google-chrome").exists())
                self.assertIn("todo-browser-bookmarks|Chrome", self.todos(ctx))

    def test_keeps_a_file_already_in_documents_and_counts_it(self):
        mine = self.saved() / "Firefox - default-release" / "bookmarks.html"
        mine.parent.mkdir(parents=True)
        mine.write_text("mine", encoding="utf-8")
        _, status = self.run_step(self.copy_with_browsers())
        self.assertEqual(mine.read_text(), "mine")
        self.assertTrue(status.endswith("; 1 already there, kept"), status)

    def test_leaves_out_a_profile_the_plan_unticks(self):
        root = self.copy_with_browsers(plan={"Skip": {"browsers": ["firefox/default-release"]}})
        ctx, _ = self.run_step(root)
        self.assertFalse((self.saved() / "Firefox - default-release").exists())
        self.assertNotIn("todo-browser-sync|Firefox", self.todos(ctx))

    def test_writes_nothing_in_a_dry_run(self):
        _, status = self.run_step(self.copy_with_browsers(), dry_run=True)
        self.assertFalse((self.home / ".config" / "google-chrome").exists())
        self.assertFalse(self.saved().exists())
        self.assertTrue(
            status.startswith("would import 1 profile(s)' bookmarks; would save 3 file(s)"), status
        )

    def test_puts_each_printer_on_the_to_do_list_and_leaves_out_one_the_plan_unticks(self):
        printers = [
            {
                "name": "Office Laser",
                "driver": "HP Universal Printing PCL 6",
                "port": "192.168.1.40",
                "shared": "",
            },
            {"name": "Old Inkjet", "driver": "Canon Inkjet", "port": "USB001", "shared": ""},
        ]
        root = self.copy_with_browsers(
            plan={"Skip": {"printers": ["Old Inkjet"]}}, printers=printers
        )
        ctx = self.ctx(root)
        status = restore_linux.step_printers(ctx)
        self.assertEqual(status, "1 printer(s) on the to-do list")
        self.assertEqual(
            [(i["code"], i["details"]["name"], i["details"]["driver"]) for i in ctx.items],
            [("todo-printer", "Office Laser", "HP Universal Printing PCL 6")],
        )

    def test_runs_both_after_your_files_in_the_settings_group(self):
        names = [n for n, _ in restore_linux.STEPS]
        for step in ("browsers", "printers"):
            self.assertGreater(names.index(step), names.index("your-files"))
            self.assertEqual(restore_linux.step_group(step), "settings")

    def test_imports_no_profile_whose_bookmarks_are_only_in_its_account(self):
        root = self.copy_with_browsers()
        manifest = root / "extras" / "manifest.json"
        m = json.loads(manifest.read_text(encoding="utf-8"))
        for item in m["Items"]:
            for p in item.get("Profiles") or []:
                p["Importable"] = False
        manifest.write_text(json.dumps(m), encoding="utf-8")
        ctx, status = self.run_step(root)
        self.assertFalse((self.home / ".config" / "google-chrome").exists())
        self.assertIn("todo-browser-bookmarks|Chrome", self.todos(ctx))
        self.assertTrue(status.startswith("imported 0 profile(s)' bookmarks"), status)

    def test_says_so_when_the_archive_is_not_there(self):
        root = self.copy_with_browsers()
        (root / "extras" / "browsers.zip").unlink()
        ctx, status = self.run_step(root)
        self.assertTrue(
            status.startswith("skipped: ") and status.endswith("browsers.zip isn't there"), status
        )
        self.assertFalse(self.saved().exists())
        self.assertEqual(ctx.items, [])


if __name__ == "__main__":
    unittest.main()
