"""Tests for linux/ready.py, the Ready check on Linux (#176), as tests/Ready.Tests.ps1 tests
lib/Ready.ps1. The rules get a made-up system probe (the shape linux/probe.py documents) and what
testing each copy gave, so they need no 7-Zip and run on any OS. ChecksABackup runs the command on
real Backups, with the 7-Zip test_backup.py finds, and skips without one.

    python3 -m unittest discover -s linux/tests
"""

import contextlib
import io
import json
import os
import re
import sys
import unittest
from datetime import datetime, timedelta, timezone
from pathlib import Path
from types import SimpleNamespace
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
sys.path.insert(0, str(Path(__file__).resolve().parent))

import backup  # noqa: E402
import ready  # noqa: E402
import test_backup  # noqa: E402

ROOT = Path(__file__).resolve().parents[2]
CASES = json.loads((ROOT / "tests" / "ready-cases.json").read_text(encoding="utf-8"))["cases"]
NOW = datetime(2026, 12, 24, 12, 0, tzinfo=timezone.utc)

# A made-up PC: sda holds the system, sdb is marked in the Options, sdc is kept, sdd is a USB drive.
DRIVES = (
    {"device": "sda", "id": "id-system", "name": "Fast One, 500 GB", "system": True},
    {"device": "sdb", "id": "id-marked", "name": "Old One, 1.0 TB"},
    {"device": "sdc", "id": "id-kept", "name": "Big One, 2.0 TB"},
    {"device": "sdd", "id": "id-usb", "name": "Stick One, 32 GB", "removable": True},
)


def drive(**values):
    return {"system": False, "removable": False, "volumes": [], **values}


def place(path, kind="disk", disks=(), **values):
    """Where a copy is, as the probe says it."""
    return {
        "path": path,
        "kind": kind,
        "disks": list(disks),
        "fileSystem": "ext4",
        "encrypted": False,
        "synced": None,
        **values,
    }


def tested(path, result="ok", message="", hours_old=2.0, groups=("your-files",), backup="one"):
    """What testing a copy gave: only one that opened has its hopover.json read."""
    ok = result == "ok"
    made = NOW - timedelta(hours=hours_old)
    return {
        "path": path,
        "result": result,
        "message": message,
        "created": made.isoformat() if ok else None,
        "groups": list(groups) if ok else [],
        "identity": backup if ok else None,
    }


def pc(copies, **values):
    """A probe of the made-up PC, with the copies at these places."""
    return {
        "drives": [drive(**d) for d in DRIVES],
        "systemKnown": True,
        "installerMedia": [],
        "syncedFolders": [],
        "cloudBackup": None,
        "repos": [],
        "copies": list(copies),
        **values,
    }


OPTIONS = {"linux": {"wipedDrives": ["id-marked"]}}


def check(places, options=OPTIONS, records=None, **values):
    """The check on copies at these places, each of which opened unless `records` says otherwise."""
    records = records or [tested(p["path"]) for p in places]
    return ready.judge([p["path"] for p in places], options, pc(places, **values), records, NOW)


def codes(results, *rules):
    return [r["code"] for r in results if not rules or r["rule"] in rules]


# The codes only Linux's check gives: why a copy doesn't count, and a mark on no drive.
LINUX_ONLY = (
    "copy-on-wiped-drive",
    "copy-in-memory",
    "copy-on-zfs",
    "copy-place-unknown",
    "copy-drive-no-id",
    "system-drive-unknown",
    "marked-drive-not-found",
    "installer-found",
    "no-installer",
    "dropbox-stopped",
    "windows-on-wiped-drive",
    "windows-cant-read",
    "confirm-bitlocker-key",
    "confirm-microsoft-account",
)


