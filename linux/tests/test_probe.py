"""Tests for linux/probe.py: the places Back up suggests saving a Backup on Linux, as
tests/SaveBackup.Tests.ps1 tests Get-SavePlaces in lib/Probe.ps1. Each reads a scratch filesystem
root, with a stand-in for lsblk and stat that prints what they print.

    python3 -m unittest discover -s linux/tests
"""

import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from types import SimpleNamespace
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

import export_settings  # noqa: E402
import probe  # noqa: E402


class SavePlacesTests(unittest.TestCase):
    def setUp(self):
        self.root = Path(tempfile.mkdtemp(prefix="hopover-probe-"))
        self.addCleanup(shutil.rmtree, self.root, True)
        self.home = self.root / "home" / "me"
        self.home.mkdir(parents=True)
        self.devices = []
        self.file_systems = {}

    def device(self, *mounts, label=None, kind="ext2/ext3", children=(), **flags):
        """One of lsblk's rows, mounted on folders made for it under the scratch root."""
        paths = []
        for m in mounts:
            p = self.root / m if m else self.root
            p.mkdir(parents=True, exist_ok=True)
            self.file_systems[str(p)] = kind
            paths.append(str(p))
        row = {"label": label, "mountpoints": paths or [None], "hotplug": False, "rm": False}
        return {**row, **flags, **({"children": list(children)} if children else {})}

    def run_tool(self, args):
        if args[0] == "lsblk":
            return 0, json.dumps({"blockdevices": self.devices})
        self.assertEqual(args[:-1], ["stat", "-f", "-c", "%T", "--"])
        return 0, self.file_systems.get(args[-1], "ext2/ext3") + "\n"

    def places(self, run=None):
        with mock.patch.object(shutil, "disk_usage", lambda p: SimpleNamespace(free=5000)):
            return probe.save_places(run or self.run_tool, self.home, self.root)

    def paths(self):
        return [Path(p["path"]).relative_to(self.root).as_posix() for p in self.places()]

    def dropbox(self, info):
        (self.home / ".dropbox").mkdir()
        text = info if isinstance(info, str) else json.dumps(info)
        (self.home / ".dropbox/info.json").write_text(text, encoding="utf-8")

    def test_lists_removable_drives_then_synced_folders_then_other_drives(self):
        box = self.home / "Dropbox"
        box.mkdir()
        self.dropbox({"personal": {"path": str(box), "host": 1}})
        self.devices = [
            self.device(children=[self.device("")]),
            self.device(children=[self.device("mnt/data", label="Data")]),
            self.device(
                hotplug=True,
                children=[self.device("media/me/STICK", label="STICK", kind="msdos")],
            ),
        ]
        stick, synced, data = self.places()
        self.assertEqual(
            stick,
            {
                "path": str(self.root / "media/me/STICK"),
                "kind": "removable",
                "service": None,
                "label": "STICK",
                "freeBytes": 5000,
                "fileSystem": "FAT32",
                "wiped": False,
            },
        )
        self.assertEqual((synced["kind"], synced["service"]), ("synced", "dropbox"))
        self.assertEqual(synced["path"], str(box / "Hopover Backups"))
        self.assertEqual((synced["label"], synced["freeBytes"]), ("Dropbox", 5000))
        self.assertEqual((data["kind"], data["label"]), ("drive", "Data"))

    def test_a_drive_is_removable_when_the_disk_it_is_on_is(self):
        # A USB disk's partition, and an encrypted one opened: only the disk says so.
        opened = self.device("run/media/me/Safe")
        self.devices = [self.device(rm=True, children=[self.device(children=[opened])])]
        self.assertEqual([p["kind"] for p in self.places()], ["removable"])

    def test_leaves_out_the_system_and_what_isnt_where_drives_are_mounted(self):
        self.devices = [
            self.device("", "mnt/whole-disk"),
            self.device("home"),
            self.device("boot/efi", kind="msdos"),
            self.device("srv/files"),
            self.device("srv/media/usb"),
            self.device("mnt"),
            # Restore doesn't look in this one.
            self.device("mnt/deep/er"),
            self.device(),
            self.device("mnt/kept"),
        ]
        # lsblk's word for the swap partition, which has no folder.
        self.devices.append({"label": None, "mountpoints": ["[SWAP]"]})
        self.assertEqual(self.paths(), ["mnt/kept"])

    def test_leaves_out_a_drive_mounted_on_any_of_the_systems_folders_too(self):
        for folder in ("boot", "boot/efi", "efi", "home", "usr", "var"):
            with self.subTest(folder=folder):
                self.devices = [self.device(folder, "mnt/too")]
                self.assertEqual(self.places(), [])

    def test_waits_only_seconds_for_what_the_page_asks(self):
        done = SimpleNamespace(returncode=0, stdout="")
        for tool in ("lsblk", "stat"):
            with mock.patch.object(subprocess, "run", return_value=done) as ran:
                export_settings.run_command([tool])
            self.assertEqual(ran.call_args.kwargs["timeout"], 10, tool)

    def test_suggests_a_drive_with_a_folder_mounted_elsewhere_too(self):
        self.devices = [self.device("home/me/Docs", "mnt/data"), self.device("home", "mnt/homes")]
        self.assertEqual(self.paths(), ["mnt/data"])

    def test_passes_over_a_drive_that_doesnt_say_what_it_is(self):
        # stat gave up on it: asking for its free space could hold the page up.
        self.devices = [self.device("mnt/hung", kind=""), self.device("mnt/here")]

        def run(args):
            return (127, "") if args[-1].endswith("hung") else self.run_tool(args)

        self.assertEqual([Path(p["path"]).name for p in self.places(run)], ["here"])

    def test_leaves_out_a_disc(self):
        self.devices = [
            self.device("media/me/INSTALL", kind="isofs", rm=True),
            self.device("media/me/FILM", kind="udf", rm=True),
        ]
        self.assertEqual(self.places(), [])

    @unittest.skipIf(os.name != "posix" or os.geteuid() == 0, "a folder's mode binds only a user")
    def test_leaves_out_a_drive_you_cant_write_to(self):
        self.devices = [self.device("mnt/roots"), self.device("mnt/yours")]
        (self.root / "mnt/roots").chmod(0o555)
        self.assertEqual(self.paths(), ["mnt/yours"])

    def test_lists_a_drive_once_in_order_of_its_folder(self):
        # A RAID's file system shows under each of its disks, and one drive can be mounted twice.
        raid = self.device("mnt/raid")
        self.devices = [
            self.device("mnt/twice-b", "mnt/twice-a"),
            self.device(children=[raid]),
            self.device(children=[raid]),
        ]
        self.assertEqual(self.paths(), ["mnt/raid", "mnt/twice-a"])

    def test_a_drive_gone_since_lsblk_saw_it_is_passed_over(self):
        self.devices = [self.device("media/me/GONE", rm=True), self.device("mnt/here")]
        (self.root / "media/me/GONE").rmdir()
        self.assertEqual(self.paths(), ["mnt/here"])

    def test_suggests_nothing_without_lsblk_or_with_output_it_cant_read(self):
        for out in ((127, ""), (0, "not json"), (0, "[]"), (0, '{"blockdevices": null}')):
            with self.subTest(out=out):
                self.assertEqual(self.places(lambda args, out=out: out), [])

    @unittest.skipIf(os.name != "posix", "the stand-in is a shell script")
    def test_reads_a_drives_name_as_utf_8_whatever_the_pcs_language(self):
        # The real run_command, and a stand-in lsblk that prints as lsblk does: in its locale.
        (self.root / "mnt/musique").mkdir(parents=True)
        self.devices = [self.device("mnt/musique", label="Été")]
        text = json.dumps({"blockdevices": self.devices}, ensure_ascii=False)
        (self.root / "utf-8.json").write_text(text, encoding="utf-8")
        tools = self.root / "bin"
        tools.mkdir()
        lsblk = tools / "lsblk"
        lsblk.write_text(
            f'#!/bin/sh\n[ "$LC_ALL" = C.UTF-8 ] && cat "{self.root}/utf-8.json" || echo "{{}}"\n'
        )
        lsblk.chmod(0o755)
        path = f"{tools}{os.pathsep}{os.environ['PATH']}"
        with mock.patch.dict(os.environ, {"PATH": path, "LC_ALL": "POSIX"}):
            places = self.places(export_settings.run_command)
        self.assertEqual([p["label"] for p in places], ["Été"])

    @unittest.skipIf(os.name != "posix", "the stand-in is a shell script")
    def test_a_drive_name_that_isnt_utf_8_leaves_the_others_listed(self):
        (self.root / "mnt/here").mkdir(parents=True)
        self.devices = [self.device("mnt/ODD"), self.device("mnt/here")]
        text = json.dumps({"blockdevices": self.devices}).encode().replace(b"ODD", b"\xff")
        (self.root / "odd.json").write_bytes(text)
        tools = self.root / "bin"
        tools.mkdir()
        (tools / "lsblk").write_text(f'#!/bin/sh\ncat "{self.root}/odd.json"\n')
        (tools / "lsblk").chmod(0o755)
        path = f"{tools}{os.pathsep}{os.environ['PATH']}"
        with mock.patch.dict(os.environ, {"PATH": path}):
            places = self.places(export_settings.run_command)
        self.assertEqual([Path(p["path"]).name for p in places], ["here"])

    def test_passes_over_a_dropbox_folder_that_isnt_there_or_cant_be_read(self):
        self.dropbox({"personal": {"path": str(self.home / "gone")}, "business": "?", "x": {}})
        self.assertEqual(self.places(), [])
        (self.home / ".dropbox/info.json").write_text("{", encoding="utf-8")
        self.assertEqual(self.places(), [])

    def test_lists_both_of_a_works_and_a_personal_dropbox(self):
        for name in ("Dropbox (Personal)", "Dropbox (Work)"):
            (self.home / name).mkdir()
        self.dropbox(
            {
                "personal": {"path": str(self.home / "Dropbox (Personal)")},
                "business": {"path": str(self.home / "Dropbox (Work)")},
            }
        )
        self.assertEqual(
            [p["label"] for p in self.places()], ["Dropbox (Personal)", "Dropbox (Work)"]
        )

    def test_the_synced_folder_is_the_one_windows_uses(self):
        common = Path(__file__).resolve().parents[2] / "lib" / "Common.ps1"
        [name] = re.findall(r"^\$SyncedBackupFolder = '([^']+)'", common.read_text("utf-8"), re.M)
        self.assertEqual(probe.SYNCED_BACKUP_FOLDER, name)


