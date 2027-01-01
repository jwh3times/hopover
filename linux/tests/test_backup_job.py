"""Tests for linux/backup_job.py, a Back up of this Linux PC in one go, as Back up on Hopover's page
runs it (#33). Each test captures a scratch home, with a stand-in for the system's tools and a real
7-Zip, then opens the Backup it made. They need a 7-Zip on PATH, or the one HOPOVER_TEST_7Z names
(on Windows, the pinned 7zr.exe); without one they are skipped, except in CI, where they fail.

    python3 -m unittest discover -s linux/tests
"""

import contextlib
import hashlib
import io
import json
import os
import shutil
import signal
import stat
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
import backup_job  # noqa: E402
import jobs  # noqa: E402
import restore_linux  # noqa: E402

SEVEN_ZIP = os.environ.get("HOPOVER_TEST_7Z") or backup.find_seven_zip()
PASSWORD = "correct horse battery"
GH_TOKEN = "ghp_" + "Z9y8X7w6V5u4T3s2R1q0P9o8N7m6L5k4J3i2"
UBUNTU = SimpleNamespace(id="ubuntu", base="ubuntu", family="apt")
FLATPAK_USER = ".local/share/flatpak/exports/share/applications"


class Machine:
    """A scratch Linux PC: a filesystem root with a home in it, a dev root, a data folder whose
    config.json names that dev root, and a folder to save the Backup in."""

    def __init__(self, test):
        self.test = test
        self.root = Path(tempfile.mkdtemp(prefix="hopover-backup-job-"))
        test.addCleanup(shutil.rmtree, self.root, True)
        self.home = self.root / "home" / "me"
        self.dev = self.home / "dev"
        self.data = self.root / "data"
        self.dest = self.root / "usb"
        # Where a second copy goes, made by the Back up: the folder it is in is there.
        self.copy = self.root / "cloud" / "Hopover Backups"
        self.jobs = self.root / "job"
        # The Hopover that runs the Back up: a release copy, small.
        self.tool = self.root / "hopover-9.9.9"
        for p in (self.dev, self.data, self.dest, self.copy.parent, self.jobs, self.tool / "lib"):
            p.mkdir(parents=True)
        seven_zip = b"the pinned 7zr.exe"
        (self.tool / "lib/7zr.exe").write_bytes(seven_zip)
        pin = {"sha256": hashlib.sha256(seven_zip).hexdigest()}
        self.write(self.tool / "lib/7zip.json", json.dumps(pin))
        self.write(self.tool / "lib/version.txt", "v9.9.9\n")
        self.write(self.tool / "Hopover.cmd", "@echo off\n")
        self.write(self.tool / "hopover.sh", "#!/usr/bin/env bash\n")
        self.write(self.data / "config.json", json.dumps({"linux": {"devRoot": str(self.dev)}}))
        self.events = self.jobs / "events.jsonl"
        self.staging_modes = []
        # What stat calls the save folder's file system: "msdos" is FAT32, as coreutils and
        # Ubuntu's uutils both say it.
        self.file_system = "ext2/ext3"
        self.copy_file_system = "ext2/ext3"
        env = mock.patch.dict(os.environ, {"HOPOVER_OPTIONS": str(self.root / "no-options.json")})
        env.start()
        test.addCleanup(env.stop)

    def write(self, path, text):
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text, encoding="utf-8", newline="\n")

    def file(self, rel, text):
        self.write(self.home / rel, text)

    def run(self, args):
        """The system's tools: none installed but stat, which names the save folder's file system.
        While they run, the staging folder exists, so its mode is noted then."""
        # Without -f, %T isn't the file system.
        if args[:-1] == ["stat", "-f", "-c", "%T", "--"]:
            # stat reads a folder that's there: the one a new folder goes in, until it's made.
            places = {
                self.dest: self.file_system,
                self.copy: self.copy_file_system,
                self.copy.parent: self.copy_file_system,
            }
            place = Path(args[-1])
            there = place in places and place.is_dir()
            return (0, places[place] + "\n") if there else (1, "")
        for p in (self.jobs / "staging").glob("hopover-backup-*"):
            self.staging_modes.append(stat.S_IMODE(p.stat().st_mode))
        return 127, ""

    def back_up(self, name="Test PC", **kw):
        """The Back up, noting what its staging folder holds when it is handed to be packed."""
        kw.setdefault("password", PASSWORD)
        pack = backup.make_backup

        def packing(source, *args, **kwargs):
            self.handed = sorted(p.relative_to(source).as_posix() for p in Path(source).rglob("*"))
            return pack(source, *args, **kwargs)

        self.handed = None
        patch = mock.patch.object(backup_job.backup, "make_backup", packing)
        patch.start()
        self.test.addCleanup(patch.stop)
        return backup_job.make_linux_backup(
            self.dest,
            name,
            data=self.data,
            home=self.home,
            root=self.root,
            system=UBUNTU,
            run=self.run,
            staging_dir=self.jobs / "staging",
            event_log=self.events,
            seven_zip=SEVEN_ZIP,
            tool=self.tool,
            **kw,
        )

    def unpack(self, path, password=PASSWORD):
        """The Backup's files, unpacked by 7-Zip directly (the password on its command line is
        fine in a test)."""
        out = self.root / "unpacked"
        shutil.rmtree(out, ignore_errors=True)
        r = subprocess.run(
            [SEVEN_ZIP, "x", f"-p{password}", f"-o{out}", "-y", str(path)],
            capture_output=True,
            text=True,
        )
        self.test.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        return out

    def event_list(self):
        _, events, _ = jobs.read_job_events(self.events)
        return events