class SharedCases(unittest.TestCase):
    """The rules both systems have, each case of tests/ready-cases.json (its $comment has the
    format) on this one's. tests/Ready.Tests.ps1 runs the same cases on lib/Ready.ps1."""

    PLACES = {
        "system": ("/home/me", {"disks": ["sda"]}),
        "marked": ("/mnt/old", {"disks": ["sdb"]}),
        "kept": ("/mnt/big", {"disks": ["sdc"]}),
        "network": ("/mnt/nas", {"kind": "network", "fileSystem": "nfs4"}),
        "synced": ("/home/me/Dropbox", {"disks": ["sda"], "synced": "dropbox"}),
    }

    def run_case(self, case):
        places, records = [], []
        for i, c in enumerate(case["copies"]):
            folder, where = self.PLACES[c["on"]]
            places.append(place(f"{folder}/Laptop {i}.hopover.7z", **where))
            records.append(
                tested(
                    places[-1]["path"],
                    c.get("result", "ok"),
                    c.get("message", ""),
                    c.get("hoursOld", 2),
                    c.get("groups", ["your-files"]),
                    c.get("backup", "one"),
                )
            )
            if "created" in c:
                records[-1]["created"] = c["created"]
        paths = [p["path"] for p in places]
        probe = pc(
            places,
            cloudBackup=case.get("cloudBackup"),
            repos=[{"path": f"/home/me/dev/{r['name']}", **r} for r in case.get("repos", [])],
        )
        options = {**OPTIONS, **case.get("options", {})}
        found = ready.judge(paths, options, probe, records, NOW, case.get("maxAgeHours", 24))

        def fill(value):
            if isinstance(value, list):
                return [fill(v) for v in value]
            if isinstance(value, str):
                return re.sub(r"\{(\d)\}", lambda m: paths[int(m.group(1))], value)
            return value

        def said(expected, actual):
            """The expected result, and as much of the actual one as it names."""
            want = {**expected, "details": {k: fill(v) for k, v in _details(expected).items()}}
            has = {k: actual[k] for k in expected}
            has["details"] = {k: actual["details"].get(k) for k in want["details"]}
            return want, has

        shared = [r for r in found["results"] if r["code"] not in LINUX_ONLY]
        expected = case["expect"]
        self.assertEqual(codes(shared), codes(expected["results"]))
        for want, has in map(said, expected["results"], shared):
            self.assertEqual(want, has)
        self.assertIs(found["ready"], expected["ready"])
        items = iter(found["confirm"])
        for want in expected.get("confirm", []):
            self.assertTrue(
                any(a == b for a, b in (said(want, item) for item in items)),
                f"the check asks the user to confirm {want}",
            )


def _details(result):
    return result.get("details", {})


def _shared_case(case):
    return lambda self: self.run_case(case)


for _case in CASES:
    _name = "test_" + re.sub(r"[^a-z0-9]+", "_", _case["name"].lower()).strip("_")
    assert not hasattr(SharedCases, _name), f"two cases are called {_case['name']}"
    setattr(SharedCases, _name, _shared_case(_case))


