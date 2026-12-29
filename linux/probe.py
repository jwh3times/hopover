"""probe.py: what Hopover reads of this Linux PC, the counterpart of lib/Probe.ps1: Back up's
suggested places to save (save_places, GET /api/destinations), and the system probe
(system_probe), the only way the Ready check (ready.py) reads the PC. Tests give the check a probe
of the same shape:

    drives          device (the kernel's name for it, which ties this probe's parts together and is
                    never saved: it can be another disk's after a restart), id (what an Option can
                    name it by, or None), name (its model and size), sizeBytes, system (it holds /,
                    /usr, /var, /home or the user's home folder), removable (a USB drive or a memory card),
                    volumes (label, folder, fileSystem, windows)
    systemKnown     whether every disk that holds the system was found
    copies          where each copy of the Backup is: path, kind (disk, network, memory, zfs,
                    unidentified), disks (the devices it is on), fileSystem, encrypted, synced (the
                    service that keeps its folder online, or None)
    syncedFolders   service (dropbox), path, running
    installerMedia  names of external drives that look like installer media
    cloudBackup     None, or service and supported (False: Hopover can read none on Linux)
    repos           path, name (below the dev root), readable, remotes, uncommitted, unpushed, stashes

It runs as the user and changes nothing. A tool that is missing, slow or prints something unknown
leaves its part empty, and then no copy counts as being on a known disk.

Standard library only, Python 3.10+.
"""

import contextlib
import errno
import json
import os
import platform
import re
import shutil
import socket
from collections import namedtuple
from pathlib import Path

import backup
import export_settings

# The folders desktops and people mount drives on. Restore looks for Backups on these too
# (hopover_server.py's mounted_drives), so Back up suggests no other.
DRIVE_FOLDERS = ("media/*", "media/*/*", "run/media/*/*", "mnt/*")

# A drive mounted on one of these is the system's, which a reinstall is likely to erase.
SYSTEM_FOLDERS = ("", "boot", "boot/efi", "efi", "home", "usr", "var")

# The folders whose disks a reinstall always wipes (docs/adr/0005-linux-wipes-whole-disks.md),
# beside the user's home folder.
# /boot and the EFI partition aren't among them: in a dual boot they can be on the Windows disk.
WIPED_FOLDERS = ("", "usr", "var", "home")

# The file systems of a network share, and of what is held in memory.
NETWORK = ("nfs", "nfs4", "cifs", "smb3", "fuse.sshfs")
MEMORY = ("tmpfs", "ramfs", "devtmpfs")

# The file systems that are on the one device they are mounted from. bcachefs and f2fs aren't: they
# can span disks, and the kernel's list of mounts gives only one of them a number.
ONE_DEVICE = ("ext2", "ext3", "ext4", "xfs", "jfs", "reiserfs", "vfat", "msdos", "exfat")
ONE_DEVICE += ("ntfs", "ntfs3", "fuseblk", "hfsplus", "udf", "iso9660", "squashfs", "erofs")

# The kernel's names for a disk of this PC's own. Others are served by something else, whose own
# disks lsblk doesn't show: a ZFS pool (zd0), a program (ublkb0) or another PC (nbd0, rbd0).
OWN_DISK = re.compile(r"(sd|hd|vd|xvd)[a-z]+|nvme\d+n\d+|mmcblk\d+")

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
    mount = mount_of(os.path.realpath(folder), read_mounts(mountinfo))
    return mount.device if mount else os.stat(folder).st_dev


# A mount: its own number and that of the mount it was made on, its device's (major:minor), where it
# is, and the file system with what it was mounted from and how.
Mount = namedtuple("Mount", "id on device folder file_system source options")


def read_mounts(mountinfo):
    """What is mounted, from the kernel's own list. Nothing when any of it can't be read, since a
    folder would then seem to be on the drive around it."""

    def name(text):
        # A space in a mount's name is written \040.
        return re.sub(r"\\([0-7]{3})", lambda m: chr(int(m.group(1), 8)), text)

    mounts = []
    try:
        with open(mountinfo, encoding="utf-8", errors="surrogateescape", newline="\n") as f:
            for line in f:
                fields = line.rstrip("\n").split(" ")
                kind, source, options = fields[fields.index("-") + 1 :][:3]
                own, on, device, _, folder = fields[:5]
                mounts.append(Mount(own, on, device, name(folder), kind, name(source), options))
    except (OSError, ValueError):
        return []
    return mounts


