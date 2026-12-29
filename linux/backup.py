"""
backup.py: the Backup module on Linux (docs/adr/0002-one-encrypted-backup-file.md), the Python
twin of lib/Backup.ps1. It finds, tests, unpacks and makes Backups. Standard library only, Python
3.10+, like restore_linux.py, which uses it.

7-Zip is the distro's: the 7zip package's 7z (7zz on Ubuntu 22.04 and Debian 12), or p7zip's 7za.
The password always goes in on standard input, never on 7-Zip's command line.

    python3 linux/backup.py find <folder>...          # list the Backups under these folders
    python3 linux/backup.py test <Backup>             # password on standard input, or typed
    python3 linux/backup.py unpack <Backup> [--restore-root <folder>]
    python3 linux/backup.py make <staging> --destination <folder> --name <name>
        [--no-encryption] [--no-passwords-and-keys]   # password on standard input, or typed
"""

import argparse
import contextlib
import getpass
import hashlib
import io
import json
import os
import platform
import re
import shutil
import subprocess
import sys
import zipfile
from collections import namedtuple
from datetime import datetime, timezone
from pathlib import Path

# The suffix every Backup's file name ends with (split Backups add .001, .002, ...).
SUFFIX = ".hopover.7z"
# A Backup's file, or one piece of it.
BACKUP_FILE = re.compile(re.escape(SUFFIX) + r"(\.\d{3})?$", re.I)

# The hopover.json format this Hopover can restore, the newest first. Every older one stays
# readable; raise this only with a reader for the new format. lib/Backup.ps1 has the same number.
FORMAT_VERSION = 1

# 7-Zip's command, in the order they're looked for: the 7zip package's 7z, its 7zz on Ubuntu 22.04
# and Debian 12, then p7zip's 7za (Fedora 41 and 42 have no 7zip package).
SEVEN_ZIP_COMMANDS = ("7z", "7zz", "7za")

# The repository root: the tool's own files, beside the linux folder.
TOOL_ROOT = Path(__file__).resolve().parent.parent

# The file in an unpacked copy that says which Backup it is and whether unpacking finished.
MARKER = ".hopover-unpacked.json"

Found = namedtuple("Found", "name path size split modified")
Tested = namedtuple("Tested", "result message")
Checked = namedtuple("Checked", "result manifest raw message")
Unpacked = namedtuple("Unpacked", "folder manifest reused")
# A 7-Zip run: its exit code, everything it printed as text (standard output, then standard
# error), and its standard output as bytes (a file it streamed with -so). The names follow
# Invoke-SevenZip's ExitCode, Output and Stdout.
Run = namedtuple("Run", "code output stdout")


class BackupError(Exception):
    """A Backup that can't be opened or unpacked, said in plain words."""


def find_seven_zip():
    """The path of the 7-Zip command installed here, or None."""
    for name in SEVEN_ZIP_COMMANDS:
        path = shutil.which(name)
        if path:
            return path
    return None


def read_password(prompt="Password"):
    """A Backup's password: one line from standard input when a program pipes it in, else typed
    once. Windows PowerShell 5.1 on a UTF-8 console puts a BOM in front of what it pipes: it isn't
    part of the password. None for an empty line."""
    if sys.stdin is None:
        return None
    if not sys.stdin.isatty():
        line = sys.stdin.buffer.readline().decode("utf-8", "replace")
        text = line.rstrip("\r\n").lstrip("\ufeff")
        return text or None
    return getpass.getpass(f"{prompt}: ") or None


def run_seven_zip(seven_zip, args, password=None, cwd=None, times=1):
    """Runs 7-Zip with the password, if any, as one UTF-8 line on its standard input, `times`
    times: never on its command line, where other programs could read it. With no password,
    standard input is closed at once, so a prompt for one ends the run instead of waiting.

    7-Zip runs in a session of its own, with no terminal: p7zip reads a password from the terminal
    when there is one, and would wait there instead of reading standard input. It runs in a UTF-8
    locale too: p7zip in the C locale reads a non-ASCII password as other letters, which open
    nothing made on Windows. `seven_zip` is a path, or a command as a list (for tests)."""
    cmd = [*seven_zip, *args] if isinstance(seven_zip, (list, tuple)) else [str(seven_zip), *args]
    data = ((password + "\n") * times).encode("utf-8") if password else b""
    env = dict(os.environ, LC_ALL="C.UTF-8")
    proc = subprocess.Popen(
        cmd,
        stdin=subprocess.PIPE,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        cwd=cwd,
        env=env,
        start_new_session=True,
    )
    try:
        out, err = proc.communicate(data)
    except BaseException:
        # Stopped part-way (Ctrl+C, an error): don't leave 7-Zip writing on its own.
        proc.kill()
        proc.wait()
        raise
    text = out.decode("utf-8", "replace") + err.decode("utf-8", "replace")
    return Run(proc.returncode, text, out)