class WholeDiskRules(unittest.TestCase):
    """Linux's own rules (ADR 0005): a copy survives only where Hopover can tell it does."""

    def assert_no(self, found, code, **details):
        """No copy survives, and the check says why."""
        self.assertFalse(found["ready"])
        self.assertIn("all-copies-wiped", codes(found["results"]))
        [why] = [r for r in found["results"] if r["code"] == code]
        self.assertEqual((why["status"], why["rule"]), ("info", "survives-wipe"))
        self.assertEqual(why["details"], details)

    def assert_go(self, found):
        self.assertTrue(found["ready"], codes(found["results"]))

    def test_says_which_wiped_drive_a_copy_is_on(self):
        found = check([place("/home/me/x", disks=["sda"])])
        self.assert_no(found, "copy-on-wiped-drive", path="/home/me/x", drives=["Fast One, 500 GB"])

    def test_a_volume_over_several_disks_is_wiped_when_any_of_them_is(self):
        self.assert_go(check([place("/mnt/raid/x", disks=["sdc", "sdd"])]))
        for disks in (["sdc", "sda"], ["sdb", "sdc"]):
            with self.subTest(disks=disks):
                self.assertFalse(check([place("/mnt/raid/x", disks=disks)])["ready"])

    def test_a_copy_that_isnt_on_a_drive_it_knows_doesnt_survive(self):
        for kind, fs, code in (
            ("memory", "tmpfs", "copy-in-memory"),
            ("zfs", "zfs", "copy-on-zfs"),
            ("unidentified", "fuse.mergerfs", "copy-place-unknown"),
        ):
            with self.subTest(kind=kind):
                found = check([place("/x/y", kind, fileSystem=fs)])
                self.assert_no(found, code, path="/x/y", fileSystem=fs)

    def test_a_place_said_to_be_on_no_disk_doesnt_survive(self):
        self.assertFalse(check([place("/x/y", disks=[])])["ready"])

    def test_a_copy_on_a_drive_with_no_id_doesnt_survive(self):
        bare = [drive(device="sde", id=None, name="Odd One, 8 GB", removable=True)]
        found = check([place("/mnt/odd/x", disks=["sde"])], drives=[drive(**DRIVES[0]), *bare])
        self.assert_no(found, "copy-drive-no-id", path="/mnt/odd/x", drives=["Odd One, 8 GB"])

    def test_a_copy_partly_on_a_drive_with_no_id_doesnt_survive(self):
        drives = [*(drive(**d) for d in DRIVES), drive(device="sde", id=None, name="Odd One, 8 GB")]
        found = check([place("/mnt/raid/x", disks=["sdc", "sde"])], drives=drives)
        self.assert_no(found, "copy-drive-no-id", path="/mnt/raid/x", drives=["Odd One, 8 GB"])

    def test_a_copy_partly_on_a_drive_it_doesnt_list_doesnt_survive(self):
        found = check([place("/mnt/raid/x", disks=["sdc", "sdz"])])
        self.assert_no(found, "copy-drive-no-id", path="/mnt/raid/x", drives=[])

    def test_no_internal_drive_is_safe_when_the_systems_isnt_known(self):
        drives = [drive(**{**d, "system": False}) for d in DRIVES]
        inside = place("/mnt/big/x", disks=["sdc"])
        found = check([inside], drives=drives, systemKnown=False)
        self.assert_no(found, "system-drive-unknown", path="/mnt/big/x")
        both = place("/mnt/raid/x", disks=["sdc", "sdd"])
        self.assertFalse(check([both], drives=drives, systemKnown=False)["ready"])
        for safe in (place("/media/me/S/x", disks=["sdd"]), place("/mnt/nas/x", "network")):
            with self.subTest(safe=safe):
                self.assert_go(check([safe], drives=drives, systemKnown=False))

    def test_one_that_survives_still_says_why_another_doesnt(self):
        found = check([place("/tmp/x", "memory"), place("/mnt/big/x", disks=["sdc"])])
        self.assert_go(found)
        self.assertEqual(
            codes(found["results"], "survives-wipe"), ["backup-survives", "copy-in-memory"]
        )

    def test_a_synced_folder_survives_wherever_it_is(self):
        self.assert_go(check([place("/x/y", "unidentified", synced="dropbox")]))


class UseOnlyRepos(unittest.TestCase):
    def test_reads_a_use_only_repo_as_windows_writes_it(self):
        # The Options can come from a Windows PC's config.json.
        repo = {"path": "/home/me/dev/work/b", "name": "work/b", "readable": True}
        repo.update(remotes=1, uncommitted=3, unpushed=0, stashes=0)
        kept = [place("/mnt/big/x", disks=["sdc"])]
        self.assertFalse(check(kept, {}, repos=[repo])["ready"])
        self.assertTrue(check(kept, {"useOnlyRepos": ["work\\b"]}, repos=[repo])["ready"])


class MarkedDrives(unittest.TestCase):
    """The linux.wipedDrives Option names disks by ID."""

    def is_go(self, options, drives=DRIVES, disk="sdc"):
        found = check([place("/mnt/x", disks=[disk])], options, drives=[drive(**d) for d in drives])
        return found["ready"]

    def test_a_mark_is_a_drives_id_whatever_its_case(self):
        self.assertTrue(self.is_go({}))
        self.assertFalse(self.is_go({"linux": {"wipedDrives": ["ID-Kept"]}}))
        # A FAT file system's ID, for a stick with no partition table, is in capitals.
        fat = [{**DRIVES[0]}, {**DRIVES[2], "id": "9BFF-8E9B"}]
        self.assertFalse(self.is_go({"linux": {"wipedDrives": ["9bff-8e9b"]}}, fat))
        # A hand-edited file may name one with no list, or with a space around it.
        self.assertFalse(self.is_go({"linux": {"wipedDrives": "id-kept"}}))
        self.assertFalse(self.is_go({"linux": {"wipedDrives": [" id-kept "]}}))

    def test_a_mark_stays_with_its_drive_when_the_device_names_swap(self):
        options = {"linux": {"wipedDrives": ["id-kept"]}}
        swapped = [
            {**DRIVES[0]},
            {**DRIVES[1], "device": "sdc"},
            {**DRIVES[2], "device": "sdb"},
        ]
        self.assertTrue(self.is_go(options, swapped, "sdc"))
        self.assertFalse(self.is_go(options, swapped, "sdb"))

    def test_marking_one_of_two_cloned_drives_marks_both(self):
        clones = [DRIVES[0], DRIVES[2], {**DRIVES[2], "device": "sde"}]
        for disk in ("sdc", "sde"):
            self.assertFalse(self.is_go({"linux": {"wipedDrives": ["id-kept"]}}, clones, disk))

    def test_a_usb_drive_can_be_marked_too(self):
        self.assertFalse(self.is_go({"linux": {"wipedDrives": ["id-usb"]}}, disk="sdd"))

    def test_ignores_windows_wiped_drives(self):
        for letters in (["id-kept"], ["sdc"], ["C", "D"]):
            self.assertTrue(self.is_go({"wipedDrives": letters}))

    def test_warns_of_a_mark_that_is_on_no_drive_here(self):
        # A device name, or a mistyped ID, would otherwise leave its drive looking safe.
        found = check(
            [place("/mnt/x", disks=["sdc"])], {"linux": {"wipedDrives": ["id-marked", "/dev/sdc"]}}
        )
        [warned] = [r for r in found["results"] if r["code"] == "marked-drive-not-found"]
        self.assertEqual(warned["status"], "warn")
        self.assertEqual(warned["details"], {"id": "/dev/sdc"})
        self.assertTrue(found["ready"])


