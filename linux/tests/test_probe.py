"""Tests for linux/probe.py: the places Back up suggests saving a Backup on Linux, as
tests/SaveBackup.Tests.ps1 tests Get-SavePlaces in lib/Probe.ps1. Each reads a scratch filesystem
root, with a stand-in for lsblk and stat that prints what they print.

    python3 -m unittest discover -s linux/tests
"""

import json
import os
import re
import shutil
import socket
import subprocess
import sys
import tempfile
import unittest
from functools import partial
from pathlib import Path
from types import SimpleNamespace
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

import export_settings  # noqa: E402
import probe  # noqa: E402

LOOK_UP = socket.getaddrinfo


class SavePlacesTests(unittest.TestCase):
    def setUp(self):
        self.root = Path(tempfile.mkdtemp(prefix="hopover-probe-"))
        self.addCleanup(shutil.rmtree, self.root, True)
        self.home = self.root / "home" / "me"
        self.home.mkdir(parents=True)
        self.devices = []
        self.file_systems = {}
        self.number = 0

    def device(self, *mounts, label=None, kind="ext2/ext3", children=(), **flags):
        """One of lsblk's rows, mounted on folders made for it under the scratch root."""
        paths = []
        for m in mounts:
            p = self.root / m if m else self.root
            p.mkdir(parents=True, exist_ok=True)
            self.file_systems[str(p)] = kind
            paths.append("/" + m)
        self.number += 1
        name = "sd" + chr(96 + self.number)
        row = {
            "kname": name,
            "path": f"/dev/{name}",
            "maj:min": f"8:{self.number}",
            "type": "disk",
            "size": 10**9,
            "model": "Disk",
            "tran": "sata",
            "ptuuid": f"table-{name}",
            "uuid": None,
            "fstype": kind,
            "label": label,
            "mountpoints": paths or [None],
            "hotplug": False,
            "rm": False,
        }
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
                tran="usb",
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
        self.devices = [self.device(tran="usb", children=[self.device(children=[opened])])]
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
        self.devices.append(self.device(mountpoints=["[SWAP]"]))
        self.assertEqual(self.paths(), ["mnt/kept"])
        # With no mountinfo even the remaining internal disk could hold the system.
        self.assertEqual(self.places()[0]["wipeReason"], "unknown")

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


