"""probe.py: what Hopover reads of this Linux PC's drives and synced folders, the counterpart of
lib/Probe.ps1. So far that is what Back up's suggested places to save need (GET
/api/destinations); Check I'm ready isn't on Linux yet.

Standard library only, Python 3.10+.
"""

import contextlib
import json
import os
import re
import shutil
from pathlib import Path

import backup

# The folders desktops and people mount drives on. Restore looks for Backups on these too
# (hopover_server.py's mounted_drives), so Back up suggests no other.
DRIVE_FOLDERS = ("media/*", "media/*/*", "run/media/*/*", "mnt/*")

# A drive mounted on one of these is the system's, which a reinstall is likely to erase.
SYSTEM_FOLDERS = ("", "boot", "boot/efi", "efi", "home", "usr", "var")

# The folder a Backup goes in, inside a synced folder: $SyncedBackupFolder in lib/Common.ps1.
SYNCED_BACKUP_FOLDER = "Hopover Backups"


def file_system(folder, run):
    """The file system `folder` is on, "FAT32" named as Windows names it; "" when it can't be
    read. stat calls every FAT "msdos"."""
    _, out = run(["stat", "-f", "-c", "%T", "--", str(folder)])
    kind = out.strip()
    return "FAT32" if kind == "msdos" else kind


def drive_of(folder, mountinfo="/proc/self/mountinfo"):
    """What tells the drive `folder` is on from another: the device of the file system mounted
    there. A folder's own st_dev won't do: each btrfs subvolume has one, and they share a drive's
    free space."""
    path = os.path.realpath(folder)
    drive, longest = None, 0
    with (
        contextlib.suppress(OSError),
        open(mountinfo, encoding="utf-8", errors="surrogateescape") as f,
    ):
        for fields in map(str.split, f):
            # A space in a mount's name is written \040.
            at = re.sub(r"\\([0-7]{3})", lambda m: chr(int(m.group(1), 8)), fields[4])
            inside = path == at or path.startswith(at.rstrip("/") + "/")
            if inside and len(at) >= longest:
                drive, longest = fields[2], len(at)
    return drive or os.stat(folder).st_dev


def dropbox_folders(home):
    """Each Dropbox account's folder, from Dropbox's own info.json, as Get-DropboxFolders in
    lib/Common.ps1 reads it. A file that can't be read gives none."""
    info = backup.read_json(Path(home) / ".dropbox" / "info.json")
    accounts = info.values() if isinstance(info, dict) else []
    paths = [a.get("path") for a in accounts if isinstance(a, dict)]
    return [Path(p) for p in paths if p and isinstance(p, str)]


def mounted_volumes(run):
    """Each mounted file system on a disk of this PC, from lsblk: (the folders it's mounted on, its
    label, is it on a removable disk). Network drives aren't disks, so they aren't here."""
    _, out = run(["lsblk", "--json", "--output", "LABEL,MOUNTPOINTS,HOTPLUG,RM"])
    try:
        rows = json.loads(out)["blockdevices"] or []
    except (ValueError, TypeError, KeyError):
        return []
    volumes = []

    def walk(rows, removable):
        for r in rows:
            # A partition, or an encrypted volume opened on one, is as removable as its disk.
            on_removable = bool(removable or r.get("hotplug") or r.get("rm"))
            mounts = [m for m in r.get("mountpoints") or [] if m]
            if mounts:
                volumes.append((mounts, r.get("label"), on_removable))
            walk(r.get("children") or [], on_removable)

    walk(rows, False)
    return volumes


def is_drive_folder(folder, root):
    """Is `folder` one that a drive is mounted on, by DRIVE_FOLDERS?"""
    if root not in folder.parents:
        return False
    rel = folder.relative_to(root)
    return any(len(rel.parts) == p.count("/") + 1 and rel.match(p) for p in DRIVE_FOLDERS)


def save_places(run, home, root="/"):
    """The places the page suggests saving a Backup, as Get-SavePlaces in lib/Probe.ps1 gives them:
    removable drives first, then each synced folder's Hopover Backups folder, then the other
    drives, each as { path, kind (removable, synced, drive), service, label, freeBytes, fileSystem,
    wiped }. A drive is one mounted on one of DRIVE_FOLDERS that you can write to and that isn't
    the system's, nor a disc. Of the synced folders it knows Dropbox's, whose client runs on Linux.
    Nothing says yet which drives you'll wipe, so `wiped` is always False."""
    root = Path(root)
    system = {root / f for f in SYSTEM_FOLDERS}
    found = {"removable": {}, "synced": {}, "drive": {}}

    def add(kind, path, on, label, service=None):
        """A place saved in at `path`, on the drive that the folder `on` is on, when `on` is there
        and takes new files."""
        fs = file_system(on, run)
        # "" is a drive that's gone, or doesn't answer: don't wait for it again.
        if fs in ("", "isofs", "udf") or not os.access(on, os.W_OK | os.X_OK):
            return
        try:
            free = shutil.disk_usage(on).free
        except OSError:
            return
        found[kind][str(path)] = {
            "path": str(path),
            "kind": kind,
            "service": service,
            "label": label or None,
            "freeBytes": free,
            "fileSystem": fs,
            "wiped": False,
        }

    for mounts, label, removable in mounted_volumes(run):
        folders = sorted(Path(m) for m in mounts if is_drive_folder(Path(m), root))
        if folders and not system.intersection(map(Path, mounts)):
            add("removable" if removable else "drive", folders[0], folders[0], label)
    for folder in dropbox_folders(home):
        add("synced", folder / SYNCED_BACKUP_FOLDER, folder, folder.name, "dropbox")
    return [found[kind][p] for kind in found for p in sorted(found[kind])]