class BeforeTheInstaller(unittest.TestCase):
    """What to do about a drive that holds a copy which survives."""

    def test_missing_installer_gives_linux_advice_without_failing(self):
        copies = [place("/mnt/big/x", disks=["sdc"])]
        found = check(copies)
        self.assertTrue(found["ready"])
        [warning] = [r for r in found["results"] if r["rule"] == "installer-media"]
        self.assertEqual((warning["status"], warning["code"]), ("warn", "no-installer"))
        self.assertIn("USB writer", ready.words(warning))
        self.assertNotIn("Media Creation Tool", ready.words(warning))
        found = check(copies, installerMedia=["Stick One, 32 GB"])
        [passed] = [r for r in found["results"] if r["rule"] == "installer-media"]
        self.assertEqual((passed["status"], passed["code"]), ("pass", "installer-found"))
        self.assertIn("Stick One, 32 GB", ready.words(passed))

    def test_warns_only_for_a_copy_in_a_stopped_dropbox(self):
        box = {"service": "dropbox", "path": "/home/me/Dropbox", "running": False}
        local = place("/mnt/big/x", disks=["sdc"])
        copy = place("/home/me/Dropbox/x", disks=["sda"], synced="dropbox")
        found = check([copy], syncedFolders=[box])
        self.assertTrue(found["ready"])
        self.assertIn("confirm-upload", codes(found["confirm"]))
        [warning] = [r for r in found["results"] if r["code"] == "dropbox-stopped"]
        self.assertEqual(warning["status"], "warn")
        self.assertIn("Dropbox", ready.words(warning))
        for here, running in ((local, False), (copy, True)):
            found = check([here], syncedFolders=[{**box, "running": running}])
            self.assertNotIn("dropbox-stopped", codes(found["results"]))

    def test_only_the_surviving_copies_count_for_reading_on_windows(self):
        gone = place("/x", disks=["sda"], fileSystem="ntfs")
        linux = place("/mnt/data/x", disks=["sdc"])
        locked = place("/media/usb/x", disks=["sdd"], fileSystem="exfat", encrypted=True)
        found = check([gone, linux, locked])
        self.assertTrue(found["ready"])
        [note] = [r for r in found["results"] if r["code"] == "windows-cant-read"]
        self.assertEqual(note["status"], "info")
        self.assertIn("exFAT", ready.words(note))
        for other in [
            place("/mnt/nas/x", "network"),
            place("/home/me/Dropbox/x", disks=["sda"], synced="dropbox"),
            *(
                place("/mnt/share/x", disks=["sdc"], fileSystem=fs)
                for fs in ("ntfs", "ntfs3", "fuseblk", "exfat", "vfat")
            ),
        ]:
            self.assertNotIn("windows-cant-read", codes(check([linux, other])["results"]))
        self.assertNotIn("windows-cant-read", codes(check([gone])["results"]))

    def test_windows_adds_account_items_and_a_note_only_on_an_always_wiped_disk(self):
        copies = [place("/mnt/big/x", disks=["sdc"])]
        for disk in ("sda", "sdb", "sdc", None):
            drives = [drive(**d, volumes=[{"windows": d["device"] == disk}]) for d in DRIVES]
            found = check(copies, drives=drives)
            self.assertTrue(found["ready"])
            for code in ("confirm-bitlocker-key", "confirm-microsoft-account"):
                self.assertEqual(code in codes(found["confirm"]), disk is not None)
            notes = [r for r in found["results"] if r["code"] == "windows-on-wiped-drive"]
            self.assertEqual(len(notes), int(disk == "sda"))
            if notes:
                self.assertEqual(notes[0]["status"], "info")
                self.assertIn("Fast One, 500 GB", ready.words(notes[0]))
                self.assertIn("Windows", ready.words(notes[0]))

    def test_says_to_unplug_a_usb_drive_that_holds_a_copy(self):
        drives = [
            drive(**d, volumes=[{"label": "STICK", "folder": "/media/me/STICK"}]) for d in DRIVES
        ]
        stick = place("/media/me/STICK/x", disks=["sdd"])
        found = check([stick, place("/mnt/big/x", disks=["sdc"])], drives=drives)
        notes = [r for r in found["results"] if r["code"] == "unplug-drive"]
        self.assertEqual([n["status"] for n in notes], ["info"])
        self.assertEqual(notes[0]["details"], {"drive": "Stick One, 32 GB", "label": "STICK"})

    def test_doesnt_when_its_copy_is_wiped(self):
        options = {"linux": {"wipedDrives": ["id-usb"]}}
        found = check([place("/media/me/STICK/x", disks=["sdd"])], options)
        self.assertNotIn("unplug-drive", codes(found["results"]))

    def passphrase_items(self, *places):
        items = [c for c in check(places)["confirm"] if c["code"] == "confirm-passphrase"]
        return [i["details"] for i in items]

    def test_asks_about_the_passphrase_of_an_encrypted_drive_a_copy_survives_on(self):
        self.assertEqual(
            self.passphrase_items(
                place("/mnt/safe/x", disks=["sdc"], encrypted=True),
                place("/media/me/S/x", disks=["sdd"]),
            ),
            [{"path": "/mnt/safe/x"}],
        )

    def test_doesnt_when_that_copy_goes_with_the_wipe_or_is_kept_online(self):
        self.assertEqual(
            self.passphrase_items(
                place("/home/me/x", disks=["sda"], encrypted=True),
                place("/home/me/Dropbox/x", disks=["sda"], encrypted=True, synced="dropbox"),
                place("/mnt/big/x", disks=["sdc"]),
            ),
            [],
        )

    def test_lists_nothing_about_windows_accounts(self):
        items = codes(check([place("/mnt/big/x", disks=["sdc"])])["confirm"])
        self.assertEqual(
            items,
            [
                "confirm-password-manager",
                "confirm-recovery-codes",
                "confirm-sync-clients",
                "confirm-licences",
            ],
        )