def mount_of(path, mounts):
    """The mount that holds `path`, found as the kernel follows a path: from the root, onto each
    mount made on the one it is in. A mount can hide others made before it on folders below its
    own, and one on the same folder. None when there is none."""
    ids = {m.id for m in mounts}
    above = [m for m in mounts if path == m.folder or path.startswith(m.folder.rstrip("/") + "/")]
    found, following = None, [m for m in above if m.on not in ids]
    while following:
        found = min(following, key=lambda m: len(m.folder))
        above.remove(found)
        following = [m for m in above if m.on == found.id]
    return found


def dropbox_folders(home):
    """Each Dropbox account's folder, from Dropbox's own info.json, as Get-DropboxFolders in
    lib/Common.ps1 reads it. A file that can't be read gives none."""
    info = backup.read_json(Path(home) / ".dropbox" / "info.json")
    accounts = info.values() if isinstance(info, dict) else []
    paths = [a.get("path") for a in accounts if isinstance(a, dict)]
    return [Path(p) for p in paths if p and isinstance(p, str)]


def drive_state(drive, marked, system_known):
    """The Ready check and Back up agree on which drives a reinstall wipes."""
    if drive["system"]:
        return "system"
    if not drive["id"]:
        return "no-id"
    if drive["id"].lower() in marked:
        return "marked"
    return "kept" if system_known or drive["removable"] else "may-hold-system"


def is_drive_folder(folder, root):
    """Is `folder` one that a drive is mounted on, by DRIVE_FOLDERS?"""
    if root not in folder.parents:
        return False
    rel = folder.relative_to(root)
    return any(len(rel.parts) == p.count("/") + 1 and rel.match(p) for p in DRIVE_FOLDERS)


def save_places(run, home, root="/", marked=()):
    """The places the page suggests saving a Backup, as Get-SavePlaces in lib/Probe.ps1 gives them:
    removable drives first, then each synced folder's Hopover Backups folder, then the other
    drives, each as { path, kind (removable, synced, drive), service, label, freeBytes, fileSystem,
    wiped }. A wiped place also has wipeReason: system, marked or unknown. Only the disk check
    runs here: no scan for repos or inspection of drive contents while the page waits."""
    root = Path(root)
    system = {root / f for f in SYSTEM_FOLDERS}
    found = {"removable": {}, "synced": {}, "drive": {}}

    def add(kind, path, on, label, service=None, reason=None):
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
            "wiped": bool(reason),
            **({"wipeReason": reason} if reason else {}),
        }

    mounts = read_mounts(root / "proc/self/mountinfo")
    drives, volumes = read_disks(run, root)
    holding, known = system_disks(root, home, mounts, volumes)
    disks = {d["device"]: {**d, "system": d["device"] in holding} for d in drives}
    for volume in volumes.values():
        paths = [root / m.lstrip("/") for m in volume.mounts if m and m.startswith("/")]
        folders = sorted(p for p in paths if is_drive_folder(p, root))
        if not folders or system.intersection(paths):
            continue
        folder = folders[0]
        path = "/" + folder.relative_to(root).as_posix()
        # lsblk repeats an LVM or RAID volume under each member. For btrfs only the kernel's
        # membership list shows them all.
        mount = mount_of(path, mounts)
        devices = volume.under
        if mount and mount.file_system == "btrfs":
            devices = place_of(path, mounts, volumes, root)["disks"]
        if not devices or not set(devices).issubset(disks):
            continue
        members = [disks[d] for d in devices]
        states = {drive_state(d, marked, known) for d in members}
        reason = next((s for s in ("system", "marked") if s in states), None)
        if not reason and states != {"kept"}:
            reason = "unknown"
        kind = "removable" if all(d["removable"] for d in members) else "drive"
        add(kind, folder, folder, volume.label, reason=reason)
    for folder in dropbox_folders(home):
        add("synced", folder / SYNCED_BACKUP_FOLDER, folder, folder.name, "dropbox")
    return [found[kind][p] for kind in found for p in sorted(found[kind])]