def seven_zip_result(run, password):
    """What a 7-Zip run on a Backup came to: ok, wrong-password, password-needed or damaged.
    With no password, 7-Zip says "Break signaled" (its prompt read nothing) and p7zip says
    "Wrong password"."""
    if run.code == 0:
        return "ok"
    if "Wrong password" in run.output:
        return "wrong-password" if password else "password-needed"
    if "Break signaled" in run.output or "Enter password" in run.output:
        return "password-needed"
    return "damaged"


def seven_zip_words(run, last=0):
    """7-Zip's own words about a run, for a message: its error lines, or with `last` its final
    lines."""
    lines = [x.strip() for x in run.output.strip().splitlines() if x.strip()]
    pick = lines[-last:] if last else [x for x in lines if "error" in x.lower()][:3]
    return " ".join(pick)


def need_seven_zip(seven_zip):
    seven_zip = seven_zip or find_seven_zip()
    if not seven_zip:
        raise BackupError(
            "No 7-Zip here (7z, 7zz or 7za): install the distro's 7zip package "
            "(p7zip on Fedora 41 and 42), or run linux/restore-linux.sh, which installs it."
        )
    return seven_zip


def test_backup(path, password=None, seven_zip=None):
    """Opens a Backup and checks every file in it. Result: ok, wrong-password, password-needed,
    missing, or damaged (with 7-Zip's words in the message)."""
    if not Path(path).is_file():
        return Tested("missing", f"No file at {path}")
    run = run_seven_zip(need_seven_zip(seven_zip), ["t", "-sccUTF-8", "-bd", str(path)], password)
    return Tested(seven_zip_result(run, password), seven_zip_words(run, last=3))


# Keep unittest from taking the module's test_backup for a test when a test imports it by name.
test_backup.__test__ = False


def read_manifest(path, password=None, seven_zip=None):
    """Reads a Backup's hopover.json without unpacking anything (7-Zip streams it to standard
    output). Result: ok (with the manifest and raw, its exact bytes), wrong-password,
    password-needed, missing, damaged, or newer when a newer Hopover made it; the message says it
    in plain words."""
    name = backup_name(path)
    if not Path(path).is_file():
        return Checked("missing", None, None, f"There is no Backup at {path}.")
    run = run_seven_zip(
        need_seven_zip(seven_zip),
        ["e", "-so", "-sccUTF-8", "-bd", str(path), "hopover.json"],
        password,
    )
    result = seven_zip_result(run, password)
    manifest = None
    if result == "ok":
        try:
            manifest = json.loads(run.stdout.decode("utf-8-sig"))
        except ValueError:
            manifest = None
        version = format_version(manifest)
        if version is None:
            result = "damaged"
        elif version > FORMAT_VERSION:
            result = "newer"
    message = {
        "ok": f"{name} opens.",
        "wrong-password": f'That password doesn\'t open the Backup "{name}".',
        "password-needed": f'The Backup "{name}" is encrypted: it needs its password.',
        "newer": "This Backup was made by a newer Hopover; download the latest.",
    }.get(result) or f"{path} isn't a Backup Hopover can open: {seven_zip_words(run, last=2)}"
    return Checked(result, manifest, run.stdout, message)


def open_manifest(path, ask=read_password, seven_zip=None):
    """read_manifest, asking for the password (ask(prompt) returns it) only when the Backup is
    encrypted. Returns the result and the password given, if any."""
    password = None
    checked = read_manifest(path, None, seven_zip)
    if checked.result == "password-needed":
        password = ask(f"Password for {backup_name(path)}")
        checked = read_manifest(path, password, seven_zip)
    return checked, password


def format_version(manifest):
    """A hopover.json's formatVersion as a whole number, or None when it has none. Read the way
    lib/Backup.ps1 reads it: a number, or a string of digits."""
    v = manifest.get("formatVersion") if isinstance(manifest, dict) else None
    if isinstance(v, bool):
        return None
    if isinstance(v, int):
        return v
    if isinstance(v, str) and v.strip().isdigit():
        return int(v.strip())
    return None


def restore_root():
    """Where Backups are unpacked on Linux: $XDG_DATA_HOME/hopover/restore (~/.local/share)."""
    base = os.environ.get("XDG_DATA_HOME") or os.path.join(
        os.path.expanduser("~"), ".local", "share"
    )
    return Path(base) / "hopover" / "restore"


def unpack_folder(path, root=None):
    """Where a Backup is (or would be) unpacked: <restore root>/<its name>."""
    return Path(root or restore_root()) / backup_name(path)


def backup_identity(raw):
    """Which Backup a hopover.json belongs to: the SHA-256 of its exact bytes, as lib/Backup.ps1
    writes it in the marker."""
    return hashlib.sha256(raw).hexdigest().upper()