class WordsTests(unittest.TestCase):
    """What the command says for each result: no code is left unworded."""

    def test_words_every_result_the_check_can_give(self):
        shared = [r for c in CASES for r in c["expect"]["results"]]
        shared += [r for c in CASES for r in c["expect"].get("confirm", [])]
        given = {*codes(shared), *LINUX_ONLY, "copy-newer", "unplug-drive", "confirm-passphrase"}
        self.assertGreater(len(given), 30)
        details = {
            "path": "/mnt/x",
            "copies": ["/mnt/x"],
            "drives": ["Big One, 2.0 TB"],
            "wiped": ["Fast One, 500 GB"],
            "fileSystem": "ext4",
            "message": "Data Error",
            "service": "dropbox",
            "hours": 30,
            "limit": 24,
            "count": 2,
            "name": "app",
            "uncommitted": 1,
            "unpushed": 0,
            "stashes": 0,
            "remotes": 1,
            "id": "1234",
            "drive": "Stick One, 32 GB",
            "label": "STICK",
            "text": "Keys posted",
        }
        for code in sorted(given):
            with self.subTest(code=code):
                said = ready.words({"code": code, "details": details})
                self.assertNotIn(code, said)
                self.assertGreater(len(said), 5)


class Command(test_backup.TempDir):
    """python3 linux/ready.py, on a made-up PC (--probe-file)."""

    def setUp(self):
        super().setUp()
        self.options = self.tmp / "options.json"
        self.options.write_text("{}", encoding="utf-8")

    def run_command(self, *copies, typed="", where=None, probe=None, args=(), env=None):
        """The command's exit code and what it printed, given the password on standard input. With
        `probe` "this PC", it reads the PC as a user's own run does."""
        where = where or {"disks": ["sdc"]}
        fixture = self.tmp / "probe.json"
        argv = [*map(str, copies), "--data", str(self.tmp), *args]
        if probe != "this PC":
            probe = probe or pc([place(str(c), **where) for c in copies])
            fixture.write_text(json.dumps(probe), encoding="utf-8")
            argv += ["--probe-file", str(fixture)]
        stdin = SimpleNamespace(isatty=lambda: False, buffer=io.BytesIO(f"{typed}\n".encode()))
        out, err = io.StringIO(), io.StringIO()
        with (
            mock.patch.dict(os.environ, {"HOPOVER_OPTIONS": str(self.options), **(env or {})}),
            mock.patch.object(sys, "stdin", stdin),
            mock.patch.object(backup, "find_seven_zip", lambda: test_backup.SEVEN_ZIP),
            contextlib.redirect_stdout(out),
            contextlib.redirect_stderr(err),
        ):
            code = ready.main(argv)
        return code, out.getvalue(), err.getvalue()