# lsblk's columns the system probe reads. NAME is what makes it nest a disk's volumes under it.
LSBLK = "NAME,KNAME,PATH,MAJ:MIN,TYPE,SIZE,MODEL,TRAN,PTUUID,UUID,FSTYPE,LABEL,MOUNTPOINTS"

# A block device and what it is on: `under` is each device at the bottom of it (a disk's name, or
# "memory" or "other" for what is no disk), and `encrypted` those it is encrypted on.
Volume = namedtuple("Volume", "name path under encrypted mounts label")


def read_disks(run, root):
    """This PC's disks (the probe's `drives`, less `system`), and every block device by its number,
    from lsblk. A volume over several disks (LVM, RAID) is in its tree once under each. Nothing at
    all when any of it can't be read: half a volume would seem to be the whole."""
    code, out = run(["lsblk", "--json", "--bytes", "--output", LSBLK])
    drives, volumes = [], {}

    def walk(row, bottom, encrypted, held):
        encrypted = encrypted or row["type"] == "crypt"
        v = volumes.setdefault(
            row["maj:min"],
            Volume(row["kname"], row["path"], set(), set(), row["mountpoints"] or [], row["label"]),
        )
        v.under.add(bottom)
        if encrypted:
            v.encrypted.add(bottom)
        folders = [m for m in row["mountpoints"] or [] if m and m.startswith("/")]
        if row["label"] or folders or row["fstype"] in ("BitLocker", "iso9660", "udf"):
            held.append(
                {
                    "label": row["label"],
                    "folder": folders[0] if folders else None,
                    "fileSystem": row["fstype"],
                }
            )
        for child in row.get("children") or []:
            walk(child, bottom, encrypted, held)

    try:
        if code:
            return [], {}
        for row in json.loads(out)["blockdevices"]:
            device, held = row["kname"], []
            disk = row["type"] == "disk" and OWN_DISK.fullmatch(device) and row["tran"] != "iscsi"
            other = "memory" if device.startswith(("zram", "ram")) else "other"
            walk(row, device if disk else other, False, held)
            size = int(row["size"] or 0)
            if disk and size:
                drives.append(drive(row, size, held, root))
    except (ValueError, TypeError, KeyError, AttributeError):
        return [], {}
    return drives, volumes


def drive(row, size, volumes, root):
    """One of the probe's drives, from lsblk's row for the disk."""
    device = row["kname"]
    card = False
    if device.startswith("mmcblk"):
        # A memory card says SD here, and a small laptop's soldered storage MMC.
        with contextlib.suppress(OSError):
            card = (root / "sys/block" / device / "device/type").read_text().strip() == "SD"
    usb = row["tran"] == "usb"
    kind = "USB drive" if usb else "Memory card" if card else "Drive"
    terabytes = size >= 999_500_000_000
    text = f"{size / 1e12:.1f} TB" if terabytes else f"{size / 1e9:.0f} GB"
    # The partition table's ID, or without a table the ID of what the whole disk holds. An old
    # table can have none, written as zeros.
    known = str(row["ptuuid"] or row["uuid"] or "").strip()
    return {
        "device": device,
        "id": known if known.strip("0-") else None,
        "name": f"{(row['model'] or '').strip() or kind}, {text}",
        "sizeBytes": size,
        "removable": usb or card,
        "volumes": volumes,
    }


def btrfs_members(source, volumes, root):
    """Every device of the btrfs volume mounted from `source`, from the kernel's own list: lsblk
    shows its mount on one of them only. None when they can't all be told."""
    names = {v.name: v for v in volumes.values()}
    first = next((v.name for v in volumes.values() if source in (v.path, f"/dev/{v.name}")), None)
    for folder in (root / "sys/fs/btrfs").glob("*/devices"):
        try:
            members = os.listdir(folder)
        except OSError:
            continue
        if first in members:
            return [names[m] for m in members] if names.keys() >= set(members) else None
    return None