class NeedsSevenZip(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        if not SEVEN_ZIP:
            if os.environ.get("CI"):
                raise RuntimeError("No 7-Zip on this runner: CI installs the 7zip package.")
            raise unittest.SkipTest("no 7-Zip: install the 7zip package, or set HOPOVER_TEST_7Z")


class MakesTheBackup(NeedsSevenZip):
    def test_room_before_staging_counts_both_copies_on_one_filesystem(self):
        m = Machine(self)
        m.file("Downloads/keep", "abc")
        m.file("Downloads/Old/skip", "old")
        m.file("dev/notes/skip", "not selected")
        m.file(".ssh/key", "not included")
        m.write(
            m.data / "restore-plan.json",
            '{"Skip":{"your-files":["Downloads/Old"],"extras":["dev-folder-notes"]}}',
        )
        needed = 2 * (2**30 + 3)
        with (
            mock.patch.object(shutil, "disk_usage", return_value=SimpleNamespace(free=needed - 1)),
            self.assertRaisesRegex(backup.BackupError, str(needed)),
        ):
            m.back_up(with_keys=False)
        self.assertIsNone(m.handed)
        self.assertEqual(list(m.dest.iterdir()), [])
        self.assertEqual(list((m.jobs / "staging").iterdir()), [])
        events = m.event_list()
        self.assertEqual([e["type"] for e in events], ["job-finished"])
        self.assertFalse(events[0]["ok"])
        self.assertEqual(events[0]["code"], "no-room")
        self.assertEqual(events[0]["details"]["bytes"], 3)
        drives = events[0]["details"]["drives"]
        self.assertEqual(len(drives), 1)
        self.assertEqual((drives[0]["needed"], drives[0]["free"]), (needed, needed - 1))
        with mock.patch.object(shutil, "disk_usage", return_value=SimpleNamespace(free=needed)):
            self.assertTrue(Path(m.back_up(with_keys=False).path).is_file())

    @unittest.skipUnless(Path("/dev/shm").is_dir(), "needs a second Linux filesystem")
    def test_room_on_separate_filesystems_reports_only_the_short_destination(self):
        m = Machine(self)
        if m.jobs.stat().st_dev == Path("/dev/shm").stat().st_dev:
            self.skipTest("temporary files already on /dev/shm")
        with tempfile.TemporaryDirectory(dir="/dev/shm") as usb:
            m.dest = Path(usb)

            def space(path):
                return SimpleNamespace(free=123 if Path(path) == m.dest else 2**30)

            with (
                mock.patch.object(shutil, "disk_usage", space),
                self.assertRaises(backup.BackupError),
            ):
                m.back_up(steps=["catalog"])
            self.assertEqual(
                m.event_list()[-1]["details"],
                {"bytes": 0, "drives": [{"drive": usb, "needed": 2**30, "free": 123}]},
            )

    def test_room_and_staging_agree_on_gitignored_files_when_keys_are_off(self):
        m = Machine(self)
        (m.dev / "app/.git").mkdir(parents=True)
        m.file("dev/app/.env", "KEY=fixture")

        def run(args):
            if args[0] != "git":
                return 127, ""
            return 0, ".env\n" if "ls-files" in args else ""

        m.run = run
        with mock.patch.object(shutil, "disk_usage", return_value=SimpleNamespace(free=2**31)):
            m.back_up(with_keys=False)
            self.assertNotIn("extras/dev-local-files.zip", m.handed)
            with self.assertRaises(backup.BackupError):
                m.back_up(name="With keys", with_keys=True)
        self.assertEqual(m.event_list()[-1]["details"]["bytes"], len("KEY=fixture"))

    def test_extension_store_links_require_an_official_update_host(self):
        m = Machine(self)
        urls = {
            "aaaa": "https://CLIENTS2.GOOGLE.COM/service/update2/crx",
            "bbbb": "https://edge.microsoft.com/extensionwebstorebase/v1/crx",
            "cccc": "https://example.invalid/edge.microsoft.com",
            "dddd": "https://example.invalid/?next=clients2.google.com",
            "eeee": "https://edge.microsoft.com.example.invalid/",
            "ffff": "https://clients2.google.com@example.invalid/",
            "gggg": "https://[invalid",
            "hhhh": "https://other.google.com/",
            "iiii": "http://edge.microsoft.com/",
            "jjjj": "https://clients2.google.com:8443/",
            "kkkk": "https://user@edge.microsoft.com/",
            "llll": "https://clients2.google.com:invalid/",
            "mmmm": None,
        }
        for ident, url in urls.items():
            m.file(
                f".config/google-chrome/Default/Extensions/{ident}/1/manifest.json",
                json.dumps({"name": f"Tool {ident}", "update_url": url}),
            )
        out = m.unpack(m.back_up().path)
        with zipfile.ZipFile(out / "extras/browsers.zip") as archive:
            (page,) = archive.namelist()
            html = archive.read(page).decode("utf-8")
        self.assertIn("chromewebstore.google.com/detail/aaaa", html)
        self.assertIn("microsoftedge.microsoft.com/addons/detail/bbbb", html)
        self.assertEqual(html.count("<a href="), 2)
        for ident in urls:
            self.assertIn(f"Tool {ident}", html)

    def test_flatpak_choice_still_applies_after_native_profile_disappears(self):
        m = Machine(self)
        flatpak = ".var/app/com.google.Chrome/config/google-chrome/Default"
        m.file(f"{flatpak}/Extensions/abcd/1/manifest.json", '{"name":"Reader"}')
        selected = m.unpack(m.back_up("Selected").path)
        manifest = json.loads((selected / "extras/manifest.json").read_text(encoding="utf-8"))
        browsers = next(item for item in manifest["Items"] if item["Name"] == "browsers")
        (profile,) = browsers["Profiles"]
        self.assertEqual(profile["Key"], "chrome/Default (Flatpak)")
        with zipfile.ZipFile(selected / "extras/browsers.zip") as archive:
            self.assertIn(b"Reader", archive.read(f"{profile['Folder']}/extensions.html"))

        m.write(m.data / "restore-plan.json", '{"Skip":{"browsers":["chrome/Default (Flatpak)"]}}')
        out = m.unpack(m.back_up("Unticked").path)
        self.assertFalse((out / "extras/browsers.zip").exists())

    def test_bad_firefox_index_does_not_drop_localised_chrome_extensions(self):
        m = Machine(self)
        m.file(".mozilla/firefox/profiles.ini", "not an ini file")
        m.file(".config/google-chrome/Default/Extensions/aaaa/1/manifest.json", "{")
        extension = ".config/google-chrome/Default/Extensions/abcd/1"
        m.file(f"{extension}/manifest.json", '{"name":"__MSG_title__","default_locale":"en"}')
        m.file(f"{extension}/_locales/en/messages.json", '{"title":{"message":"Read later"}}')
        out = m.unpack(m.back_up().path)
        entries = json.loads((out / "extras/manifest.json").read_text("utf-8"))["Items"]
        item = next(i for i in entries if i["Name"] == "browsers")
        self.assertEqual(item["Status"], "PARTIAL")
        with zipfile.ZipFile(out / "extras/browsers.zip") as z:
            self.assertIn(b"Read later", z.read(item["Profiles"][0]["Folder"] + "/extensions.html"))

    def test_unticked_firefox_profile_inside_documents_stays_private(self):
        m = Machine(self)
        profile = m.home / "Documents/firefox"
        m.file(
            ".mozilla/firefox/profiles.ini",
            f"[Profile0]\nName=Work\nIsRelative=0\nPath={profile}\n",
        )
        m.file("Documents/firefox/cookies.sqlite", "PRIVATE")
        m.file(
            "Documents/firefox/extensions.json",
            '{"addons":[{"id":"PRIVATE","location":"app-profile","type":"extension"}]}',
        )
        m.file("Documents/letter", "keep")
        m.write(m.data / "restore-plan.json", '{"Skip":{"browsers":["firefox/Work"]}}')
        out = m.unpack(m.back_up().path)
        with zipfile.ZipFile(out / "extras/files-documents.zip") as z:
            self.assertEqual(z.namelist(), ["letter"])
        self.assertFalse((out / "extras/browsers.zip").exists())

    def test_printer_choices_reach_restore_as_todos_without_device_uris(self):
        m = Machine(self)
        m.write(m.data / "restore-plan.json", '{"Skip":{"printers":["Old"]}}')
        m.run = lambda args: (
            (
                0,
                "device for Laser: ipps://me:PRIVATE@printer.invalid/queue\ndevice for Old: usb://Old\n",
            )
            if args == ["lpstat", "-v"]
            else (127, "")
        )
        out = m.unpack(m.back_up().path)
        ctx = self.restore_context(m, out)
        restore_linux.step_printers(ctx)
        ctx.todo.assert_called_once()
        code, details, _ = ctx.todo.call_args.args
        self.assertEqual(code, "todo-printer")
        self.assertEqual(details, {"name": "Laser", "driver": "CUPS", "port": "IPPS", "shared": ""})
        self.assertFalse(any(b"PRIVATE" in f.read_bytes() for f in out.rglob("*") if f.is_file()))

    def write_firefox_profile(self, m, base):
        m.file(f"{base}/profiles.ini", "[Profile0]\nName=Work\nIsRelative=1\nPath=abc.work\n")
        profile = f"{base}/abc.work"
        m.file(f"{profile}/places.sqlite", "PRIVATE")
        m.file(
            f"{profile}/extensions.json",
            json.dumps(
                {
                    "addons": [
                        {
                            "id": "reader@example.org",
                            "location": "app-profile",
                            "type": "extension",
                            "defaultLocale": {"name": "Reader"},
                        },
                        {"id": "PRIVATE", "location": "app-system-defaults", "type": "extension"},
                    ]
                }
            ),
        )
        links = [
            {"type": "text/x-moz-place", "title": "Read", "uri": "https://read.invalid/"},
            {"type": "text/x-moz-place", "uri": "place:PRIVATE"},
        ]
        data = json.dumps(
            {
                "children": [
                    {
                        "type": "text/x-moz-place-container",
                        "root": "toolbarFolder",
                        "children": links,
                    }
                ]
            }
        ).encode()
        # A literal run, a backwards match for the four letters of 'Read', then the final literals.
        start = data.index(b"Read")
        data = data[:start] + b"ReadRead" + data[start + 4 :]
        block = bytes([240, start + 4 - 15]) + data[: start + 4] + b"\x04\x00"
        block += bytes([240, len(data) - start - 8 - 15]) + data[start + 8 :]
        m.file(f"{profile}/bookmarkbackups/bookmarks-2025-01-01.jsonlz4", "old")
        latest = m.home / profile / "bookmarkbackups/bookmarks-2026-02-03_2_hash.jsonlz4"
        latest.write_bytes(b"mozLz40\0" + len(data).to_bytes(4, "little") + block)

    def test_native_firefox_backup_keeps_legacy_exclusions_and_saves_the_new_profile_once(self):
        m = Machine(self)
        legacy = m.home / ".mozilla/firefox"
        m.write(legacy / "profiles.ini", "[Profile0]\nName=Work\nIsRelative=1\nPath=work\n")
        m.write(
            legacy / "work/extensions.json",
            '{"addons":[{"id":"omitted","location":"app-profile","type":"extension"}]}',
        )
        base = ".config/mozilla/firefox"
        self.write_firefox_profile(m, base)
        with (m.home / base / "profiles.ini").open("a", encoding="utf-8") as f:
            f.write("[Profile1]\nName=Alias\nIsRelative=1\nPath=abc.work\n")
        m.write(m.data / "restore-plan.json", '{"Skip":{"browsers":["firefox/Work"]}}')
        out = m.unpack(m.back_up().path)
        entries = json.loads((out / "extras/manifest.json").read_text("utf-8"))["Items"]
        keys = [p["Key"] for i in entries if i["Name"] == "browsers" for p in i["Profiles"]]
        self.assertEqual(keys, ["firefox/Work (2)"])
        with zipfile.ZipFile(out / "extras/browsers.zip") as z:
            self.assertCountEqual(
                z.namelist(), ["profile-0/bookmarks.html", "profile-0/extensions.html"]
            )
            self.assertIn(b"ReadRead", z.read("profile-0/bookmarks.html"))
            self.assertIn(b"Reader", z.read("profile-0/extensions.html"))
            self.assertNotIn(b"omitted", z.read("profile-0/extensions.html"))

    def test_firefox_restores_newest_bookmarks_and_only_user_extensions(self):
        m = Machine(self)
        self.write_firefox_profile(m, "snap/firefox/common/.mozilla/firefox")
        out = m.unpack(m.back_up().path)
        ctx = self.restore_context(m, out)
        with mock.patch.object(restore_linux, "browser_state", return_value={}):
            restore_linux.step_browsers(ctx)
        todos = {call.args[0]: call.args[1] for call in ctx.todo.call_args_list}
        html = Path(todos["todo-browser-bookmarks"]["path"]).read_text("utf-8")
        self.assertIn("ReadRead", html)
        self.assertIn("PERSONAL_TOOLBAR_FOLDER", html)
        extensions = Path(todos["todo-browser-extensions"]["path"]).read_text("utf-8")
        self.assertIn("Reader", extensions)
        self.assertIn("reader%40example.org", extensions)
        self.assertNotIn("PRIVATE", html + extensions)
        with zipfile.ZipFile(out / "extras/browsers.zip") as z:
            self.assertEqual(
                sorted(Path(f).name for f in z.namelist()), ["bookmarks.html", "extensions.html"]
            )

    def restore_context(self, m, out):
        return SimpleNamespace(
            args=SimpleNamespace(extras=str(out / "extras")),
            settings=out / "data/settings",
            sys=SimpleNamespace(home=m.root / "new"),
            dry=False,
            planned=lambda *_: True,
            todo=mock.Mock(),
        )

    def test_chromium_profiles_restore_only_bookmarks_and_extension_lists(self):
        m = Machine(self)
        chrome = ".config/google-chrome/Default"
        edge = ".var/app/com.microsoft.Edge/config/microsoft-edge/Profile 2"
        m.write(m.data / "restore-plan.json", '{"Skip":{"browsers":["chrome/Profile 1"]}}')
        for folder, title in (
            (chrome, "Café & tea"),
            (edge, "Edge"),
            (".config/google-chrome/Profile 1", "OMITTED"),
        ):
            link = {"type": "url", "name": title, "url": "https://example.invalid/a?x=1&y=2"}
            bar = {"name": "Toolbar", "children": [link]}
            m.file(
                f"{folder}/Bookmarks",
                json.dumps({"roots": {"bookmark_bar": bar}, "sync_metadata": "PRIVATE"}),
            )
            m.file(f"{folder}/Cookies", "PRIVATE")
        m.file(
            f"{chrome}/AccountBookmarks",
            '{"roots":{"other":{"children":[{"type":"url","url":"https://account.invalid/","name":"Cloud"}]}}}',
        )
        m.file(
            f"{chrome}/Extensions/abcd/1.0/manifest.json",
            '{"name":"A <tool>","update_url":"https://clients2.google.com/service/update2/crx"}',
        )
        m.file(f"{chrome}/Extensions/abcd/1.0/script.js", "PRIVATE")
        out = m.unpack(m.back_up(with_keys=False).path)
        with zipfile.ZipFile(out / "extras/browsers.zip") as z:
            payload = b"".join(z.read(f) for f in z.namelist())
            self.assertNotIn(b"PRIVATE", payload)
            self.assertNotIn(b"OMITTED", payload)
            self.assertIn("Café &amp; tea".encode(), payload)
            self.assertIn(b"https://account.invalid/", payload)
            self.assertIn(b"A &lt;tool&gt;", payload)
            self.assertIn(b"chromewebstore.google.com/detail/abcd", payload)
        ctx = self.restore_context(m, out)
        dest = ctx.sys.home / ".config/google-chrome"
        state = {"chrome": {"installed": True, "running": False, "user_data": dest}}
        with mock.patch.object(restore_linux, "browser_state", return_value=state):
            restore_linux.step_browsers(ctx)
        self.assertIn("Café & tea", (dest / "Default/Bookmarks").read_text("utf-8"))
        todos = {(c.args[0], c.args[1]["browser"]) for c in ctx.todo.call_args_list}
        self.assertIn(("todo-browser-extensions", "Chrome"), todos)
        self.assertIn(("todo-browser-bookmarks", "Edge"), todos)
        self.assertIn(("todo-browser-sync", "Chrome"), todos)

    def test_unreadable_and_enterprise_wifi_do_not_hide_other_networks(self):
        m = Machine(self)
        modes = {"Office": "wpa-eap", "Denied": "wpa-psk", "Cafe": "owe", "Home": "sae", "Free": ""}
        requested = []

        def run(args):
            if args[0] != "nmcli":
                return 127, ""
            if args[-1] == "show":
                return 0, "".join(f"{name}:wifi:{name}\n" for name in modes)
            name = args[-1]
            if "--show-secrets" in args:
                requested.append(name)
                return (4, "denied-secret\n") if name == "Denied" else (0, "短い\n")
            return 0, (
                f"connection.id:{name}\n802-11-wireless.ssid:{name}\n"
                "802-11-wireless.mode:infrastructure\n802-11-wireless.hidden:no\n"
                + (f"802-11-wireless-security.key-mgmt:{modes[name]}\n" if modes[name] else "")
            )

        m.run = run
        out = m.unpack(m.back_up().path)
        entries = json.loads((out / "extras/manifest.json").read_text(encoding="utf-8"))["Items"]
        wifi = next(i for i in entries if i["Name"] == "wifi")
        self.assertEqual(wifi["Status"], "PARTIAL")
        self.assertEqual(requested, ["Denied", "Home"])
        with zipfile.ZipFile(out / "extras/wifi.zip") as z:
            profiles = [restore_linux.read_wifi_profile(z.read(f)) for f in z.namelist()]
        self.assertEqual(
            {p["name"]: (p["security"], p["key"]) for p in profiles},
            {"Cafe": ("OWE", ""), "Home": ("WPA3SAE", "短い"), "Free": ("open", "")},
        )
        self.assertNotIn("denied-secret", str(entries) + str(m.event_list()))

    def test_selected_wifi_survives_encrypted_backup_and_restore(self):
        m = Machine(self)
        m.write(m.data / "restore-plan.json", '{"Skip":{"wifi":["Guest"]}}')
        calls = []
        key = " test<&:pass "

        def run(args):
            if args[0] != "nmcli":
                return 127, ""
            calls.append(args)
            if args[-1] == "show":
                return 0, "a:wifi:Home\nb:wifi:Guest\n"
            if args[-1] != "a":
                raise AssertionError("read an unticked profile")
            if "--show-secrets" in args:
                return 0, key + "\n"
            return 0, (
                "connection.id:Home\n802-11-wireless.ssid: Café & Co \n"
                "802-11-wireless.mode:\n802-11-wireless.hidden:yes\n"
                "802-11-wireless-security.key-mgmt:wpa-psk\n"
            )

        m.run = run
        made = m.back_up()
        self.assertEqual(
            backup.test_backup(made.path, "wrong password", SEVEN_ZIP).result, "wrong-password"
        )
        out = m.unpack(made.path)
        manifest = (out / "extras/manifest.json").read_text(encoding="utf-8")
        self.assertNotIn(key, manifest + str(m.event_list()) + str(calls))
        wifi = next(i for i in json.loads(manifest)["Items"] if i["Name"] == "wifi")
        (network,) = wifi["Networks"]
        self.assertEqual(network["Name"], "Home")
        self.assertEqual(network["Security"], "WPA2PSK")
        self.assertEqual(network["Encryption"], "AES")
        self.assertTrue(network["Hidden"])
        self.assertFalse(network["LeftOut"])
        with zipfile.ZipFile(out / "extras/wifi.zip") as profiles:
            self.assertEqual(len(profiles.namelist()), 1)
        runner = mock.Mock()
        runner.query.return_value = restore_linux.Proc(0, "")
        ctx = SimpleNamespace(
            args=SimpleNamespace(extras=str(out / "extras")),
            dry=False,
            planned=lambda *_: True,
            tool=lambda name: name == "nmcli",
            run=runner,
        )
        restore_linux.step_wifi(ctx)
        runner.write_root_file.assert_called_once()
        saved = runner.write_root_file.call_args
        self.assertEqual(saved.kwargs["mode"], "600")
        self.assertIn("ssid=32;67;97;102;195;169;32;38;32;67;111;32;", saved.args[1])
        self.assertIn("hidden=true", saved.args[1])
        self.assertIn("psk=\\stest<&:pass \n", saved.args[1])
        calls.clear()
        without = m.unpack(m.back_up("Without", with_keys=False).path)
        self.assertFalse((without / "extras/wifi.zip").exists())
        self.assertEqual(calls, [])

    def pc(self):
        m = Machine(self)
        m.file(".gitconfig", "[user]\n\tname = Someone\n")
        m.file(".bashrc", f"export GITHUB_TOKEN={GH_TOKEN}\n")
        m.file(".ssh/id_ed25519", "a private key\n")
        m.file(
            f"{FLATPAK_USER}/org.mozilla.firefox.desktop",
            "[Desktop Entry]\nType=Application\nName=Firefox\nExec=firefox\n"
            "X-Flatpak=org.mozilla.firefox\n",
        )
        m.write(m.dev / "notes" / "plan.txt", "a plan\n")
        m.write(m.data / "NOTES.md", "# My notes\n")
        return m

    def test_makes_a_backup_from_linux_that_opens_with_its_password(self):
        m = self.pc()
        made = m.back_up()
        self.assertEqual(made.path, str(m.dest / "Test PC.hopover.7z"))
        self.assertEqual(backup.test_backup(made.path, PASSWORD, SEVEN_ZIP).result, "ok")
        self.assertEqual(
            backup.test_backup(made.path, "wrong horse battery", SEVEN_ZIP).result,
            "wrong-password",
        )
        manifest = backup.read_manifest(made.path, PASSWORD, SEVEN_ZIP).manifest
        self.assertEqual(manifest["sourceOs"], "linux")
        self.assertTrue(manifest["encrypted"])
        self.assertEqual(manifest["captured"], ["catalog", "settings", "extras"])
        self.assertEqual(
            manifest["apps"], [{"catalogKey": "Mozilla.Firefox", "flatpak": "org.mozilla.firefox"}]
        )
        self.assertIn("apps", manifest["groups"])

    def test_holds_the_settings_the_extras_and_the_data_folder_s_options_and_notes(self):
        m = self.pc()
        out = m.unpack(m.back_up().path)
        self.assertIn("name = Someone", (out / "data/settings/dev/gitconfig").read_text("utf-8"))
        self.assertEqual((out / "data/NOTES.md").read_text("utf-8"), "# My notes\n")
        config = json.loads((out / "data/config.json").read_text("utf-8"))
        self.assertEqual(config["linux"]["devRoot"], str(m.dev))
        items = json.loads((out / "extras/manifest.json").read_text("utf-8"))["Items"]
        self.assertIn("dev-folder-notes", [i["Name"] for i in items])

    def test_includes_passwords_and_keys_when_asked(self):
        m = self.pc()
        made = m.back_up()
        out = m.unpack(made.path)
        held = json.loads((out / "secrets/env-user.json").read_text("utf-8"))
        self.assertEqual(held["Variables"], {"GITHUB_TOKEN": GH_TOKEN})
        self.assertTrue((out / "extras/app-ssh.zip").is_file())
        manifest = backup.read_manifest(made.path, PASSWORD, SEVEN_ZIP).manifest
        self.assertTrue(manifest["includesPasswordsAndKeys"])

    def test_leaves_passwords_and_keys_out_when_told_to(self):
        m = self.pc()
        made = m.back_up(with_keys=False)
        out = m.unpack(made.path)
        self.assertFalse((out / "secrets").exists())
        self.assertFalse((out / "extras/app-ssh.zip").exists())
        for f in out.rglob("*"):
            if f.is_file():
                self.assertNotIn(GH_TOKEN.encode(), f.read_bytes(), f)
        manifest = backup.read_manifest(made.path, PASSWORD, SEVEN_ZIP).manifest
        self.assertFalse(manifest["includesPasswordsAndKeys"])
        # Not even captured, only to be removed when it's packed.
        self.assertFalse([p for p in m.handed if p.startswith("secrets") or "app-ssh" in p])

    def test_an_option_naming_the_ssh_keys_doesnt_add_them_without_passwords_and_keys(self):
        m = self.pc()
        m.write(
            m.data / "config.json",
            json.dumps({"linux": {"devRoot": str(m.dev)}, "appData": {"include": ["app-*"]}}),
        )
        m.back_up(with_keys=False)
        self.assertFalse([p for p in m.handed if "app-ssh" in p])

    def test_an_option_leaving_the_ssh_keys_out_holds_with_passwords_and_keys(self):
        m = self.pc()
        m.write(
            m.data / "config.json",
            json.dumps({"linux": {"devRoot": str(m.dev)}, "appData": {"exclude": ["app-ssh"]}}),
        )
        out = m.unpack(m.back_up().path)
        self.assertFalse((out / "extras/app-ssh.zip").exists())
        self.assertTrue((out / "secrets").is_dir())

    def test_leaves_out_what_the_data_folders_plan_turns_off(self):
        m = self.pc()
        plan = {
            "SkipSteps": ["app-data"],
            "LinuxSkipSteps": ["git-config"],
            "Skip": {"extras": ["dev-folder-notes"]},
        }
        m.write(m.data / "restore-plan.json", json.dumps(plan))
        out = m.unpack(m.back_up().path)
        self.assertFalse((out / "extras/dev-folder-notes.zip").exists())
        self.assertFalse((out / "extras/app-ssh.zip").exists())
        items = {
            i["Name"]: i
            for i in json.loads((out / "extras/manifest.json").read_text("utf-8"))["Items"]
        }
        self.assertEqual(items["dev-folder-notes"]["Note"], "left out by the plan")
        self.assertEqual(json.loads((out / "data/restore-plan.json").read_text("utf-8")), plan)

    def test_saves_in_pieces_on_a_fat32_drive_that_open_as_one_backup(self):
        m = self.pc()
        m.file_system = "msdos"
        made = m.back_up()
        self.assertEqual(made.path, str(m.dest / "Test PC.hopover.7z.001"))
        self.assertEqual(
            sorted(p.name for p in m.dest.iterdir()),
            ["Hopover", "START HERE.txt", "Test PC.hopover.7z.001"],
        )
        self.assertEqual(backup.test_backup(made.path, PASSWORD, SEVEN_ZIP).result, "ok")
        found = backup.find_backups([m.dest])
        self.assertEqual([(b.name, b.path, b.split) for b in found], [("Test PC", made.path, True)])

    def test_says_a_fat32_drive_is_why_the_backup_is_in_pieces(self):
        for file_system, split_mb, said in (
            ("msdos", 0, True),
            ("ext2/ext3", 0, False),
            ("msdos", 1, False),
        ):
            with self.subTest(file_system=file_system, split_mb=split_mb):
                m = Machine(self)
                m.file_system = file_system
                with contextlib.redirect_stdout(io.StringIO()) as printed:
                    m.back_up(steps=[], split_mb=split_mb)
                self.assertEqual("FAT32" in printed.getvalue(), said)
                self.assertEqual("pieces of 4000 MB" in printed.getvalue(), said)
                self.assertNotIn(" pieces)", printed.getvalue(), "it is one file")

    def run_main(self, m, *args):
        """backup_job.py's command line, capturing nothing: its exit code, output and errors."""
        args = ["--destination", m.dest, "--name", "Test PC", "--data", m.data, *args]
        args += ["--staging-dir", m.jobs / "staging", "--event-log", m.events, "--steps", ","]
        stdin = SimpleNamespace(isatty=lambda: False, buffer=io.BytesIO(f"{PASSWORD}\n".encode()))
        self.addCleanup(signal.signal, signal.SIGTERM, signal.getsignal(signal.SIGTERM))
        with (
            mock.patch.object(sys, "stdin", stdin),
            mock.patch.object(backup, "find_seven_zip", return_value=SEVEN_ZIP),
            mock.patch.object(backup_job, "TOOL", m.tool),
            contextlib.redirect_stdout(io.StringIO()) as printed,
            contextlib.redirect_stderr(io.StringIO()) as errors,
        ):
            code = backup_job.main([str(a) for a in args])
        return code, printed.getvalue(), errors.getvalue()

    def test_says_where_the_backup_is_when_only_its_copy_failed(self):
        m = Machine(self)
        m.copy.mkdir()
        failed = backup.BackupError("the drive is full")
        with mock.patch.object(backup, "copy_backup", side_effect=failed):
            code, _, errors = self.run_main(m, "--copy-to", m.copy)
        self.assertEqual(code, 1)
        self.assertIn("the drive is full", errors)
        self.assertIn(f"The Backup itself is saved at {m.dest / 'Test PC.hopover.7z'}", errors)
        self.assertNotIn("No Backup was made", errors)
        self.assertEqual(list(m.copy.iterdir()), [], "no tool where there is no Backup")

    def test_split_mb_writes_pieces_of_that_size_that_unpack_whole(self):
        m = Machine(self)
        notes = os.urandom(2_500_000)
        (m.data / "NOTES.md").write_bytes(notes)
        # No capture step: the data folder's notes alone fill the pieces.
        code, printed, _ = self.run_main(m, "--split-mb", "1")
        self.assertEqual(code, 0)
        self.assertIn(" MB in 3 pieces)", printed)
        saved = sorted(m.dest.glob("*.7z*"))
        self.assertEqual([p.name for p in saved], [f"Test PC.hopover.7z.00{n}" for n in (1, 2, 3)])
        self.assertEqual([p.stat().st_size for p in saved[:2]], [1_048_576, 1_048_576])
        self.assertEqual(m.event_list()[-1]["details"]["pieces"], 3)
        first = str(saved[0])
        copy = backup.expand_backup(first, PASSWORD, m.root / "restore", seven_zip=SEVEN_ZIP)
        self.assertEqual(Path(copy.folder, "data/NOTES.md").read_bytes(), notes)

    def test_backup_names_docker_and_why_the_volumes_were_left_out(self):
        m = Machine(self)
        run = m.run
        m.run = lambda args: (1, "") if args[0] == "docker" else run(args)
        m.back_up(steps=["extras"])
        notes = [e for e in m.event_list() if e["type"] == "message" and e.get("step") == "extras"]
        self.assertEqual([e["code"] for e in notes], ["docker-volumes-left-out"])
        self.assertEqual(notes[0]["details"], {"reason": "stopped"})

    def test_says_how_it_goes_in_the_job_s_events(self):
        m = self.pc()
        made = m.back_up()
        events = m.event_list()
        steps = [(e["type"], e.get("step")) for e in events if e["type"].startswith("step-")]
        self.assertEqual(
            steps,
            [
                (kind, step)
                for step in ("catalog", "settings", "extras", "pack")
                for kind in ("step-started", "step-finished")
            ],
        )
        files = [e for e in events if e["type"] == "item"]
        self.assertEqual(
            [(e["code"], e["details"]["path"]) for e in files], [("backup-file", made.path)]
        )
        self.assertEqual([e["percent"] for e in events if e["type"] == "percent"][-1], 100)
        self.assertEqual([e for e in events if e.get("code") == "only-some-steps"], [])
        end = events[-1]
        self.assertEqual(
            (end["type"], end["ok"], end["code"]), ("job-finished", True, "backup-made")
        )
        self.assertEqual(end["details"]["path"], made.path)
        self.assertEqual(end["details"]["pieces"], 1)
        self.assertTrue(end["details"]["encrypted"])

    def test_leaves_hopover_and_start_here_beside_the_backup(self):
        m = self.pc()
        m.back_up("Laptop before reinstall")
        for f in ("Hopover.cmd", "hopover.sh", "lib/7zr.exe"):
            self.assertEqual(
                (m.dest / "Hopover" / f).read_bytes(), (m.tool / f).read_bytes(), f"{f} is whole"
            )
        start = (m.dest / "START HERE.txt").read_text("utf-8")
        self.assertIn("  Laptop before reinstall.hopover.7z   made 20", start)
        self.assertIn("  bash Hopover/hopover.sh", start)
        self.assertIn("Hopover.cmd", start)
        self.assertEqual(self.problems(m), [])

    def test_leaves_your_own_hopover_folder_alone_and_says_so(self):
        m = Machine(self)
        m.write(m.dest / "Hopover" / "mine.txt", "yours")
        made = m.back_up(steps=[])
        self.assertEqual([p.name for p in (m.dest / "Hopover").iterdir()], ["mine.txt"])
        self.assertEqual(self.problems(m), [("tool-folder-taken", str(m.dest / "Hopover"))])
        self.assertEqual(m.event_list()[-1]["code"], "backup-made")
        self.assertEqual(backup.test_backup(made.path, PASSWORD, SEVEN_ZIP).result, "ok")
        self.assertIn("releases/latest", (m.dest / "START HERE.txt").read_text("utf-8"))

    def test_keeps_the_backup_when_hopover_cant_be_saved_beside_it(self):
        m = Machine(self)
        # A clone git can't read.
        (m.tool / ".git").mkdir()
        made = m.back_up(steps=[])
        self.assertEqual(self.problems(m), [("tool-folder-failed", str(m.dest / "Hopover"))])
        self.assertEqual(m.event_list()[-1]["code"], "backup-made")
        self.assertEqual(backup.test_backup(made.path, PASSWORD, SEVEN_ZIP).result, "ok")
        self.assertIn("releases/latest", (m.dest / "START HERE.txt").read_text("utf-8"))

    def test_keeps_the_backup_when_start_here_cant_be_written(self):
        m = Machine(self)
        (m.dest / "START HERE.txt").mkdir()
        made = m.back_up(steps=[])
        self.assertEqual(self.problems(m), [("start-here-failed", str(m.dest / "START HERE.txt"))])
        self.assertEqual(m.event_list()[-1]["code"], "backup-made")
        self.assertEqual(backup.test_backup(made.path, PASSWORD, SEVEN_ZIP).result, "ok")

    @unittest.skipIf(os.name != "posix", "links need no rights on Linux only")
    def test_puts_start_here_beside_the_backup_when_the_folder_is_given_through_a_link(self):
        m = Machine(self)
        elsewhere = m.root / "elsewhere" / "folder"
        elsewhere.mkdir(parents=True)
        (m.dest / "link").symlink_to(elsewhere)
        usb, m.dest = m.dest, m.dest / "link" / ".."
        made = m.back_up(steps=[])
        self.assertEqual(Path(made.path).parent, usb)
        self.assertTrue((usb / "START HERE.txt").is_file())
        self.assertEqual([p.name for p in elsewhere.parent.iterdir()], ["folder"])

    def test_never_saves_your_data_folder_beside_the_backup(self):
        m = Machine(self)
        m.data = m.tool / "my-exports"
        m.write(m.data / "config.json", json.dumps({"linux": {"devRoot": str(m.dev)}}))
        m.back_up(steps=[])
        self.assertTrue((m.dest / "Hopover" / "Hopover.cmd").is_file())
        self.assertFalse((m.dest / "Hopover" / "my-exports").exists())

    def problems(self, m):
        """The job's messages about what goes beside the Backup, each with the path it names."""
        return [
            (e["code"], e["details"]["path"])
            for e in m.event_list()
            if e["type"] == "message" and "path" in e.get("details", {})
        ]

    def test_saves_a_second_copy_that_starts_a_restore_on_its_own(self):
        m = self.pc()
        made = m.back_up(copy_to=m.copy)
        copy = str(m.copy / "Test PC.hopover.7z")
        for place in (m.dest, m.copy):
            self.assertEqual(
                sorted(p.name for p in place.iterdir()),
                ["Hopover", "START HERE.txt", "Test PC.hopover.7z"],
            )
            self.assertTrue((place / "Hopover" / "Hopover.cmd").is_file())
        self.assertEqual(Path(copy).read_bytes(), Path(made.path).read_bytes())
        events = m.event_list()
        steps = [(e["type"], e.get("ok")) for e in events if e.get("step") == "copy"]
        self.assertEqual(steps, [("step-started", None), ("step-finished", True)])
        self.assertEqual((events[-1]["code"], events[-1]["ok"]), ("backup-made", True))
        self.assertEqual(events[-1]["details"]["copies"], [made.path, copy])

    def test_ended_copy_keeps_the_packed_backup_readable_and_only_removes_its_own_files(self):
        m = Machine(self)
        m.copy.mkdir()
        made = m.back_up(steps=[], copy_to=m.copy)
        jobs.write_job(
            m.jobs,
            {
                "id": jobs.new_job_id(),
                "kind": "backup",
                "destination": str(m.dest),
                "name": "Test PC",
            },
        )
        # Replay through writing the copy, before its test has passed.
        before = []
        for event in m.event_list():
            if event["type"] == "step-finished" and event.get("step") == "copy":
                break
            before.append(json.dumps(event) + "\n")
        # Once the copy has passed its test it stays too.
        m.events.write_text("".join(before) + json.dumps(event) + "\n", encoding="utf-8")
        self.assertTrue(jobs.close_ended_job(m.jobs, "job-interrupted"))
        self.assertTrue((m.copy / "Test PC.hopover.7z").exists())
        self.assertEqual(m.event_list()[-1]["details"], {"path": made.path})

        m.events.write_text("".join(before), encoding="utf-8")
        other = m.copy / "Test PC.hopover.7z.002"
        other.write_text("mine")
        self.assertTrue(jobs.close_ended_job(m.jobs, "job-ended", {"exitCode": 9}))
        self.assertFalse((m.copy / "Test PC.hopover.7z").exists())
        self.assertEqual(other.read_text(), "mine")
        self.assertEqual(
            m.event_list()[-1]["details"],
            {"path": made.path, "copyTo": str(m.copy), "exitCode": 9},
        )
        self.assertEqual(backup.test_backup(made.path, PASSWORD, SEVEN_ZIP).result, "ok")

    def test_neither_place_s_files_go_into_the_other_s_hopover_folder(self):
        # A release copy that is backed up into: its own save folder isn't part of the tool.
        for inside in ("dest", "copy"):
            with self.subTest(inside=inside):
                m = Machine(self)
                setattr(m, inside, m.tool / "Mine")
                m.write(m.tool / "Mine" / "private.txt", "yours")
                m.back_up(steps=[], copy_to=m.copy)
                for place in (m.dest, m.copy):
                    self.assertTrue((place / "Hopover" / "Hopover.cmd").is_file())
                    self.assertFalse((place / "Hopover" / "Mine").exists(), place)

    def test_refuses_one_folder_in_two_cases_on_a_drive_that_ignores_case(self):
        # FAT32 opens "Same" as "same", which nothing shows until one of them is there.
        def same(a, b):
            return Path(a).is_dir() and str(a).casefold() == str(b).casefold()

        m = Machine(self)
        usb, m.dest = m.dest, m.dest / "Same"
        with (
            mock.patch.object(backup, "same_folder", same),
            self.assertRaisesRegex(backup.BackupError, "folder of its own"),
        ):
            m.back_up(steps=[], copy_to=usb / "same")
        self.assertIsNone(m.handed, "nothing was captured")
        self.assertEqual(list(usb.iterdir()), [])

    def test_lists_the_backup_alone_when_no_copy_was_asked_for(self):
        m = Machine(self)
        made = m.back_up(steps=[])
        end = m.event_list()[-1]
        self.assertEqual(end["details"]["copies"], [made.path])
        self.assertEqual([e for e in m.event_list() if e.get("step") == "copy"], [])

    def test_a_copy_that_fails_ends_the_job_failed_with_the_backup_kept(self):
        m = Machine(self)
        test = backup.test_backup

        def cut_short(path, *args):
            # The copy loses its last byte before its test, as a failing drive might do.
            if Path(path).parent == m.copy:
                os.truncate(path, Path(path).stat().st_size - 1)
            return test(path, *args)

        with (
            mock.patch.object(backup, "test_backup", cut_short),
            self.assertRaises(backup_job.CopyFailed),
        ):
            m.back_up(steps=[], copy_to=m.copy)
        made = m.dest / "Test PC.hopover.7z"
        ends = [e for e in m.event_list() if e["type"] == "job-finished"]
        self.assertEqual([(e["code"], e["ok"]) for e in ends], [("copy-failed", False)])
        self.assertEqual(ends[0]["details"]["path"], str(made))
        self.assertEqual(ends[0]["details"]["copy"], str(m.copy / made.name))
        self.assertIn("damaged", ends[0]["details"]["reason"])
        steps = [e.get("ok") for e in m.event_list() if e.get("step") == "copy"]
        self.assertEqual(steps, [None, False])
        self.assertEqual(backup.test_backup(made, PASSWORD, SEVEN_ZIP).result, "ok")
        self.assertTrue((m.dest / "Hopover" / "Hopover.cmd").is_file())
        self.assertFalse(m.copy.exists(), "it made this folder, for the copy alone")

    def test_a_fat32_drive_for_either_place_saves_both_in_pieces(self):
        for main, copy in (("msdos", "ext2/ext3"), ("ext2/ext3", "msdos")):
            with self.subTest(main=main, copy=copy):
                m = Machine(self)
                m.file_system, m.copy_file_system = main, copy
                m.back_up(steps=[], copy_to=m.copy)
                for place in (m.dest, m.copy):
                    self.assertTrue((place / "Test PC.hopover.7z.001").is_file(), place)

    def test_room_counts_the_copys_place_too(self):
        m = Machine(self)
        # The staging copy, the Backup and its copy, all on this one drive.
        needed = 3 * 2**30
        with (
            mock.patch.object(shutil, "disk_usage", return_value=SimpleNamespace(free=needed - 1)),
            self.assertRaises(backup.BackupError),
        ):
            m.back_up(steps=[], copy_to=m.copy)
        end = m.event_list()[-1]
        self.assertEqual(end["code"], "no-room")
        self.assertEqual([d["needed"] for d in end["details"]["drives"]], [needed])
        self.assertFalse(m.copy.exists())

    def test_room_asks_which_places_share_a_drive_not_their_folders_devices(self):
        # Two btrfs subvolumes have devices of their own on one drive, so drive_of is what counts.
        # Here it says the reverse: three drives, for folders that share a device.
        m = Machine(self)
        each = SimpleNamespace(free=2**30)
        with (
            mock.patch.object(backup_job.probe, "drive_of", str),
            mock.patch.object(shutil, "disk_usage", return_value=each),
        ):
            m.back_up(steps=[], copy_to=m.copy)
        self.assertEqual(m.event_list()[-1]["code"], "backup-made")

    def test_makes_a_save_folder_when_the_folder_it_goes_in_is_there(self):
        m = Machine(self)
        usb, m.dest = m.dest, m.dest / "Backups"
        made = m.back_up(steps=[])
        self.assertEqual(Path(made.path), usb / "Backups" / "Test PC.hopover.7z")
        self.assertTrue((usb / "Backups" / "START HERE.txt").is_file())

    def test_refuses_a_place_it_cant_use_before_capturing_anything(self):
        m = Machine(self)
        taken = m.root / "taken"
        m.write(taken / "Test PC.hopover.7z", "another Backup")
        nowhere = m.root / "not" / "there"
        for kw, why in (
            ({"copy_to": f"{m.dest}{os.sep}"}, "folder of its own"),
            ({"copy_to": taken}, "already a Backup"),
            ({"copy_to": nowhere}, "isn't there"),
            ({"dest": nowhere}, "isn't there"),
        ):
            with self.subTest(**kw):
                usb = m.dest
                m.dest = kw.pop("dest", usb)
                with self.assertRaisesRegex(backup.BackupError, why):
                    m.back_up(steps=[], **kw)
                m.dest = usb
                self.assertIsNone(m.handed)
                self.assertEqual(list(m.dest.iterdir()), [])
        self.assertEqual((taken / "Test PC.hopover.7z").read_text("utf-8"), "another Backup")

    def test_captures_only_the_steps_asked_for_and_says_so(self):
        m = self.pc()
        made = m.back_up(steps=["settings"])
        manifest = backup.read_manifest(made.path, PASSWORD, SEVEN_ZIP).manifest
        self.assertEqual((manifest["captured"], manifest["apps"]), (["settings"], []))
        only = [e for e in m.event_list() if e.get("code") == "only-some-steps"]
        self.assertEqual(only[0]["details"]["captured"], ["settings"])

    def test_removes_its_staging_folder_which_only_you_can_read_while_it_lasts(self):
        m = self.pc()
        m.back_up()
        self.assertEqual(list((m.jobs / "staging").glob("*")), [])
        if os.name == "posix":
            self.assertTrue(m.staging_modes)
            self.assertEqual(set(m.staging_modes), {0o700})

    def test_split_backup_case_alias_blocks_capture_but_is_not_a_cleanup_target(self):
        is_file = Path.is_file
        for copy, number in ((False, "001"), (True, "002")):
            with self.subTest(copy=copy):
                m = Machine(self)
                folder = m.copy if copy else m.dest
                old = folder / f"laptop.hopover.7z.{number}"
                m.write(old, "older Backup")

                # FAT32 preserves the spelling in a listing but resolves either spelling.
                def lookup(path, old=old):
                    if path.parent == old.parent and path.name.lower() == old.name:
                        return is_file(old)
                    return is_file(path)

                with mock.patch.object(Path, "is_file", lookup):
                    with self.assertRaisesRegex(
                        backup.BackupError, 'already a Backup called "Laptop"'
                    ):
                        m.back_up("Laptop", copy_to=m.copy, split_mb=1)
                    self.assertEqual([e["type"] for e in m.event_list()], ["job-finished"])
                    with self.assertRaisesRegex(backup.BackupError, "already a Backup"):
                        backup.make_backup(m.data, folder, "Laptop", PASSWORD, seven_zip=SEVEN_ZIP)
                # Outside the stand-in the actual filesystem decides whether the names collide.
                alias = folder / f"Laptop.hopover.7z.{number}"
                self.assertEqual(backup.backup_name_taken(folder, "Laptop"), alias.is_file())
                m.write(folder / "other.hopover.7z.bak", "unrelated")
                self.assertFalse(backup.backup_name_taken(folder, "other"))
                m.write(folder / "whole.hopover.7z", "whole")
                self.assertTrue(backup.backup_name_taken(folder, "whole"))
                # On a case-sensitive drive these can belong to separate Backups.
                partial = folder / "Laptop.hopover.7z.003"
                m.write(partial, "partial")
                stopped = m.root / "stopped"
                jobs.write_job(
                    stopped,
                    {
                        "id": jobs.new_job_id(),
                        "kind": "backup",
                        "destination": str(folder),
                        "name": "Laptop",
                    },
                )
                self.assertTrue(jobs.close_ended_job(stopped, "job-stopped"))
                self.assertFalse(partial.exists())
                self.assertEqual(old.read_text("utf-8"), "older Backup")

    def test_fails_and_says_why_when_a_backup_of_that_name_is_there(self):
        m = self.pc()
        (m.dest / "Test PC.hopover.7z").write_text("another Backup", encoding="utf-8")
        with self.assertRaises(backup.BackupError):
            m.back_up()
        events = m.event_list()
        self.assertEqual([e for e in events if e["type"] == "step-started"], [], "nothing captured")
        end = events[-1]
        self.assertEqual(
            (end["type"], end["ok"], end["code"]), ("job-finished", False, "backup-failed")
        )
        self.assertIn("already a Backup", end["details"]["reason"])
        self.assertEqual((m.dest / "Test PC.hopover.7z").read_text("utf-8"), "another Backup")
        self.assertEqual(list((m.jobs / "staging").glob("*")), [])


class ClearsWhatABackUpLeft(unittest.TestCase):
    """jobs.close_ended_job, for a Back up that ended without saying so, as Close-EndedJob in
    lib/Jobs.ps1 does: a Backup it never finished packing is removed; a packed one is kept."""

    def ended(self, *events):
        root = Path(tempfile.mkdtemp(prefix="hopover-close-"))
        self.addCleanup(shutil.rmtree, root, True)
        folder, dest = root / "job", root / "usb"
        dest.mkdir()
        jobs.write_job(
            folder,
            {"id": jobs.new_job_id(), "kind": "backup", "name": "PC", "destination": str(dest)},
        )
        for kind, step, ok in events:
            jobs.add_job_event(jobs.events_path(folder), kind, step=step, ok=ok)
        (dest / "PC.hopover.7z").write_text("a Backup", encoding="utf-8")
        self.assertTrue(jobs.close_ended_job(folder, "job-interrupted"))
        return (dest / "PC.hopover.7z").exists()

    def test_removes_a_backup_it_was_still_writing(self):
        self.assertFalse(self.ended(("step-started", "pack", None)))

    def test_removes_a_backup_whose_packing_failed(self):
        self.assertFalse(self.ended(("step-finished", "pack", False)))

    def test_keeps_a_backup_it_had_packed(self):
        self.assertTrue(self.ended(("step-finished", "pack", True)))


if __name__ == "__main__":
    unittest.main()