class CommandTests(Command):
    def test_a_missing_copy_is_no_go(self):
        code, out, _ = self.run_command(self.tmp / "gone.hopover.7z")
        self.assertEqual(code, 1)
        self.assertIn("there is no Backup at", out)
        self.assertIn("NOT READY: 2 checks failed", out)

    def test_lists_each_drive_with_its_id_and_whether_it_is_wiped(self):
        self.options.write_text(json.dumps(OPTIONS), encoding="utf-8")
        _, out, _ = self.run_command(self.tmp / "gone.hopover.7z")
        said = {n: line for line in out.splitlines() for n in ("Fast", "Old", "Big") if n in line}
        self.assertIn(": wiped, always", said["Fast"])
        self.assertIn(": wiped", said["Old"])
        self.assertIn("linux.wipedDrives", said["Old"])
        self.assertIn("kept", said["Big"])
        self.assertIn("id-kept", said["Big"])
        self.assertIn(str(self.options), out)

    def test_reads_this_pc_with_the_users_options(self):
        options = {"linux": {"devRoot": "~/work"}, "backup": {"provider": "restic"}}
        self.options.write_text(json.dumps(options), encoding="utf-8")
        copy = os.path.abspath(self.tmp / "gone.hopover.7z")
        found = pc([place(copy, disks=["sdc"])])
        with mock.patch.object(ready.system, "system_probe", return_value=found) as reads:
            _, out, err = self.run_command(copy, probe="this PC")
        self.assertEqual(err, "")
        self.assertIn("Big One", out)
        [(_, home, given, copies)] = [call.args for call in reads.call_args_list]
        self.assertEqual((home, copies), (Path.home(), [copy]))
        self.assertEqual(given["linux"]["devRoot"], "~/work")
        self.assertEqual(given["backup"]["provider"], "restic")

    def test_calls_no_drive_inside_kept_when_it_cant_tell_which_holds_the_system(self):
        drives = [drive(**{**d, "system": False}) for d in DRIVES]
        probe = pc([place(str(self.tmp / "x"), disks=["sdc"])], drives=drives, systemKnown=False)
        _, out, _ = self.run_command(self.tmp / "x", probe=probe)
        kept = [line.split(",")[0].strip() for line in out.splitlines() if ": kept" in line]
        self.assertEqual(kept, ["Stick One"])

    def test_a_check_that_cant_finish_exits_1_and_says_why(self):
        self.options.write_text("{ not json", encoding="utf-8")
        code, out, err = self.run_command(self.tmp / "gone.hopover.7z")
        self.assertEqual(code, 1)
        self.assertIn("couldn't finish", err)
        self.assertNotIn("READY to wipe", out)

    def test_a_check_with_no_seven_zip_exits_1(self):
        copy = self.tmp / "x.hopover.7z"
        copy.write_bytes(b"x")
        with mock.patch.object(test_backup, "SEVEN_ZIP", None):
            code, _, err = self.run_command(copy)
        self.assertEqual(code, 1)
        self.assertIn("No 7-Zip here", err)

    def test_wont_run_under_sudo(self):
        # The Options are the user's: root's would lack the drives they marked.
        with mock.patch.object(os, "geteuid", lambda: 0, create=True):
            code, out, err = self.run_command(self.tmp / "x", env={"SUDO_USER": "me"})
        self.assertEqual((code, out), (1, ""))
        self.assertIn("without sudo", err)
        # Root's own PC, with no sudo: these are the user's Options.
        with (
            mock.patch.object(os, "geteuid", lambda: 0, create=True),
            mock.patch.dict(os.environ),
        ):
            os.environ.pop("SUDO_USER", None)
            _, out, err = self.run_command(self.tmp / "x")
        self.assertEqual(err, "")
        self.assertIn("NOT READY", out)