def read_marker(folder):
    try:
        with open(Path(folder) / MARKER, encoding="utf-8-sig") as f:
            m = json.load(f)
        return m if isinstance(m, dict) else None
    except (OSError, ValueError):
        return None


def write_marker(folder, marker):
    with open(Path(folder) / MARKER, "w", encoding="utf-8", newline="\n") as f:
        json.dump(marker, f, indent=2)


def unpacked_backup(path, checked, root=None):
    """The complete unpacked copy of this Backup, if an earlier run left one; None otherwise.
    `checked` is read_manifest's ok result for it. Unpacks nothing."""
    folder = unpack_folder(path, root)
    m = read_marker(folder)
    if m and m.get("complete") and m.get("backup") == backup_identity(checked.raw):
        return str(folder)
    return None


def expand_backup(path, password=None, root=None, checked=None, seven_zip=None):
    """Unpacks a Backup into <restore root>/<its name>, for the restore to run against. Refuses a
    wrong password or a newer Backup before unpacking anything. A rerun for the same Backup reuses
    the complete copy (reused). A different Backup with the same name, or a copy an earlier run
    left half-done, is unpacked again. Only a folder carrying Hopover's marker is ever replaced:
    the marker is written before unpacking starts and marked complete when it ends. The copy holds
    the Backup's files unencrypted, so only this user can read it. `checked` passes in a
    read_manifest result the caller already has, so hopover.json isn't read twice."""
    seven_zip = need_seven_zip(seven_zip)
    if checked is None:
        checked = read_manifest(path, password, seven_zip)
    if checked.result != "ok":
        raise BackupError(checked.message)

    folder = unpack_folder(path, root)
    if unpacked_backup(path, checked, root):
        return Unpacked(str(folder), checked.manifest, True)
    if folder.exists():
        if not (folder / MARKER).exists():
            raise BackupError(
                f"{folder} is in the way and wasn't unpacked by Hopover; move it, then try again."
            )
        shutil.rmtree(folder)
    folder.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    folder.mkdir(mode=0o700)
    marker = {
        "backup": backup_identity(checked.raw),
        "from": str(path),
        "complete": False,
        "unpacked": None,
    }
    write_marker(folder, marker)
    done = False
    try:
        run = run_seven_zip(
            seven_zip, ["x", "-y", "-sccUTF-8", "-bd", f"-o{folder}", str(path)], password
        )
        if run.code != 0:
            raise BackupError(
                f"7-Zip couldn't unpack the Backup (exit {run.code}): {seven_zip_words(run)}"
            )
        marker["complete"] = True
        marker["unpacked"] = datetime.now(timezone.utc).isoformat()
        write_marker(folder, marker)
        done = True
    finally:
        # Failed or stopped part-way: a half copy is no use, and it holds unencrypted files.
        if not done:
            shutil.rmtree(folder, ignore_errors=True)
    return Unpacked(str(folder), checked.manifest, False)


Made = namedtuple("Made", "path files encrypted left_out")

# Extras items that hold passwords and keys, the same as $SecretExtras in lib/Backup.ps1: only an
# encrypted Backup that includes passwords and keys carries them, with its secrets part.
SECRET_EXTRAS = ("dev-local-files", "app-ssh", "wifi")


def backup_name_taken(folder, name):
    """Let the destination resolve case, even for a lone later piece. Keep this separate
    from backup_files, whose results a failed or stopped Back up deletes."""
    folder = Path(folder)
    if not folder.is_dir():
        return False
    archive = name + SUFFIX
    if (folder / archive).is_file():
        return True
    for entry in folder.iterdir():
        match = BACKUP_FILE.search(entry.name)
        if match and match[1] and (folder / (archive + match[1])).is_file():
            return True
    return False


def backup_files(folder, name):
    """The files of the Backup called `name` in `folder`: <name>.hopover.7z, or its pieces .001,
    .002, ..., in order."""
    folder = Path(folder)
    if not folder.is_dir():
        return []
    whole = folder / (name + SUFFIX)
    return ([whole] if whole.is_file() else []) + pieces(folder, whole.name)


def read_json(path):
    try:
        return json.loads(Path(path).read_text(encoding="utf-8-sig"))
    except (OSError, ValueError):
        return None


def write_json(path, value):
    """JSON as both modules write it: UTF-8 with no BOM, non-ASCII letters as they are."""
    text = json.dumps(value, indent=2, ensure_ascii=False)
    Path(path).write_text(text, encoding="utf-8", newline="\n")


def extras_manifest(source):
    """The staging tree's extras/manifest.json, and its items (none when it has no manifest)."""
    manifest = read_json(Path(source) / "extras" / "manifest.json")
    if not isinstance(manifest, dict):
        return None, []
    return manifest, [i for i in manifest.get("Items") or [] if isinstance(i, dict)]


def item_name(item):
    """An extras item's name for comparing, whatever its case, as PowerShell compares names."""
    return str(item.get("Name") or "").lower()