def is_own_address(address):
    """Is this IP address one of this PC's? Only its own can be listened on, and asking sends
    nothing. One it can't ask about might be."""
    try:
        family, kind, _, _, at = socket.getaddrinfo(
            address, 0, type=socket.SOCK_STREAM, flags=socket.AI_NUMERICHOST
        )[0]
        with socket.socket(family, kind) as s:
            if family == socket.AF_INET6:
                # An IPv4 address can be written as an IPv6 one.
                s.setsockopt(socket.IPPROTO_IPV6, socket.IPV6_V6ONLY, 0)
            s.bind(at)
    except OSError as e:
        return e.errno not in (errno.EADDRNOTAVAIL, errno.EAFNOSUPPORT)
    return True


def addresses_of(name):
    """The IP addresses a PC's name leads to, or none when it can't be looked up."""
    try:
        return [at[0] for *_, at in socket.getaddrinfo(name, None, type=socket.SOCK_STREAM)]
    except (OSError, UnicodeError):
        return []


def is_on_another_pc(mount):
    """Is a network share, mounted from nas:/export, //nas/share or me@nas:/folder, on another PC?
    What this PC serves itself is on its own disks."""
    host = re.match(r"//([^/\\]+)|(?:[^@/]*@)?(\[[^\]]+\]|[^:/]+):", mount.source)
    if not host:
        return False
    name = (host.group(1) or host.group(2)).strip("[]").lower()
    # The kernel says which address an NFS or SMB share's name led to.
    addresses = re.findall(r"(?:^|,)addr=([^,]+)", mount.options)
    if re.fullmatch(r"[\d.]+|.*:.*", name):
        addresses.append(name)
    elif name.split(".")[0] in ("localhost", platform.node().split(".")[0].lower()):
        return False
    # It says none for an SSHFS share. A name only the user's SSH settings know could be this PC's.
    addresses = addresses or addresses_of(name)
    return bool(addresses) and not any(map(is_own_address, addresses))


def place_of(path, mounts, volumes, root):
    """Where `path` is: the kind, disks, fileSystem and encrypted of the probe's `copies`."""
    mount = mount_of(path, mounts)
    kind, on, fs = "unidentified", [], mount.file_system if mount else ""
    if fs in NETWORK:
        kind = "network" if is_on_another_pc(mount) else "unidentified"
    elif fs in MEMORY:
        kind = "memory"
    elif fs == "zfs":
        kind = "zfs"
    elif fs == "btrfs":
        on = btrfs_members(mount.source, volumes, root) or []
    elif fs in ONE_DEVICE and mount.device in volumes:
        on = [volumes[mount.device]]
    under = set().union(*(v.under for v in on))
    if under == {"memory"}:
        kind = "memory"
    elif under and not under & {"memory", "other"}:
        kind = "disk"
    return {
        "kind": kind,
        "disks": sorted(under) if kind == "disk" else [],
        "fileSystem": fs,
        "encrypted": any(v.encrypted for v in on),
    }


def dropbox_running(root):
    """Look only for this user's Dropbox process. It can exit while we look."""
    proc = root / "proc"
    with contextlib.suppress(OSError):
        user = (proc / "self").stat().st_uid
        for process in proc.glob("[0-9]*"):
            with contextlib.suppress(OSError):
                if (
                    process.stat().st_uid == user
                    and (process / "comm").read_bytes() == b"dropbox\n"
                ):
                    return True
    return False


# Get-ProbeInstallerMedia's files and folders in lib/Probe.ps1.
INSTALLER_FILES = (
    "sources/install.wim",
    "sources/install.esd",
    "sources/install.swm",
    ".disk/info",
    "casper",
    "live",
    "LiveOS",
    "arch/boot",
)