class SystemProbeTests(unittest.TestCase):
    """system_probe, what the Ready check knows of a PC: a scratch filesystem root with the mounts
    and btrfs members the kernel lists, and a stand-in for lsblk that prints what it prints (its
    shape taken from a real run, on the emulated PC of #176)."""

    def setUp(self):
        self.root = Path(tempfile.mkdtemp(prefix="hopover-probe-"))
        self.addCleanup(shutil.rmtree, self.root, True)
        self.home = self.root / "home/me"
        self.home.mkdir(parents=True)
        self.lines = []
        self.disks = []
        self.numbers = {}
        self.kernel_names = {}
        self.options = {"linux": {"devRoot": str(self.root / "no-dev-root")}}
        self.names = {}
        looks_up = mock.patch("socket.getaddrinfo", self.look_up)
        looks_up.start()
        self.addCleanup(looks_up.stop)

    def look_up(self, host, *args, **kwargs):
        """getaddrinfo, which knows only the names in `names`: no test asks a real name server."""
        if re.fullmatch(r"[\d.]+|.*:.*", host):
            return LOOK_UP(host, *args, **kwargs)
        host.encode("idna")  # as getaddrinfo does, which refuses a name too long to be one
        if host not in self.names:
            raise socket.gaierror(socket.EAI_NONAME, "Name or service not known")
        found = []
        for address in self.names[host]:
            found += LOOK_UP(address, *args, **kwargs)
        return found

    def row(self, name, kind="part", children=(), **values):
        """One of lsblk's rows. A row under several disks has the same number under each."""
        number = self.numbers.setdefault(name, f"8:{len(self.numbers)}")
        # An opened LUKS or LVM volume has a name of its own, and the kernel's.
        mapped = kind in ("crypt", "lvm")
        path = f"/dev/mapper/{name}" if mapped else f"/dev/{name}"
        self.kernel_names[name] = "dm-" + number.split(":")[1] if mapped else name
        columns = ("size", "model", "tran", "ptuuid", "uuid", "fstype", "label")
        row = {"name": name, "kname": self.kernel_names[name], "path": path}
        row.update({"maj:min": number, "type": kind})
        row.update(dict.fromkeys(columns), size=10**9, mountpoints=[None], hotplug=False, rm=False)
        row.update(values)
        return {**row, "children": list(children)} if children else row

    def disk(self, name, *children, **values):
        values = {"ptuuid": f"table-{name}", "tran": "sata", "model": f"Model {name}", **values}
        self.disks.append(self.row(name, "disk", children, **values))

    def mount(self, folder, device, fs="ext4", source=None, options="rw"):
        """A line of mountinfo: `device` is a row's name, or the number of one lsblk hasn't got.
        Its first two numbers are its own and that of the mount it was made on."""
        number = self.numbers.get(device, device)
        folder = folder.replace(" ", "\\040")
        on, nearest = 1, ""
        for above in map(str.split, self.lines):
            inside = f"{folder}/".startswith(above[4].rstrip("/") + "/")
            if inside and len(above[4]) >= len(nearest):
                on, nearest = above[0], above[4]
        ids = f"{30 + len(self.lines)} {on}"
        source = source or f"/dev/{device}"
        self.lines.append(f"{ids} {number} / {folder} rw - {fs} {source} {options}\n")

    def btrfs(self, *members, uuid="b1"):
        for m in members:
            name = self.kernel_names.get(m, m)
            folder = self.root / "sys/fs/btrfs" / uuid / "devices" / name
            folder.mkdir(parents=True, exist_ok=True)

    def usual_pc(self):
        """sda: the system. sdb: a data drive."""
        self.disk("sda", self.row("sda1"), self.row("sda2"))
        self.disk("sdb", self.row("sdb1"))
        self.mount("/", "sda2")
        self.mount("/mnt/data", "sdb1")

    def run_tool(self, args):
        """lsblk, printing the columns it is asked for. It nests a disk's volumes under it only
        when NAME is one of them; else it lists every device by itself."""
        if args[:4] == ["stat", "-c", "%n", "--"]:
            return 1, "\n".join(p for p in args[4:] if Path(p).exists())
        if args[0] == "stat":
            return 0, "ext2/ext3" if "-f" in args else ""
        if args[0] != "lsblk":
            return 127, ""
        self.assertEqual(args[:-1], ["lsblk", "--json", "--bytes", "--output"])
        columns = args[-1].lower().split(",")
        flat = []

        def shown(row):
            out = {k: row[k] for k in columns}
            below = [shown(c) for c in row.get("children", [])]
            if below and "name" in columns:
                out["children"] = below
            flat.append(out)
            return out

        tree = [shown(d) for d in self.disks]
        return 0, json.dumps({"blockdevices": tree if "name" in columns else flat})

    def probe(self, *copies, run=None):
        (self.root / "proc/self").mkdir(parents=True, exist_ok=True)
        text = "".join(self.lines)
        (self.root / "proc/self/mountinfo").write_text(text, encoding="utf-8", newline="\n")
        copies = [str(self.root / c) for c in copies]
        return probe.system_probe(run or self.run_tool, self.home, self.options, copies, self.root)

    def where(self, copy, run=None):
        """Where one copy is, and what it's on."""
        [place] = self.probe(copy, run=run)["copies"]
        self.assertEqual(place["path"], str(self.root / copy))
        return place["kind"], place["disks"]

    def drives(self, key, run=None):
        return {d["device"]: d[key] for d in self.probe(run=run)["drives"]}

    # --- which disks ---

    def test_traces_a_copy_to_the_disk_it_is_on(self):
        self.usual_pc()
        self.assertEqual(self.where("mnt/data/Backups/x"), ("disk", ["sdb"]))
        self.assertEqual(self.where("home/me/x"), ("disk", ["sda"]))
        self.assertEqual(self.drives("system"), {"sda": True, "sdb": False})
        self.assertTrue(self.probe()["systemKnown"])

    def test_a_data_partition_on_the_systems_disk_is_on_that_disk(self):
        self.disk("sda", self.row("sda1"), self.row("sda2"))
        self.mount("/", "sda1")
        self.mount("/mnt/data", "sda2")
        self.assertEqual(self.where("mnt/data/x"), ("disk", ["sda"]))
        self.assertEqual(self.drives("system"), {"sda": True})

    def prepare_mounts(self):
        (self.root / "proc/self").mkdir(parents=True, exist_ok=True)
        (self.root / "proc/self/mountinfo").write_text(
            "".join(self.lines), encoding="utf-8", newline="\n"
        )
        for line in self.lines:
            (self.root / line.split()[4].lstrip("/")).mkdir(parents=True, exist_ok=True)

    def suggested(self, **options):
        self.prepare_mounts()
        return probe.save_places(self.run_tool, self.home, self.root, **options)

    def test_greys_out_a_partition_on_the_system_disk_and_a_marked_disk(self):
        self.disk("sda", self.row("sda1"), self.row("sda2", mountpoints=["/mnt/data"]))
        self.disk("sdb", self.row("sdb1", mountpoints=["/mnt/other"]), ptuuid="TABLE-B")
        self.mount("/", "sda1")
        self.mount("/mnt/data", "sda2")
        self.mount("/mnt/other", "sdb1")
        data, other = self.suggested(marked=["table-b", "table-sda"])
        self.assertEqual((data["wiped"], data["wipeReason"]), (True, "system"))
        self.assertEqual((other["wiped"], other["wipeReason"]), (True, "marked"))
        self.assertFalse(self.suggested()[1]["wiped"])

    def test_suggestions_follow_all_the_disks_of_a_pool_and_a_logical_volume(self):
        both = self.row("pool", "lvm", mountpoints=["/mnt/lvm"])
        self.disk("sda", self.row("sda1"), self.row("sda2"))
        self.disk("sdb", self.row("sdb1", mountpoints=["/mnt/btrfs"]), both)
        self.disk("sdc", both)
        self.mount("/", "sda1")
        self.mount("/mnt/btrfs", "0:40", "btrfs", "/dev/sdb1")
        self.btrfs("sdb1", "sda2")
        self.mount("/mnt/lvm", "pool")
        pool, lvm = self.suggested(marked=["table-sdc"])
        self.assertEqual((pool["wipeReason"], lvm["wipeReason"]), ("system", "marked"))
        self.assertEqual([p["wiped"] for p in self.suggested()], [True, False])

    def test_suggests_cards_and_usb_first_even_with_hot_plug_sata(self):
        self.disk("sda", self.row("sda1"))
        self.disk("sdb", mountpoints=["/mnt/a"], hotplug=True, rm=True)
        self.disk("sdc", mountpoints=["/mnt/b"], tran="usb")
        self.disk("mmcblk0", mountpoints=["/mnt/c"], tran=None)
        card = self.root / "sys/block/mmcblk0/device"
        card.mkdir(parents=True)
        (card / "type").write_text("SD\n")
        self.mount("/", "sda1")
        self.mount("/mnt/a", "sdb")
        self.mount("/mnt/b", "sdc")
        self.mount("/mnt/c", "mmcblk0")
        self.assertEqual(
            [(Path(p["path"]).name, p["kind"]) for p in self.suggested()],
            [("b", "removable"), ("c", "removable"), ("a", "drive")],
        )

    def test_destinations_reads_linux_marks_but_accepts_a_typed_path(self):
        import hopover_server

        self.disk("sda", self.row("sda1"))
        self.disk("sdb", mountpoints=["/mnt/data"])
        self.mount("/", "sda1")
        self.mount("/mnt/data", "sdb")
        self.prepare_mounts()
        (self.home / ".dropbox").mkdir()
        (self.home / "Dropbox").mkdir()
        info = {"personal": {"path": str(self.home / "Dropbox")}}
        (self.home / ".dropbox/info.json").write_text(json.dumps(info), encoding="utf-8")
        options = self.root / "options.json"
        options.write_text('{"linux":{"wipedDrives":["TABLE-SDB"]}}', encoding="utf-8")
        env = {"HOPOVER_OPTIONS": str(options), "HOPOVER_DATA": str(self.root)}
        server = hopover_server.Hopover()
        req = mock.Mock(path="/api/destinations", headers={"X-Token": server.token})
        with (
            mock.patch.dict(os.environ, env),
            mock.patch.object(os.path, "expanduser", return_value=str(self.home)),
            mock.patch.object(probe, "save_places", partial(probe.save_places, root=self.root)),
            mock.patch.object(
                export_settings, "run_command", side_effect=lambda args, **kw: self.run_tool(args)
            ),
        ):
            server.handle(req, "GET")
        synced, disk = req.send_json.call_args.args[0]["places"]
        self.assertFalse(synced["wiped"])
        self.assertEqual((disk["wiped"], disk["wipeReason"]), (True, "marked"))
        self.assertEqual(disk["path"], str(self.root / "mnt/data"))
        req.path = "/api/backup"
        req.read_body.return_value = json.dumps(
            {
                "name": "Laptop",
                "password": "test fixture",
                "passwordAgain": "test fixture",
                "destination": disk["path"],
            }
        )
        with (
            mock.patch.dict(os.environ, env),
            mock.patch.object(hopover_server.jobs, "jobs_root", return_value=self.root / "jobs"),
            mock.patch.object(subprocess, "Popen") as job,
        ):
            job.return_value.poll.return_value = None
            server.handle(req, "POST")
        self.assertEqual(req.send_json.call_args.args[0]["job"]["destination"], disk["path"])

    def test_destinations_has_one_short_budget_for_all_tools(self):
        import hopover_server

        self.disk("sda", mountpoints=["/mnt/data"])
        self.mount("/", "sda")
        self.mount("/mnt/data", "sda")
        self.prepare_mounts()
        server = hopover_server.Hopover()
        req = mock.Mock(path="/api/destinations", headers={"X-Token": server.token})
        env = {"HOPOVER_OPTIONS": str(self.root / "none"), "HOPOVER_DATA": str(self.root)}
        done = SimpleNamespace(returncode=0, stdout=json.dumps({"blockdevices": self.disks}))
        with (
            mock.patch.dict(os.environ, env),
            mock.patch.object(os.path, "expanduser", return_value=str(self.home)),
            mock.patch.object(probe, "save_places", partial(probe.save_places, root=self.root)),
            mock.patch.object(hopover_server.time, "monotonic", side_effect=[0, 0.25, 2]),
            mock.patch.object(subprocess, "run", return_value=done) as ran,
        ):
            server.handle(req, "GET")
        self.assertEqual(ran.call_count, 1)
        self.assertEqual(ran.call_args.kwargs["timeout"], 1.75)
        req.send_json.assert_called_once_with({"places": []})

    def test_the_disks_of_usr_var_and_home_hold_the_system_too(self):
        for folder in ("/usr", "/var", "/home"):
            with self.subTest(folder=folder):
                self.setUp()
                self.usual_pc()
                # The user's own home folder is elsewhere, so it isn't what makes /home count.
                self.home = self.root / "srv/me"
                self.home.mkdir(parents=True)
                (self.root / folder[1:]).mkdir(exist_ok=True)
                self.disk("sdc", self.row("sdc1"))
                self.mount(folder, "sdc1")
                self.assertEqual(self.drives("system"), {"sda": True, "sdb": False, "sdc": True})

    def test_the_disk_of_the_users_home_folder_holds_the_system_too(self):
        # A home folder can be mounted by itself, or be somewhere other than /home.
        self.usual_pc()
        self.mount("/home/me", "sdb1")
        self.assertEqual(self.drives("system"), {"sda": True, "sdb": True})
        self.setUp()
        self.usual_pc()
        self.home = self.root / "mnt/data/me"
        self.home.mkdir(parents=True)
        self.assertEqual(self.drives("system"), {"sda": True, "sdb": True})

    def test_a_disk_that_only_holds_boot_or_the_efi_partition_doesnt_hold_the_system(self):
        self.usual_pc()
        for folder in ("/boot", "/boot/efi", "/efi"):
            (self.root / folder[1:]).mkdir(parents=True, exist_ok=True)
            self.mount(folder, "sdb1", "vfat")
        self.assertEqual(self.drives("system"), {"sda": True, "sdb": False})

    @unittest.skipIf(os.name != "posix", "needs a symbolic link")
    def test_follows_a_link_to_where_the_copy_or_home_really_is(self):
        # Fedora's atomic desktops keep /home in /var/home; a copy can be named through a link.
        self.usual_pc()
        shutil.rmtree(self.root / "home")
        (self.root / "var/home/me").mkdir(parents=True)
        (self.root / "home").symlink_to("var/home")
        self.disk("sdc", self.row("sdc1"))
        self.mount("/var/home", "sdc1")
        (self.root / "mnt/data").mkdir(parents=True)
        (self.root / "mnt/data/link").symlink_to("../../var/home/me")
        self.assertTrue(self.drives("system")["sdc"])
        self.assertEqual(self.where("mnt/data/link/x"), ("disk", ["sdc"]))

    def test_an_encrypted_drive_is_on_the_disk_beneath_it(self):
        self.usual_pc()
        self.disk("sdc", self.row("sdc1", children=[self.row("safe", "crypt")]))
        self.mount("/mnt/safe", "safe", source="/dev/mapper/safe")
        self.assertEqual(self.where("mnt/safe/x"), ("disk", ["sdc"]))
        self.assertTrue(self.probe("mnt/safe/x")["copies"][0]["encrypted"])
        self.assertFalse(self.probe("mnt/data/x")["copies"][0]["encrypted"])

    def test_an_lvm_volume_over_two_disks_is_on_both(self):
        self.usual_pc()
        both = self.row("vault-both", "lvm")
        self.disk("sdc", self.row("sdc1", children=[both]))
        self.disk("sdd", both)
        self.mount("/mnt/lvm", "vault-both", source="/dev/mapper/vault-both")
        self.assertEqual(self.where("mnt/lvm/x"), ("disk", ["sdc", "sdd"]))

    def test_an_lvm_volume_on_an_encrypted_partition_is_encrypted(self):
        self.usual_pc()
        inside = self.row("vault-one", "lvm")
        self.disk("sdc", self.row("sdc1", children=[self.row("safe", "crypt", [inside])]))
        self.mount("/mnt/lvm", "vault-one")
        self.assertTrue(self.probe("mnt/lvm/x")["copies"][0]["encrypted"])

    def test_a_btrfs_volume_is_on_every_disk_the_kernel_lists_for_it(self):
        # lsblk shows its mount on one disk only, and its number is no disk's.
        self.usual_pc()
        self.disk("sdc", self.row("sdc1"))
        self.mount("/mnt/pool", "0:40", "btrfs", "/dev/sdb1")
        self.btrfs("sdb1", "sdc1")
        self.btrfs("sda1", uuid="b2")
        self.assertEqual(self.where("mnt/pool/x"), ("disk", ["sdb", "sdc"]))

    def test_a_btrfs_system_over_two_disks_holds_both(self):
        self.disk("sda", self.row("sda1", children=[self.row("root", "crypt")]))
        self.disk("sdb", self.row("sdb1"))
        self.mount("/", "0:30", "btrfs", "/dev/mapper/root")
        self.btrfs("root", "sdb1")
        self.assertEqual(self.drives("system"), {"sda": True, "sdb": True})

    def test_a_btrfs_volume_can_be_mounted_by_the_kernels_name_for_its_device(self):
        self.usual_pc()
        self.disk("sdc", self.row("sdc1", children=[self.row("safe", "crypt")]))
        self.mount("/mnt/pool", "0:40", "btrfs", f"/dev/{self.kernel_names['safe']}")
        self.btrfs("safe")
        self.assertEqual(self.where("mnt/pool/x"), ("disk", ["sdc"]))

    def test_a_btrfs_volume_whose_disks_cant_all_be_told_isnt_known(self):
        self.usual_pc()
        self.mount("/mnt/pool", "0:40", "btrfs", "/dev/sdb1")
        self.assertEqual(self.where("mnt/pool/x"), ("unidentified", []))
        self.btrfs("sdb1", "sdz9")
        self.assertEqual(self.where("mnt/pool/x"), ("unidentified", []))

    # --- what isn't a disk ---

    def test_a_network_share_is_one(self):
        self.usual_pc()
        for fs, source in (
            ("nfs", "nas:/export"),
            ("nfs4", "[fd00::2]:/export"),
            ("cifs", "//nas/backups"),
            ("smb3", "//192.0.2.2/backups"),
            ("fuse.sshfs", "me@nas:/backups"),
        ):
            with self.subTest(fs=fs):
                self.lines = self.lines[:2]
                self.mount("/mnt/nas", "0:50", fs, source, "rw,addr=192.0.2.2")
                self.assertEqual(self.where("mnt/nas/x"), ("network", []))

    def test_a_share_this_pc_serves_itself_isnt_elsewhere(self):
        self.usual_pc()
        for fs, source in (
            ("nfs4", "localhost:/export"),
            ("nfs", "127.0.0.1:/export"),
            ("nfs4", "[::1]:/export"),
            ("cifs", "//LOCALHOST/backups"),
            ("fuse.sshfs", "me@localhost:/backups"),
            ("cifs", "//this-pc/backups"),
            ("cifs", "//This-PC.local/backups"),
            ("nfs4", "0.0.0.0:/export"),
            ("cifs", "//::ffff:127.0.0.1/backups"),
        ):
            with self.subTest(source=source), mock.patch("platform.node", lambda: "This-PC.lan"):
                self.lines = self.lines[:2]
                self.mount("/mnt/nas", "0:50", fs, source)
                self.assertEqual(self.where("mnt/nas/x"), ("unidentified", []))

    def test_a_share_at_one_of_this_pcs_own_addresses_isnt_elsewhere(self):
        # Under a name of its own, which the address the kernel mounted shows to be this PC.
        self.usual_pc()
        for address in ("127.0.0.1", "one it can't ask about"):
            with self.subTest(address=address):
                self.lines = self.lines[:2]
                options = f"rw,vers=4.2,addr={address.replace(' ', '-')}"
                self.mount("/mnt/nas", "0:50", "nfs4", "files:/export", options)
                self.assertEqual(self.where("mnt/nas/x"), ("unidentified", []))

    def test_an_sshfs_share_is_where_its_name_leads(self):
        # The kernel doesn't say which address an SSHFS share's name led to.
        self.usual_pc()
        self.names = {
            "nas": ["192.0.2.2"],
            "files": ["127.0.0.1"],
            "both": ["192.0.2.2", "127.0.0.1"],
        }
        elsewhere, unknown = ("network", []), ("unidentified", [])
        for name, expected in (
            ("nas", elsewhere),
            ("files", unknown),
            ("both", unknown),
            # A name only the user's SSH settings know.
            ("alias", unknown),
            # Longer than a name can be.
            ("a" * 64, unknown),
        ):
            with self.subTest(name=name):
                self.lines = self.lines[:2]
                self.mount(
                    "/mnt/nas", "0:50", "fuse.sshfs", f"me@{name}:/backups", "rw,user_id=1000"
                )
                self.assertEqual(self.where("mnt/nas/x"), expected)

    def test_a_share_that_doesnt_name_its_pc_isnt_known(self):
        self.usual_pc()
        self.mount("/mnt/nas", "0:50", "fuse.sshfs", "my-backups")
        self.assertEqual(self.where("mnt/nas/x"), ("unidentified", []))

    def test_a_file_system_that_can_span_disks_isnt_known_by_one_of_them(self):
        self.usual_pc()
        for fs, source in (("bcachefs", "/dev/sdb1:/dev/sda1"), ("f2fs", "/dev/sdb1")):
            with self.subTest(fs=fs):
                self.lines = self.lines[:1]
                self.mount("/mnt/data", "sdb1", fs, source)
                self.assertEqual(self.where("mnt/data/x"), ("unidentified", []))

    def test_a_disk_from_elsewhere_isnt_one_of_this_pcs(self):
        # What a ZFS pool, a file or another PC serves as a disk, whose own disks don't show.
        self.usual_pc()
        self.disk("zd0", tran=None)
        self.disk("ublkb0", tran=None)
        self.disk("sdc", tran="iscsi")
        for name in ("zd0", "ublkb0", "sdc"):
            with self.subTest(name=name):
                self.lines = self.lines[:2]
                self.mount("/mnt/x", name)
                self.assertEqual(self.where("mnt/x/y"), ("unidentified", []))
        self.assertEqual(sorted(self.drives("id")), ["sda", "sdb"])

    def test_memory_zfs_and_a_mount_it_doesnt_know_are_no_disk(self):
        self.usual_pc()
        self.disks.append(self.row("zram0", "disk"))
        self.disks.append(self.row("loop0", "loop"))
        # A disk served over the network, which may be on this PC as much as any other.
        self.disks.append(self.row("nbd0", "disk"))
        self.disks.append(self.row("rbd0", "disk"))
        for device, fs, kind in (
            ("0:51", "tmpfs", "memory"),
            ("0:51", "ramfs", "memory"),
            ("zram0", "ext4", "memory"),
            ("0:51", "zfs", "zfs"),
            ("loop0", "ext4", "unidentified"),
            ("nbd0", "ext4", "unidentified"),
            ("rbd0", "ext4", "unidentified"),
            ("0:51", "overlay", "unidentified"),
            ("0:51", "fuse.mergerfs", "unidentified"),
            ("0:51", "somethingnew", "unidentified"),
        ):
            with self.subTest(device=device, fs=fs):
                self.lines = self.lines[:2]
                self.mount("/mnt/x", device, fs, "x")
                [place] = self.probe("mnt/x/y")["copies"]
                self.assertEqual((place["kind"], place["disks"]), (kind, []))
                self.assertEqual(place["fileSystem"], fs)
        self.assertEqual(sorted(self.drives("id")), ["sda", "sdb"])

    def test_a_volume_partly_on_something_else_isnt_known(self):
        # LVM over a disk and a file.
        self.usual_pc()
        both = self.row("vault-odd", "lvm")
        self.disk("sdc", both)
        self.disks.append(self.row("loop0", "loop", [both]))
        self.mount("/mnt/odd", "vault-odd")
        self.assertEqual(self.where("mnt/odd/x"), ("unidentified", []))

    def test_takes_the_mount_nearest_the_copy_and_the_last_on_one_folder(self):
        self.usual_pc()
        self.disk("sdc", self.row("sdc1"))
        self.mount("/mnt/two words", "0:60", "autofs", "systemd-1")
        self.mount("/mnt/two words", "sdc1")
        self.mount("/mnt/dat", "0:51", "tmpfs", "tmpfs")
        self.assertEqual(self.where("mnt/two words/x"), ("disk", ["sdc"]))
        self.assertEqual(self.where("mnt/database/x"), ("disk", ["sda"]))
        self.assertEqual(self.where("mnt/data/x"), ("disk", ["sdb"]))

    def test_a_mount_that_another_hides_isnt_where_the_copy_is(self):
        self.usual_pc()
        self.disk("sdc", self.row("sdc1"))
        self.mount("/mnt/x/usb", "sdc1")
        self.assertEqual(self.where("mnt/x/usb/y"), ("disk", ["sdc"]))
        self.mount("/mnt/x", "sda1")
        self.assertEqual(self.where("mnt/x/usb/y"), ("disk", ["sda"]))

    # --- the system's disk ---

    def test_the_system_isnt_known_when_its_root_is_on_no_disk_it_can_tell(self):
        for fs in ("overlay", "zfs", "tmpfs", "nfs4"):
            with self.subTest(fs=fs):
                self.setUp()
                self.disk("sdb", self.row("sdb1"))
                self.mount("/", "0:30", fs, "nas:/x", "rw,addr=192.0.2.2")
                found = self.probe()
                self.assertFalse(found["systemKnown"])

    def test_the_system_isnt_known_when_part_of_it_isnt(self):
        for folder in ("/usr", "/var", "/home"):
            for fs, source in (
                ("zfs", "tank/x"),
                ("fuse.mergerfs", "a:b"),
                ("btrfs", "/dev/sdb1"),
            ):
                with self.subTest(folder=folder, fs=fs):
                    self.setUp()
                    self.usual_pc()
                    self.mount(folder, "0:31", fs, source)
                    self.assertFalse(self.probe()["systemKnown"])

    def test_a_home_on_the_network_or_in_memory_needs_no_disk(self):
        for fs in ("nfs4", "tmpfs"):
            with self.subTest(fs=fs):
                self.setUp()
                self.usual_pc()
                self.mount("/home", "0:31", fs, "nas:/home", "rw,addr=192.0.2.2")
                self.assertTrue(self.probe()["systemKnown"])

    # --- naming a drive ---

    def test_a_drives_id_is_its_partition_tables_else_its_file_systems(self):
        self.disk("sda", self.row("sda1", uuid="fs-a"), ptuuid="TABLE", uuid="fs-old")
        self.disk("sdb", ptuuid=None, uuid="fs-b")
        self.disk("sdc", self.row("sdc1", uuid="fs-c"), ptuuid=None)
        self.disk("sdd", ptuuid="00000000")
        self.assertEqual(
            self.drives("id"), {"sda": "TABLE", "sdb": "fs-b", "sdc": None, "sdd": None}
        )

    def test_names_a_drive_by_its_model_and_size(self):
        self.disk("sda", model="Fast One  ", size=500107862016)
        self.disk("sdb", model=None, size=2000398934016)
        self.disk("sdc", model=None, size=32010928128, tran="usb")
        self.assertEqual(
            self.drives("name"),
            {"sda": "Fast One, 500 GB", "sdb": "Drive, 2.0 TB", "sdc": "USB drive, 32 GB"},
        )

    def test_lists_the_volumes_a_drive_holds(self):
        self.disk(
            "sda",
            self.row("sda1", fstype="vfat", label="STICK", mountpoints=["/media/me/STICK"]),
            self.row("sda2", fstype="swap", mountpoints=["[SWAP]"]),
            self.row("sda3", fstype="ntfs", label="Old PC"),
            self.row("sda4"),
        )
        self.assertEqual(
            self.drives("volumes"),
            {
                "sda": [
                    {
                        "label": "STICK",
                        "folder": "/media/me/STICK",
                        "fileSystem": "vfat",
                        "windows": False,
                    },
                    {"label": "Old PC", "folder": None, "fileSystem": "ntfs", "windows": False},
                ]
            },
        )

    def test_finds_windows_without_mistaking_a_data_drive_for_it(self):
        (self.root / "mnt/dual/Windows/System32").mkdir(parents=True)
        self.disk("sda", self.row("sda1", fstype="ntfs", mountpoints=["/mnt/dual"]))
        self.disk("sdb", self.row("sdb1", fstype="ntfs", label="Data"))
        self.disk("sdc", self.row("sdc1", fstype="BitLocker"))
        self.disk("sdd", self.row("sdd1", fstype="ntfs", label="Windows"))
        held = self.drives("volumes")
        self.assertEqual([held[d][0]["windows"] for d in held], [True, False, True, True])

    def test_finds_installer_media_only_on_external_drives_even_unmounted(self):
        self.disk("sda", fstype="iso9660")
        self.disk("sdb", tran="usb", fstype="vfat", label="DATA")
        self.assertEqual(self.probe()["installerMedia"], [])
        self.disk("sdc", tran="usb", fstype="iso9660")
        self.disk("sdd", self.row("sdd1", fstype="udf"), tran="usb")
        self.disk("sde", self.row("sde1", fstype="vfat", label="ESD-USB"), tran="usb")
        self.assertEqual(self.probe()["installerMedia"], [f"Model sd{d}, 1 GB" for d in "cde"])

    def test_finds_the_installer_files_on_a_mounted_usb(self):
        self.disk("sda", tran="usb", mountpoints=["/media/me/STICK"])
        stick = self.root / "media/me/STICK"
        stick.mkdir(parents=True)
        self.assertFalse(self.probe()["installerMedia"])
        for name in ("sources/install.esd", ".disk/info", "casper", "live", "LiveOS", "arch/boot"):
            path = stick / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.touch()
            self.assertEqual(self.probe()["installerMedia"], ["Model sda, 1 GB"], name)
            path.unlink()

    def test_only_usb_drives_and_memory_cards_are_external(self):
        self.disk("sda", hotplug=True, rm=True)
        self.disk("sdb", tran="usb")
        self.disk("nvme0n1", tran="nvme", hotplug=True)
        # A card says SD. The soldered storage of a small laptop has such a name too, and says MMC.
        for name, kind in (("mmcblk0", "MMC"), ("mmcblk1", "SD"), ("mmcblk2", None)):
            self.disk(name, tran=None)
            if kind:
                (self.root / "sys/block" / name / "device").mkdir(parents=True)
                (self.root / "sys/block" / name / "device/type").write_text(kind + "\n")
        self.assertEqual(
            [name for name, external in self.drives("removable").items() if external],
            ["sdb", "mmcblk1"],
        )

    def test_leaves_out_an_empty_card_reader(self):
        self.disk("sda")
        self.disk("sdb", size=0, tran="usb")
        self.assertEqual(list(self.drives("id")), ["sda"])

    # --- tools that don't answer ---

    def test_no_copy_is_on_a_known_disk_when_lsblk_cant_be_read(self):
        self.usual_pc()
        row = json.dumps({"blockdevices": self.disks})
        odd = {**self.disks[1], "children": ["what?"]}
        for out in (
            (127, ""),
            (1, row),
            (0, ""),
            (0, "not json"),
            (0, "[]"),
            (0, '{"blockdevices": null}'),
            (0, '{"blockdevices": [{"name": "sdb"}]}'),
            (0, json.dumps({"blockdevices": [self.disks[0], odd]})),
        ):
            with self.subTest(out=out):
                run = lambda args, out=out: out if args[0] == "lsblk" else (0, "")  # noqa: E731
                self.assertEqual(self.where("mnt/data/x", run), ("unidentified", []))
                found = self.probe(run=run)
                self.assertEqual((found["drives"], found["systemKnown"]), ([], False))

    def test_no_copy_is_on_a_known_disk_without_the_kernels_mounts(self):
        self.usual_pc()
        for lines in ([], ["what is this\n"], [self.lines[0], "1 2 8:1 / /mnt/data rw\n"]):
            with self.subTest(lines=lines):
                self.lines = lines
                self.assertEqual(self.where("mnt/data/x")[0], "unidentified")

    def test_stops_when_a_copys_place_doesnt_answer(self):
        # A share whose PC is off holds up whatever asks about it.
        self.usual_pc()
        run = lambda args: (127, "") if "x" in args[-1][-1:] else self.run_tool(args)  # noqa: E731
        with self.assertRaisesRegex(TimeoutError, "didn't answer"):
            self.probe("mnt/data/x", run=run)

    def test_waits_only_seconds_for_a_copys_place_and_lsblk(self):
        done = SimpleNamespace(returncode=0, stdout="")
        with mock.patch.object(subprocess, "run", return_value=done) as ran:
            self.probe("mnt/data/x", run=export_settings.run_command)
        waits = {c.args[0][0]: c.kwargs["timeout"] for c in ran.call_args_list}
        self.assertEqual((waits["lsblk"], waits["stat"]), (10, 10))
        self.assertNotIn("sudo", waits)

    # --- synced folders, the cloud backup service and repos ---

    def test_a_copy_in_dropbox_is_synced(self):
        self.usual_pc()
        (self.home / ".dropbox").mkdir()
        box = self.home / "Dropbox"
        (self.home / "Dropbox old").mkdir()
        (box / "Backups").mkdir(parents=True)
        info = json.dumps({"personal": {"path": str(box)}, "business": {"path": "/gone"}})
        (self.home / ".dropbox/info.json").write_text(info, encoding="utf-8")
        found = self.probe("home/me/Dropbox/Backups/x", "home/me/Dropbox old/x")
        self.assertEqual([p["synced"] for p in found["copies"]], ["dropbox", None])
        folder = {"service": "dropbox", "path": str(box), "running": False}
        self.assertEqual(found["syncedFolders"], [folder])
        (self.root / "proc/123").mkdir()
        process = self.root / "proc/123/comm"
        process.write_bytes(b"dropbox-helper\n")
        self.assertEqual(self.probe()["syncedFolders"], [folder])
        process.write_bytes(b"dropbox\n")
        self.assertEqual(self.probe()["syncedFolders"], [{**folder, "running": True}])

    @unittest.skipIf(os.name != "posix", "needs a symbolic link")
    def test_a_copy_a_link_in_dropbox_leads_to_isnt_synced(self):
        # Dropbox keeps the link online, not what it leads to.
        self.usual_pc()
        (self.home / ".dropbox").mkdir()
        (self.home / "Dropbox").mkdir()
        info = json.dumps({"personal": {"path": str(self.home / "Dropbox")}})
        (self.home / ".dropbox/info.json").write_text(info, encoding="utf-8")
        (self.home / "Dropbox/out").symlink_to("../elsewhere")
        found = self.probe("home/me/Dropbox/out/x")
        self.assertIsNone(found["copies"][0]["synced"])

    def test_the_cloud_backup_service_is_the_one_the_options_name(self):
        for provider, service in (
            (None, None),
            ("auto", None),
            ("None", None),
            ("carbonite", "carbonite"),
            ("backblaze", "backblaze"),
        ):
            with self.subTest(provider=provider):
                self.options["backup"] = {"provider": provider}
                expected = service and {"service": service, "supported": False}
                self.assertEqual(self.probe()["cloudBackup"], expected)

    def test_finds_the_repos_under_the_dev_root_with_what_only_they_hold(self):
        dev = self.root / "dev"
        for name in ("app", "work/deep/tool", "node_modules/dep", "work/deep/er/still"):
            (dev / name / ".git").mkdir(parents=True)
        self.options = {"linux": {"devRoot": str(dev)}, "repoDepth": 2}
        said = {"remote": "origin\n", "status": " M a\n?? b\n", "log": "c1\n", "stash": ""}

        def run(args):
            if args[0] != "git":
                return self.run_tool(args)
            command = args[3]
            return (0, said[command]) if command in said else (1, "")

        repos = self.probe(run=run)["repos"]
        self.assertEqual([r["name"] for r in repos], ["app", "work/deep/tool"])
        self.assertEqual(
            repos[0],
            {
                "path": str(dev / "app"),
                "name": "app",
                "readable": True,
                "remotes": 1,
                "uncommitted": 2,
                "unpushed": 1,
                "stashes": 0,
            },
        )
        for failing in ("remote", "status", "log", "stash"):
            with self.subTest(failing=failing):
                slow = lambda args, failing=failing: (  # noqa: E731
                    (127, "") if failing in args else run(args)
                )
                self.assertFalse(self.probe(run=slow)["repos"][0]["readable"])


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