def is_secret_item(item):
    return item_name(item) in SECRET_EXTRAS


def remove_secrets(source):
    """Keeps a Backup free of passwords and keys: deletes the staging tree's secrets part and the
    secret extras items' archives, and drops those items from its manifest. Returns the names left
    out: the items', and "secrets" for the part."""
    source = Path(source)
    left_out = []
    manifest, items = extras_manifest(source)
    secret = [i for i in items if is_secret_item(i)]
    for i in secret:
        if i.get("File"):
            archive = source / "extras" / i["File"]
            try:
                archive.unlink(missing_ok=True)
            except OSError as e:
                raise BackupError(
                    f"Couldn't remove {archive}, which holds passwords and keys. Nothing was "
                    f"backed up. ({e.strerror})"
                ) from e
    if secret:
        manifest["Items"] = [i for i in items if not is_secret_item(i)]
        write_json(source / "extras" / "manifest.json", manifest)
        left_out += [i["Name"] for i in secret]
    part = source / "secrets"
    if part.exists():
        held = any(p.is_file() for p in part.rglob("*"))
        shutil.rmtree(part, ignore_errors=True)
        # A Backup that can't be made without them is better than one that leaks them.
        if part.exists():
            raise BackupError(
                f"Couldn't remove {part}, which holds passwords and keys. Nothing was backed up."
            )
        if held:
            left_out.append("secrets")
    return left_out


# carries_keys and keys_included name true-or-false flags, not passwords: CodeQL takes any value
# named for a password or a secret to be one, and would call writing the flag to hopover.json
# storing a password in clear text.
def carries_keys(source):
    """True when the staging tree holds any passwords and keys: a secret extras item or a secrets
    part."""
    _, items = extras_manifest(source)
    if [i for i in items if is_secret_item(i) and i.get("File")]:
        return True
    return any(p.is_file() for p in (Path(source) / "secrets").rglob("*"))


def hopover_version(root=TOOL_ROOT):
    """The version of Hopover running, in the form a tag has (v0.2.6), found as
    Get-HopoverVersion in lib/Backup.ps1 finds it: lib/version.txt, which the release zip's
    `git archive` stamps with the tag; in a clone, `git describe`; else the VERSION file."""
    root = Path(root)
    try:
        stamped = (root / "lib" / "version.txt").read_text(encoding="utf-8-sig").strip()
    except OSError:
        stamped = ""
    if stamped and not stamped.startswith("$Format:"):
        return stamped
    if (root / ".git").exists():
        try:
            r = subprocess.run(
                ["git", "-C", str(root), "describe", "--tags", "--always"],
                capture_output=True,
                text=True,
                timeout=30,
            )
            if r.returncode == 0 and r.stdout.strip():
                return r.stdout.strip()
        except (OSError, subprocess.SubprocessError):
            pass
    try:
        return (root / "VERSION").read_text(encoding="utf-8").strip()
    except OSError:
        return "unknown"


def backup_groups(source, apps):
    """The groups (GLOSSARY.md) a staging tree holds, as far as its contents show them, by the
    rule of Get-BackupGroups in lib/Backup.ps1."""
    settings = Path(source) / "data" / "settings"
    groups = []
    _, items = extras_manifest(source)
    if apps:
        groups.append("apps")
    # Your files: a folder the Back up archived (a synced one left out has no archive).
    if any(
        item_name(i).startswith("files-") and i.get("Status") in ("ok", "PARTIAL") for i in items
    ):
        groups.append("your-files")
    if any((settings / d).exists() for d in ("windows", "vscode", "terminal")):
        groups.append("settings")
    dev = any((settings / d).exists() for d in ("dev/repos.json", "claude", "codex"))
    dev_extras = [
        i for i in items if item_name(i).startswith("dev-") or item_name(i) == "docker-volumes"
    ]
    if dev or dev_extras:
        groups.append("developer-tools")
    return groups


def write_manifest(source, encrypted, keys_included, captured, apps):
    """hopover.json, at the root of every Backup: what it is and what it holds, with the fields
    Write-BackupManifest in lib/Backup.ps1 writes, in their order."""
    now = datetime.now(timezone.utc)
    manifest = {
        "formatVersion": FORMAT_VERSION,
        "hopoverVersion": hopover_version(),
        # .NET's round-trip format, as Windows writes it: seven digits of fractions, then Z.
        "created": f"{now:%Y-%m-%dT%H:%M:%S}.{now.microsecond:06d}0Z",
        "sourceOs": "linux",
        "computerName": platform.node().split(".")[0],
        "encrypted": encrypted,
        "includesPasswordsAndKeys": keys_included,
        "captured": list(captured),
        "groups": backup_groups(source, apps),
        "apps": list(apps),
    }
    write_json(Path(source) / "hopover.json", manifest)