def inspect_volumes(drives, root, run):
    """Mark volumes with signs of Windows and find installer sticks without mounting anything.
    A written ISO or the ESD-USB label Windows setup uses can show even without a mount."""
    installers = []
    for d in drives:
        installer = False
        for v in d["volumes"]:
            fs, label = v["fileSystem"], (v["label"] or "").casefold()
            # A shared NTFS data partition alone doesn't mean this PC has Windows.
            windows = fs == "BitLocker" or (fs == "ntfs" and label == "windows")
            if d["removable"] and (fs in ("iso9660", "udf") or label == "esd-usb"):
                installer = True
            if v["folder"] and (fs == "ntfs" or d["removable"]):
                folder = root / v["folder"].lstrip("/")
                # Ask once, with stat's timeout. It prints the names found even when others
                # are absent and its exit code is nonzero.
                names = list(INSTALLER_FILES) if d["removable"] else []
                if fs == "ntfs":
                    names.append("Windows/System32")
                paths = [str(folder / name) for name in names]
                _, out = run(["stat", "-c", "%n", "--", *paths])
                found = set(out.splitlines())
                windows |= str(folder / "Windows/System32") in found
                installer |= any(str(folder / name) in found for name in INSTALLER_FILES)
            v["windows"] = windows
        if installer:
            installers.append(d["name"])
    return installers


def cloud_backup(options):
    """The cloud backup service the Options name (backup.provider). Hopover can read none's status
    on Linux, so it finds none by itself."""
    section = options.get("backup")
    provider = str((section.get("provider") if isinstance(section, dict) else None) or "auto")
    if provider.lower() in ("auto", "none"):
        return None
    return {"service": provider, "supported": False}


def repos_of(run, options):
    """The repos under the Linux dev root (linux.devRoot, repoDepth), as Get-ProbeRepos in
    lib/Probe.ps1 finds them, each with what its remotes don't hold."""
    capture = export_settings.capture_options(options=options)
    found = []
    for top in sorted(export_settings.children(capture.dev_root)):
        if not top.is_dir() or top.name in export_settings.SKIP_DIRS:
            continue
        for r in export_settings.find_repos(top, capture.repo_depth):
            state = export_settings.repo_state(run, r)
            found.append(
                {
                    "path": str(r),
                    "name": r.relative_to(capture.dev_root).as_posix(),
                    "readable": state["readable"],
                    "remotes": len(state["remotes"]),
                    **{k: state[k] for k in ("uncommitted", "unpushed", "stashes")},
                }
            )
    return found


def real_path(path, root):
    """Where a path leads, as the kernel names it."""
    inside = Path(os.path.realpath(path)).relative_to(os.path.realpath(root)).as_posix()
    return "/" if inside == "." else "/" + inside


def system_disks(root, home, mounts, volumes):
    """Which disks hold the system, and whether all were identified."""
    folders = [root / f for f in WIPED_FOLDERS] + [home]
    system = [place_of(real_path(f, root), mounts, volumes, root) for f in folders]
    holding = {d for p in system for d in p["disks"]}
    # The others need no disk when they are held in memory or on another PC.
    known = system[0]["kind"] == "disk" and all(
        p["kind"] in ("disk", "memory", "network") for p in system
    )
    return holding, known


def system_probe(run, home, options, copies, root="/"):
    """What the Ready check needs to know about this PC, and where each of the `copies` of a
    Backup is, in the shape above."""
    root = Path(root)

    # The copies first: opening its folder is what mounts a drive that mounts itself. stat asks,
    # since it can be given up on: a share whose PC is off holds up whatever asks about it.
    for c in copies:
        if run(["stat", "--", str(c)])[0] == 127:
            raise TimeoutError(f"{c} didn't answer. Is its drive or network share still there?")
    copies = [(str(c), real_path(c, root)) for c in copies]
    synced = [(str(f), real_path(f, root)) for f in dropbox_folders(home) if f.is_dir()]
    mounts = read_mounts(root / "proc/self/mountinfo")
    drives, volumes = read_disks(run, root)
    installers = inspect_volumes(drives, root, run)
    running = bool(synced) and dropbox_running(root)

    holding, known = system_disks(root, home, mounts, volumes)

    def service(path):
        inside = any(path.startswith(folder + "/") for _, folder in synced)
        return "dropbox" if inside else None

    return {
        "drives": [{**d, "system": d["device"] in holding} for d in drives],
        "systemKnown": known,
        "copies": [
            {"path": given, **place_of(path, mounts, volumes, root), "synced": service(path)}
            for given, path in copies
        ],
        "syncedFolders": [
            {"service": "dropbox", "path": path, "running": running} for path, _ in synced
        ],
        "installerMedia": installers,
        "cloudBackup": cloud_backup(options),
        "repos": repos_of(run, options),
    }