class ChecksABackup(Command, test_backup.NeedsSevenZip):
    """The command on real Backups."""

    def backup(self, password=test_backup.PASSWORD, **manifest):
        """A real Backup made an hour ago that holds Your files."""
        made = datetime.now(timezone.utc) - timedelta(hours=1)
        said = {
            **json.loads(test_backup.MANIFEST),
            "created": f"{made:%Y-%m-%dT%H:%M:%S}.1234567Z",
            "groups": ["your-files"],
            **manifest,
        }
        files = {**test_backup.FILES, "hopover.json": json.dumps(said)}
        return self.make(files=files, password=password)

    def test_go_exits_0(self):
        code, out, err = self.run_command(self.backup(), typed=test_backup.PASSWORD)
        self.assertEqual((code, err), (0, ""), out)
        self.assertIn("READY to wipe", out)
        self.assertNotIn("NOT READY", out)
        self.assertNotIn(test_backup.PASSWORD, out)

    def test_an_unprotected_backup_needs_no_password(self):
        self.assertEqual(self.run_command(self.backup(password=None))[0], 0)

    def test_the_wrong_password_is_no_go(self):
        code, out, _ = self.run_command(self.backup(), typed="not the password")
        self.assertEqual(code, 1)
        self.assertIn("that password doesn't open", out)

    def test_a_drive_marked_in_the_options_is_no_go(self):
        self.options.write_text('{"linux": {"wipedDrives": ["id-kept"]}}', encoding="utf-8")
        code, out, _ = self.run_command(self.backup(), typed=test_backup.PASSWORD)
        self.assertEqual(code, 1)
        self.assertIn("no copy is sure to survive", out)

    def test_two_backups_arent_copies_of_one(self):
        copies = self.backup(), self.backup(computerName="OTHER-PC")
        code, out, _ = self.run_command(*copies, typed=test_backup.PASSWORD)
        self.assertEqual(code, 1)
        self.assertIn("aren't copies of one Backup", out)

    def test_the_age_limit_can_be_given(self):
        old = f"{datetime.now(timezone.utc) - timedelta(hours=30):%Y-%m-%dT%H:%M:%S}Z"
        copy = self.backup(created=old)
        self.assertEqual(self.run_command(copy, typed=test_backup.PASSWORD)[0], 1)
        code, _, _ = self.run_command(
            copy, typed=test_backup.PASSWORD, args=["--max-age-hours", "48"]
        )
        self.assertEqual(code, 0)

    def test_an_archive_that_isnt_a_backup_hopover_can_read_is_no_go(self):
        # Even when a cloud backup service would make up for Your files.
        self.options.write_text('{"backup": {"provider": "carbonite"}}', encoding="utf-8")
        cloud = {"service": "carbonite", "supported": False}
        for files, said in (
            ({"notes.txt": "hello"}, "is damaged"),
            ({"hopover.json": test_backup.NEWER}, "newer Hopover"),
        ):
            with self.subTest(said=said):
                copy = self.make(files=files, password=None)
                probe = pc([place(str(copy), disks=["sdc"])], cloudBackup=cloud)
                code, out, _ = self.run_command(copy, probe=probe)
                self.assertEqual(code, 1)
                self.assertIn(said, out)

    def test_tests_only_the_copies_that_survive_when_one_does(self):
        kept = self.backup()
        gone = self.tmp / "gone.hopover.7z"
        places = [place(str(gone), disks=["sda"]), place(str(kept), disks=["sdc"])]
        with mock.patch.object(backup, "test_backup", wraps=backup.test_backup) as testing:
            code, out, _ = self.run_command(
                gone, kept, typed=test_backup.PASSWORD, probe=pc(places)
            )
        self.assertEqual(code, 0, out)
        self.assertEqual([c.args[0] for c in testing.call_args_list], [str(kept)])


if __name__ == "__main__":
    unittest.main()