def auto_split_bytes(file_systems, split_mb=0):
    """The size of each piece of a Backup saved on drives of these file systems, as
    Get-AutoSplitBytes in lib/Backup.ps1 works it out: `split_mb` when given, else 4000 MB when any
    is FAT32 (no file there can pass 4 GB), else 0, for one whole file."""
    if split_mb > 0:
        return split_mb * 2**20
    return 4000 * 2**20 if "FAT32" in file_systems else 0


def make_backup(
    source,
    destination,
    name,
    password=None,
    encrypt=True,
    passwords_and_keys=True,
    split_bytes=0,
    captured=(),
    apps=(),
    seven_zip=None,
):
    """Makes <destination>/<name>.hopover.7z from everything in the staging folder `source`, as
    New-Backup in lib/Backup.ps1 does. With a password the archive is AES-256 and its file names
    are encrypted too (-mhe=on); `encrypt=False` makes an unprotected one. An unprotected Backup
    never holds passwords and keys, and `passwords_and_keys=False` leaves them out of an encrypted
    one too (`left_out` names what was left out). `split_bytes` > 0 writes pieces of that size
    (.001, .002, ...). Refuses to touch a Backup of that name that already exists, and removes its
    own pieces when it fails."""
    if encrypt and not password:
        raise BackupError("A Backup needs a password, or encrypt=False to make an unprotected one.")
    if password and ("\n" in password or "\r" in password):
        raise BackupError("A password cannot contain a line break.")
    seven_zip = need_seven_zip(seven_zip)
    # 7-Zip runs in the staging folder: a relative destination would land inside it.
    destination = Path(os.path.abspath(destination))
    archive = destination / (name + SUFFIX)
    if backup_name_taken(destination, name):
        raise BackupError(
            f'There is already a Backup called "{name}" in {destination}. Choose another name.'
        )
    left_out = remove_secrets(source) if not encrypt or not passwords_and_keys else []
    write_manifest(source, encrypt, encrypt and carries_keys(source), captured, apps)
    args = ["a", "-t7z", "-sccUTF-8", "-bd", "-y"]
    if encrypt:
        args += ["-p", "-mhe=on"]
    if split_bytes > 0:
        args.append(f"-v{split_bytes}b")
    args += [str(archive), "*"]
    done = False
    try:
        # p7zip 16.02 asks for the password again to verify it; 7-Zip reads it once.
        run = run_seven_zip(seven_zip, args, password if encrypt else None, cwd=source, times=2)
        if run.code != 0:
            # Exit 1 is 7-Zip's "some files couldn't be read": a Backup missing files isn't one to
            # trust.
            raise BackupError(
                f"7-Zip couldn't make the Backup (exit {run.code}): {seven_zip_words(run)}"
            )
        done = True
    finally:
        if not done:
            for p in backup_files(destination, name):
                p.unlink(missing_ok=True)
    first = f"{archive}.001" if split_bytes > 0 else str(archive)
    files = [str(p) for p in backup_files(destination, name)]
    return Made(first, files, encrypt, left_out)


def save_folder_ready(folder):
    """Can a Backup be saved in `folder`: it is there, or the folder it would go in is, and takes
    new folders. A USB drive's folder goes when it's unplugged, and the one above is root's, so
    its place on this PC's own disk is never made instead."""
    folder = Path(folder)
    if folder.is_dir():
        return True
    parent = folder.parent
    return not os.path.lexists(folder) and parent.is_dir() and os.access(parent, os.W_OK | os.X_OK)


def same_folder(a, b):
    """Are these one folder, whatever path each is given by? Either may not be there yet."""
    with contextlib.suppress(OSError):
        return os.path.samefile(a, b)
    return os.path.realpath(a) == os.path.realpath(b)


# How much of a copy is written before it is pushed out to the drive: a slow stick then never has
# much left to write when a Stop comes.
COPY_CHUNK = 16 * 2**20


def copy_file(source, to, on_created):
    """Copies a file, all of it on the drive before this returns, and calls `on_created` once
    the new file is there. Refuses to write over one."""
    with open(source, "rb") as src, open(to, "xb") as dst:
        on_created()
        while chunk := src.read(COPY_CHUNK):
            dst.write(chunk)
            dst.flush()
            os.fsync(dst.fileno())
        if hasattr(os, "posix_fadvise"):
            # Forget what's in memory, so the copy's test reads the drive.
            os.posix_fadvise(dst.fileno(), 0, 0, os.POSIX_FADV_DONTNEED)
    st = os.stat(source)
    with contextlib.suppress(OSError):  # a drive may refuse a file's time
        os.utime(to, ns=(st.st_atime_ns, st.st_mtime_ns))


