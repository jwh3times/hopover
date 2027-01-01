"""Tests for linux/scan.py, the look through this Linux PC before a Back up (#33), as
Measure-Backup.ps1 is on Windows: the apps, the settings export and the extras listed with their
sizes, into a scan folder plan.scan_catalog reads, archiving nothing. Each test scans a scratch home
with a stand-in for the system's tools. They run on any OS.

    python3 -m unittest discover -s linux/tests -p test_scan.py
"""

import json
import os
import shutil
import sys
import tempfile
import unittest
from pathlib import Path
from types import SimpleNamespace
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

import browsers  # noqa: E402
import export_settings  # noqa: E402
import jobs  # noqa: E402
import plan  # noqa: E402
import scan  # noqa: E402

GH_TOKEN = "ghp_" + "Z9y8X7w6V5u4T3s2R1q0P9o8N7m6L5k4J3i2"
UBUNTU = SimpleNamespace(id="ubuntu", base="ubuntu", family="apt")
FLATPAK_USER = ".local/share/flatpak/exports/share/applications"


class Machine:
    """A scratch Linux PC: a filesystem root with a home in it, a dev root, and a data folder
    whose config.json names that dev root."""

    def __init__(self, test):
        self.root = Path(tempfile.mkdtemp(prefix="hopover-scan-"))
        test.addCleanup(shutil.rmtree, self.root, True)
        self.home = self.root / "home" / "me"
        self.dev = self.home / "dev"
        self.data = self.root / "data"
        self.out = self.root / "job" / "scan"
        for p in (self.dev, self.data, self.out.parent):
            p.mkdir(parents=True)
        self.write(self.data / "config.json", json.dumps({"linux": {"devRoot": str(self.dev)}}))
        self.events = self.root / "job" / "events.jsonl"
        env = mock.patch.dict(os.environ, {"HOPOVER_OPTIONS": str(self.root / "no-options.json")})
        env.start()
        test.addCleanup(env.stop)
        self.file(".bashrc", f"export GITHUB_TOKEN={GH_TOKEN}\n")
        self.file(".ssh/id_ed25519", "a private key\n")
        self.file(
            f"{FLATPAK_USER}/org.mozilla.firefox.desktop",
            "[Desktop Entry]\nType=Application\nName=Firefox\nExec=firefox\nX-Flatpak=org.mozilla.firefox\n",
        )
        self.write(self.dev / "notes" / "plan.txt", "a plan\n")

    def write(self, path, text):
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text, encoding="utf-8", newline="\n")

    def file(self, rel, text):
        self.write(self.home / rel, text)

    def run(self, args):
        return 127, ""

    def scan(self, **kw):
        return scan.make_scan(
            self.out,
            data=self.data,
            home=self.home,
            root=self.root,
            system=UBUNTU,
            run=self.run,
            event_log=self.events,
            **kw,
        )

    def events_list(self):
        _, events, _ = jobs.read_job_events(self.events)
        return events