@unittest.skipIf(os.name != "posix", "mountinfo is Linux's")
class DriveOfTests(unittest.TestCase):
    """drive_of, on a mountinfo as Linux writes it."""

    def test_two_subvolumes_of_one_drive_are_one_drive(self):
        with tempfile.TemporaryDirectory() as folder:
            mounts = Path(folder) / "mountinfo"
            mounts.write_text(
                "22 1 0:30 /@ / rw - btrfs /dev/sda2 rw\n"
                "23 22 0:30 /@home /home rw - btrfs /dev/sda2 rw\n"
                "24 22 8:33 / /mnt/two\\040words rw - ext4 /dev/sdc1 rw\n"
                "25 22 8:49 / /mnt/two rw - ext4 /dev/sdd1 rw\n"
                # Mounted when first opened: the drive's own line comes after systemd's.
                "26 22 0:50 / /mnt/usb rw - autofs systemd-1 rw\n"
                "27 26 8:65 / /mnt/usb rw - ext4 /dev/sde1 rw\n"
            )
            drives = [
                probe.drive_of(p, mounts)
                for p in (
                    "/tmp",
                    "/home/me/x",
                    "/mnt/two words/a",
                    "/mnt/two",
                    "/mnt/usb",
                    "/mnt/usb2",
                )
            ]
        self.assertEqual(drives, ["0:30", "0:30", "8:33", "8:49", "8:65", "0:30"])

    def test_without_mountinfo_it_is_the_folder_s_own_device(self):
        self.assertEqual(probe.drive_of("/", "/not/there"), os.stat("/").st_dev)


if __name__ == "__main__":
    unittest.main()