def copy_backup(files, destination, password=None, seven_zip=None, on_created=None):
    """Copies a Backup's files (every piece of a split one) into a second folder, made if missing,
    and tests the copy there with the password, as Copy-BackupTo in lib/Backup.ps1 does. Returns
    the path of the copy's first file. One that fails, or is stopped, is removed, with the folder
    when this made it."""
    destination = Path(os.path.abspath(destination))
    made_folder = False
    copied, done = [], False

    def created(to):
        copied.append(to)
        if on_created:
            on_created(to.name, made_folder)

    try:
        if not destination.is_dir():
            destination.mkdir()
            made_folder = True
            if on_created:
                on_created("", made_folder)
        for f in files:
            to = destination / Path(f).name
            copy_file(f, to, lambda to=to: created(to))
        tested = test_backup(copied[0], password, seven_zip)
        if tested.result != "ok":
            raise BackupError(f"the copy didn't pass its test ({tested.result}): {tested.message}")
        done = True
    finally:
        if not done:
            # A drive that's gone keeps what it has: say why the copy failed, not that.
            for c in copied:
                with contextlib.suppress(OSError):
                    c.unlink()
            if made_folder:
                with contextlib.suppress(OSError):
                    destination.rmdir()
    return str(copied[0])


# The file Hopover writes in each Hopover folder it leaves beside a Backup, the same as
# $ToolCopyMarker in lib/Backup.ps1: only a folder holding it is one Hopover replaces.
TOOL_COPY_MARKER = ".hopover-copy"

# What a Back up leaves beside the Backup: the tool's copy, and how to start.
TOOL_FOLDER = "Hopover"
START_HERE = "START HERE.txt"

ToolCopy = namedtuple("ToolCopy", "written path reason")


def copy_tool_folder(destination, tool_root=TOOL_ROOT, data_dir=None, save_folders=()):
    """The tool, left in a Hopover folder beside a Backup so a new PC can open it, by the rules of
    Copy-ToolFolder in lib/Backup.ps1: what the release zip holds, with this Hopover's version in
    lib/version.txt. From a clone that is what `git archive` gives; a clone git can't read gets no
    folder (an error), never a copy of its whole tree. A Hopover folder already there is replaced
    only when Hopover wrote it (TOOL_COPY_MARKER) and it holds no data folder; any other is left
    alone. The new folder is built beside the old one and swapped in once whole.

    lib/7zr.exe is the Windows 7-Zip, which this PC has no use for: it goes along when this Hopover
    carries the pinned one, as the release zip does, and is never downloaded for it.

    `save_folders` are the other places this Back up saves in: what is in them isn't the tool's.

    Returns whether the folder is there now, its path, and why when it was left as it was."""
    destination, root = Path(destination), Path(tool_root).resolve()
    tool = destination / TOOL_FOLDER
    if tool.exists():
        if tool.samefile(root):
            return ToolCopy(True, str(tool), "running-from-it")
        if not (tool / TOOL_COPY_MARKER).is_file() or (tool / "data").exists():
            return ToolCopy(False, str(tool), "not-hopover")
    new = destination / f"{TOOL_FOLDER}.partial-{os.getpid()}"
    try:
        if new.exists():
            shutil.rmtree(new)
        new.mkdir()
        if (root / ".git").exists():
            extract_clone(root, new)
        else:
            copy_release(root, new, [p for p in (data_dir, destination, *save_folders) if p])
        copy_pinned_seven_zip(root, new)
        write_text(new / "lib" / "version.txt", hopover_version(root))
        write_text(
            new / TOOL_COPY_MARKER,
            "Hopover saved this copy of itself beside a Backup. It replaces this folder when it "
            "saves another Backup here.\r\n",
        )
        if tool.exists():
            shutil.rmtree(tool)
        new.rename(tool)
    except BaseException:
        # Stopped part-way too: half a copy is no use.
        shutil.rmtree(new, ignore_errors=True)
        raise
    return ToolCopy(True, str(tool), "")


def extract_clone(root, new):
    """The files of a clone's last commit that the release zip holds, by .gitattributes' rules."""
    try:
        r = subprocess.run(
            ["git", "-C", str(root), "archive", "--format=zip", "HEAD"], capture_output=True
        )
    except OSError as e:
        raise BackupError(f"git couldn't give the tool's files in {root}: {e.strerror}") from e
    if r.returncode != 0:
        why = r.stderr.decode("utf-8", "replace").strip()
        raise BackupError(f"git couldn't give the tool's files in {root}: {why}")
    with zipfile.ZipFile(io.BytesIO(r.stdout)) as z:
        z.extractall(new)