class Scans(unittest.TestCase):
    def test_firefox_uses_the_configuration_directory_of_the_scanned_home(self):
        m = Machine(self)
        custom = m.root / "custom"
        for base in (m.home / ".config", custom):
            root = base / "mozilla/firefox"
            m.write(root / "profiles.ini", "[Profile0]\nName=Work\nIsRelative=1\nPath=work\n")
            (root / "work").mkdir()

        def check(expected):
            errors = []
            found = list(browsers.profiles(m.home, errors))
            self.assertEqual(
                found,
                [browsers.Profile("firefox", "Work", expected / "mozilla/firefox/work", "Native")],
            )
            self.assertEqual(errors, [])

        with mock.patch.dict(os.environ, XDG_CONFIG_HOME=str(custom)):
            check(m.home / ".config")  # A supplied home ignores the caller's configuration.
            with mock.patch.object(Path, "home", return_value=m.home):
                check(custom)
                for value in ("relative", "", None):
                    if value is None:
                        del os.environ["XDG_CONFIG_HOME"]
                    else:
                        os.environ["XDG_CONFIG_HOME"] = value
                    check(m.home / ".config")

    def test_firefox_scan_counts_directories_once_and_keeps_distinct_namesakes(self):
        m = Machine(self)
        legacy = m.home / ".mozilla/firefox"
        current = m.home / ".config/mozilla/firefox"
        entry = "[Profile0]\nName=Work\nIsRelative=1\nPath=work\n"
        m.write(legacy / "profiles.ini", entry)
        m.write(
            current / "profiles.ini",
            entry + f"[Profile1]\nName=Alias\nIsRelative=0\nPath={legacy / 'work/../work'}\n",
        )
        for root in (legacy, current):
            m.write(
                root / "work/extensions.json",
                '{"addons":[{"id":"reader","location":"app-profile","type":"extension"}]}',
            )
        m.scan()
        catalog = plan.scan_catalog(m.out, m.data / "restore-plan.json")
        step = next(s for s in catalog["steps"] if s["name"] == "browsers")
        self.assertCountEqual(
            [item["key"] for item in step["groups"][0]["items"]],
            ["firefox/Work", "firefox/Work (2)"],
        )

    def test_printers_are_choices_without_device_credentials(self):
        m = Machine(self)
        m.run = lambda args: (
            (0, "device for Office: ipp://user:PRIVATE@print.invalid/path?token=PRIVATE\n")
            if args == ["lpstat", "-v"]
            else (127, "")
        )
        m.scan()
        catalog = plan.scan_catalog(m.out, m.data / "restore-plan.json")
        step = next(s for s in catalog["steps"] if s["name"] == "printers")
        self.assertEqual([i["key"] for i in step["groups"][0]["items"]], ["Office"])
        text = (m.out / "data/settings/windows/printers.json").read_text("utf-8")
        self.assertNotIn("PRIVATE", text)
        self.assertNotIn("user:", text)

    def test_browser_choices_are_per_profile_without_saving_bookmarks(self):
        m = Machine(self)
        book = {"type": "url", "name": "Private bookmark", "url": "https://example.invalid/"}
        bookmarks = json.dumps({"roots": {"bookmark_bar": {"children": [book]}}})
        m.file(".config/google-chrome/Default/Bookmarks", bookmarks)
        m.file(".config/microsoft-edge/Profile 2/AccountBookmarks", bookmarks)
        m.write(m.data / "restore-plan.json", '{"Skip":{"browsers":["chrome/Default"]}}')
        m.scan()
        catalog = plan.scan_catalog(m.out, m.data / "restore-plan.json")
        step = next(s for s in catalog["steps"] if s["name"] == "browsers")
        keys = {item["key"] for item in step["groups"][0]["items"]}
        self.assertEqual(keys, {"chrome/Default", "edge/Profile 2"})
        self.assertFalse((m.out / "extras/browsers.zip").exists())
        self.assertNotIn("Private bookmark", (m.out / "extras/manifest.json").read_text("utf-8"))

    def test_wifi_choices_need_no_keys_or_profile_archives(self):
        m = Machine(self)
        calls = []

        def run(args):
            if args[0] != "nmcli":
                return 127, ""
            calls.append(args)
            return 0, "a:wifi:Café\\: guest\nb:ethernet:Cable\nc:802-11-wireless:Home\n"

        m.run = run
        m.scan()
        catalog = plan.scan_catalog(m.out, m.data / "restore-plan.json")
        wifi = next(s for s in catalog["steps"] if s["name"] == "wifi")
        choices = wifi["groups"][0]["items"]
        self.assertEqual({c["key"] for c in choices}, {"Café: guest", "Home"})
        self.assertEqual(calls, [["nmcli", "-t", "-f", "UUID,TYPE,NAME", "connection", "show"]])
        self.assertFalse((m.out / "extras/wifi.zip").exists())

    @unittest.skipUnless(os.name == "posix", "case-sensitive directories")
    def test_shared_xdg_location_and_case_variants_have_one_choice_each(self):
        m = Machine(self)
        m.file(".config/user-dirs.dirs", 'XDG_PICTURES_DIR="$HOME/Documents"\n')
        m.file("Documents/Art/first", "123")
        m.file("Documents/art/second", "45")
        m.scan()
        catalog = plan.scan_catalog(m.out, m.data / "restore-plan.json")
        step = next(s for s in catalog["steps"] if s["name"] == "your-files")
        folders, inside = step["groups"]
        self.assertEqual([i["key"] for i in folders["items"]], ["files-documents"])
        self.assertEqual(len(inside["items"]), 1)
        choice = inside["items"][0]
        self.assertEqual(choice["size"], 5)
        self.assertIn("Documents/Art", choice["label"])
        self.assertIn("Documents/art", choice["label"])

    def test_disabled_xdg_folder_and_home_ancestor_are_never_scanned(self):
        m = Machine(self)
        m.file(".config/user-dirs.dirs", 'XDG_DOCUMENTS_DIR="$HOME/"\nXDG_MUSIC_DIR="$HOME/.."\n')
        m.file("Documents/old", "disabled")
        m.file("Downloads/keep", "123")
        m.scan()
        catalog = plan.scan_catalog(m.out, m.data / "restore-plan.json")
        step = next(s for s in catalog["steps"] if s["name"] == "your-files")
        self.assertEqual(
            [i["key"] for g in step["groups"] for i in g["items"]], ["files-downloads"]
        )

    def test_scan_lists_xdg_folders_and_immediate_children_even_when_unticked(self):
        m = Machine(self)
        m.file(".config/user-dirs.dirs", 'XDG_DOCUMENTS_DIR="$HOME/My papers"\n')
        m.file("My papers/note", "abc")
        m.file("My papers/Taxes/old/bill", "12345")
        m.write(
            m.data / "restore-plan.json", json.dumps({"Skip": {"your-files": ["Documents/Taxes"]}})
        )
        m.scan()
        catalog = plan.scan_catalog(m.out, m.data / "restore-plan.json")
        step = next(s for s in catalog["steps"] if s["name"] == "your-files")
        self.assertEqual(
            [(g["id"], i["key"], i["size"]) for g in step["groups"] for i in g["items"]],
            [("extras", "files-documents", 8), ("your-files", "Documents/Taxes", 5)],
        )
        self.assertFalse(list((m.out / "extras").glob("*.zip")))

    def test_writes_what_a_back_up_would_hold_and_archives_nothing(self):
        m = Machine(self)
        m.scan()
        apps = json.loads((m.out / "data" / "apps.json").read_text("utf-8"))
        self.assertEqual(
            apps["apps"], [{"catalogKey": "Mozilla.Firefox", "flatpak": "org.mozilla.firefox"}]
        )
        self.assertTrue((m.out / "data" / "settings" / "windows" / "env-user.json").is_file())
        items = {
            i["Name"]: i
            for i in json.loads((m.out / "extras" / "manifest.json").read_text("utf-8"))["Items"]
        }
        self.assertEqual(items["dev-folder-notes"]["Status"], "listed")
        self.assertEqual(items["dev-folder-notes"]["Bytes"], len("a plan\n"))
        # A Back up from the page includes passwords and keys unless unticked, so they are listed.
        self.assertEqual(items["app-ssh"]["Status"], "listed")
        self.assertEqual([p.name for p in (m.out / "extras").glob("*.zip")], [])

    def test_keeps_no_secret_value_and_no_secrets_part(self):
        m = Machine(self)
        m.scan()
        self.assertFalse((m.out / "secrets").exists())
        for f in m.out.rglob("*"):
            if f.is_file():
                self.assertNotIn(GH_TOKEN.encode(), f.read_bytes(), f)

    def test_its_catalog_finds_the_groups_customize_shows(self):
        m = Machine(self)
        m.scan()
        catalog = plan.scan_catalog(m.out, m.data / "restore-plan.json")
        groups = {g["id"]: g for g in catalog["groups"]}
        self.assertTrue(groups["apps"]["found"])
        self.assertTrue(groups["settings"]["found"])
        self.assertTrue(groups["developer-tools"]["found"])

    def test_lists_what_the_plan_turns_off_too(self):
        m = Machine(self)
        m.write(
            m.data / "restore-plan.json", json.dumps({"Skip": {"extras": ["dev-folder-notes"]}})
        )
        m.scan()
        items = {
            i["Name"]: i
            for i in json.loads((m.out / "extras" / "manifest.json").read_text("utf-8"))["Items"]
        }
        self.assertEqual(items["dev-folder-notes"]["Status"], "listed")

    def test_scan_names_docker_and_why_the_volumes_were_left_out(self):
        for info, reason in (
            (1, "stopped"),
            (export_settings.NO_ANSWER, "no-answer"),
            (0, "no-list"),
        ):
            with self.subTest(info=info):
                m = Machine(self)
                m.run = lambda args, code=info: (
                    (code, "29") if args[:2] == ["docker", "info"] else (127, "")
                )
                m.scan(steps=["extras"])
                notes = [e for e in m.events_list() if e["type"] == "message"]
                self.assertEqual([e["code"] for e in notes], ["docker-volumes-left-out"])
                self.assertEqual(notes[0]["details"], {"reason": reason})

    def test_says_how_it_goes_in_the_jobs_events(self):
        m = Machine(self)
        m.scan()
        events = [(e["type"], e.get("step"), e.get("code")) for e in m.events_list()]
        for s in ("catalog", "settings", "extras"):
            self.assertIn(("step-started", s, None), events)
            self.assertIn(("step-finished", s, None), events)
        self.assertEqual(events[-1], ("job-finished", None, "scan-made"))
        self.assertEqual(m.events_list()[-1]["details"], {"path": str(m.out)})
        self.assertIn(100, [e.get("percent") for e in m.events_list() if e["type"] == "percent"])

    def test_looks_only_at_the_steps_asked_for(self):
        m = Machine(self)
        m.scan(steps=["catalog"])
        self.assertTrue((m.out / "data" / "apps.json").is_file())
        self.assertFalse((m.out / "extras").exists())
        with self.assertRaises(ValueError):
            m.scan(steps=["drivers"])

    def test_a_failure_ends_the_job_and_says_why(self):
        m = Machine(self)
        failing = mock.patch.object(scan.apps, "find_apps", side_effect=OSError("no launchers"))
        with failing, self.assertRaises(OSError):
            m.scan()
        last = m.events_list()[-1]
        self.assertEqual(
            (last["type"], last["code"], last["ok"]), ("job-finished", "scan-failed", False)
        )
        self.assertIn("no launchers", last["details"]["reason"])


if __name__ == "__main__":
    unittest.main()