def copy_release(root, new, private):
    """A release copy's files, less its data folder and the folders in `private` (the data folder in
    use, and the save folders when they are inside), its Backups, the Hopover folders it holds, and the
    __pycache__ that running it left. Unlike Copy-ToolFolder in lib/Backup.ps1, also
    leave out file links. A folder that can't be read is an error, not a gap. Only the
    files' contents are copied: a USB drive may refuse their modes, and `bash hopover.sh` needs
    none."""
    skip = [Path(p) for p in private if Path(p).exists()]

    def is_private(folder):
        # Asked of the drive, not by name: FAT32 and exFAT open "Mine" as "mine".
        return any(folder.samefile(p) for p in skip)

    def unreadable(error):
        raise error

    for folder, dirs, files in os.walk(root, onerror=unreadable):
        here = Path(folder)
        if here == root:
            dirs[:] = [d for d in dirs if d.lower() not in ("data", TOOL_FOLDER.lower())]
            dirs[:] = [d for d in dirs if not d.lower().startswith("hopover.partial-")]
            files = [f for f in files if f != START_HERE]
        dirs[:] = [d for d in dirs if d != "__pycache__" and not is_private(here / d)]
        for f in files:
            source = here / f
            # A link could lead to anything of yours, and the release zip holds none.
            if BACKUP_FILE.search(f) or source.is_symlink() or not source.is_file():
                continue
            to = new / source.relative_to(root)
            to.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(source, to)


def copy_pinned_seven_zip(root, new):
    """lib/7zr.exe, only when it is the one lib/7zip.json pins; any other is left out."""
    to = new / "lib" / "7zr.exe"
    to.unlink(missing_ok=True)
    try:
        exe = (root / "lib" / "7zr.exe").read_bytes()
    except OSError:
        return
    pin = read_json(root / "lib" / "7zip.json") or {}
    if hashlib.sha256(exe).hexdigest() == str(pin.get("sha256")).lower():
        to.write_bytes(exe)


def write_start_here(destination, tool_there):
    """START HERE.txt beside the Backups in a folder: each one there, with when it was made, and
    how to put one back on Windows and on Linux, from the Hopover folder beside them, or from the
    download when neither this run nor an earlier one left a copy, in the words Write-StartHere
    in lib/Backup.ps1 writes. Its lines end as Windows' Notepad has always read them. Each Back up into the folder
    writes it again."""
    destination = Path(destination)
    lines = [
        "Hopover Backups",
        "===============",
        "",
        "This folder holds these Backups of a PC, made by Hopover:",
        "",
    ]
    backups = [
        (p.stat().st_mtime, p.name)
        for p in destination.iterdir()
        if p.name.lower().endswith((SUFFIX, SUFFIX + ".001")) and p.is_file()
    ]
    for modified, name in sorted(backups):
        split = name.endswith(".001")
        note = " (the first of its pieces: keep them all together)" if split else ""
        # A name that isn't UTF-8 can't be written as it is.
        name = name.encode("utf-8", "replace").decode("utf-8")
        lines.append(f"  {name}   made {datetime.fromtimestamp(modified):%Y-%m-%d %H:%M}{note}")
    lines.append("")
    if tool_there or (destination / TOOL_FOLDER / TOOL_COPY_MARKER).is_file():
        lines += [
            "To put one back on a fresh Windows PC:",
            "  1. Open the Hopover folder beside this file.",
            "  2. Double-click Hopover.cmd. Your browser opens Hopover's page.",
            "  3. Choose Restore. It lists the Backups in this folder; if one isn't listed,",
            "     use Choose file... and pick it here.",
        ]
        if not (destination / TOOL_FOLDER / "lib" / "7zr.exe").is_file():
            lines.append(
                "  Hopover downloads 7-Zip there the first time, so that PC needs the network."
            )
        lines += [
            "",
            "To put one back on Linux, open a terminal in this folder and run:",
            "  bash Hopover/hopover.sh",
            "then choose Restore in the page it opens.",
            "",
            "If Restore says the Backup needs a newer Hopover, download the latest from",
            "  https://github.com/jwh3times/hopover/releases/latest",
        ]
    else:
        lines += [
            "Download Hopover from",
            "  https://github.com/jwh3times/hopover/releases/latest",
            "and unzip it. On Windows, double-click Hopover.cmd in it; on Linux, run bash hopover.sh",
            "in it. Then choose Restore, and Choose file... to pick a Backup from this folder.",
        ]
    lines += [
        "",
        "A Backup made with a password is locked with it. Without that password nobody can open",
        "it, and a forgotten password can't be recovered.",
    ]
    write_text(destination / START_HERE, "\r\n".join(lines) + "\r\n")


def write_text(path, text):
    """`text` as it is, line endings and all, in UTF-8 with no BOM."""
    Path(path).write_text(text, encoding="utf-8", newline="")


def backup_name(path):
    """The Backup's name: its file name without .hopover.7z (or .hopover.7z.001); a renamed file
    keeps its own name, less the extension. Safe as a folder name; "Backup" when nothing usable is
    left."""
    leaf = Path(path).name
    name = None
    for end in (SUFFIX + ".001", SUFFIX):
        if leaf.lower().endswith(end):
            name = leaf[: len(leaf) - len(end)]
            break
    if name is None:
        stem = leaf[:-4] if len(leaf) > 4 and leaf[-4] == "." and leaf[-3:].isdigit() else leaf
        name = stem.rsplit(".", 1)[0] if "." in stem.lstrip(".") else stem
    name = name.replace("/", "_").replace("\0", "_").strip().strip(".").strip()
    return name or "Backup"


def find_backups(roots, depth=2):
    """Every Backup under the given folders, at most `depth` folders down: files named
    *.hopover.7z, or a split Backup's first piece (*.hopover.7z.001), whose size is all its pieces
    together. Nothing inside a Backup can be read without its password, so Backups are recognized
    by name. Folders that aren't there, or can't be read, are passed over."""
    found = []
    for root in roots:
        root = Path(root)
        if not root.is_dir():
            continue
        for folder, dirs, files in os.walk(root, onerror=lambda e: None):
            here = Path(folder)
            if len(here.relative_to(root).parts) >= depth:
                dirs[:] = []
            for f in files:
                lower = f.lower()
                split = lower.endswith(SUFFIX + ".001")
                if not split and not lower.endswith(SUFFIX):
                    continue
                name = f[: len(f) - len(SUFFIX) - (4 if split else 0)]
                path = here / f
                try:
                    st = path.stat()
                except OSError:
                    continue
                size = st.st_size
                if split:
                    size = sum(p.stat().st_size for p in pieces(here, f[:-4]))
                modified = datetime.fromtimestamp(st.st_mtime, timezone.utc)
                found.append(Found(name, str(path), size, split, modified))
    return sorted(found, key=lambda b: (b.name.lower(), b.path))


def pieces(folder, file_name):
    """The pieces of the split Backup <file_name>.001, .002, ... in `folder`, in order."""
    prefix = file_name + "."
    return sorted(
        p
        for p in Path(folder).iterdir()
        if p.is_file()
        and p.name.startswith(prefix)
        and len(p.name) == len(prefix) + 3
        and p.name[-3:].isdigit()
    )


def emit(obj):
    """One JSON line on standard output, ASCII-safe whatever the console's encoding."""
    sys.stdout.write(json.dumps(obj, default=str) + "\n")


def main(argv=None):
    ap = argparse.ArgumentParser(description="Find, test, unpack and make Hopover Backups.")
    ap.add_argument("--seven-zip", help="the 7-Zip to run (default: 7z, 7zz or 7za on PATH)")
    sub = ap.add_subparsers(dest="command", required=True)
    f = sub.add_parser("find", help="list the Backups under these folders, one JSON line each")
    f.add_argument("folders", nargs="+")
    f.add_argument("--depth", type=int, default=2)
    t = sub.add_parser("test", help="check a Backup opens and every file in it is whole")
    t.add_argument("backup")
    u = sub.add_parser("unpack", help="unpack a Backup into the restore folder")
    u.add_argument("backup")
    u.add_argument("--restore-root", help="default: ~/.local/share/hopover/restore")
    m = sub.add_parser(
        "make", help="make a Backup of a staging folder (password on standard input)"
    )
    m.add_argument("source")
    m.add_argument("--destination", required=True)
    m.add_argument("--name", required=True)
    m.add_argument("--no-encryption", action="store_true", help="an unprotected Backup")
    m.add_argument("--no-passwords-and-keys", action="store_true", help="leave them out")
    args = ap.parse_args(argv)

    if args.command == "find":
        for b in find_backups(args.folders, args.depth):
            emit(b._asdict())
        return 0
    try:
        seven_zip = need_seven_zip(args.seven_zip)
        if args.command == "make":
            password = None if args.no_encryption else read_password()
            made = make_backup(
                args.source,
                args.destination,
                args.name,
                password,
                encrypt=not args.no_encryption,
                passwords_and_keys=not args.no_passwords_and_keys,
                seven_zip=seven_zip,
            )
            emit(
                {
                    "result": "ok",
                    "path": made.path,
                    "files": made.files,
                    "encrypted": made.encrypted,
                    "leftOut": made.left_out,
                }
            )
            return 0
        checked, password = open_manifest(args.backup, seven_zip=seven_zip)
        if checked.result != "ok":
            emit({"result": checked.result, "message": checked.message})
            return 1
        if args.command == "test":
            tested = test_backup(args.backup, password, seven_zip)
            emit(tested._asdict())
            return 0 if tested.result == "ok" else 1
        out = expand_backup(args.backup, password, args.restore_root, checked, seven_zip)
        emit({"result": "ok", "folder": out.folder, "reused": out.reused, "manifest": out.manifest})
        return 0
    except BackupError as e:
        emit({"result": "failed", "message": str(e)})
        return 1
    except OSError as e:
        # A staging or destination folder that can't be read or written.
        emit({"result": "failed", "message": f"{e.strerror}: {e.filename}"})
        return 1


if __name__ == "__main__":
    sys.exit(main())
