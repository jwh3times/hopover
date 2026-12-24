"""ready.py: the Ready check on Linux, the go/no-go test before wiping (GLOSSARY.md), the
counterpart of lib/Ready.ps1 and Test-WipeReady.ps1.

    python3 linux/ready.py "/media/me/STICK/Laptop.hopover.7z" "/mnt/nas/Laptop.hopover.7z"

    <copy>...           where the Backup is saved: each copy's .hopover.7z (a split Backup's .001)
    --max-age-hours n   how old the Backup may be (default 24)
    --data              data folder whose Options apply (default: $HOPOVER_DATA, else <tool>/data)
    --probe-file        for tests: read this system probe (JSON) instead of this PC

It asks for the Backup's password again (Enter for an unprotected Backup), or reads it from standard
input when a program pipes it in. Exit code 0 means go; 1 means no-go, or a check that couldn't
finish. Run it as yourself, without sudo: it only looks.

The check reads the PC only through a system probe (probe.py's system_probe, or a test's). Each
result is { status, rule, code, details }: status is pass, fail, warn or info (confirm for what only
the user can confirm), rule names the rule, and code is the message code a front end words, filled
in by details. Any fail means no-go. The rules both systems have give the same codes as
lib/Ready.ps1: tests/ready-cases.json holds the two to the same cases, so change them together.

Standard library only, Python 3.10+.
"""

import argparse
import os
import re
import sys
from datetime import datetime, timedelta, timezone
from pathlib import Path

import backup
import export_settings
import probe as system
import restore_linux

TOOL = Path(__file__).resolve().parent.parent

# The codes only Linux's check gives: why a copy doesn't count, and what to do about its drives.
LINUX_ONLY = (
    "copy-on-wiped-drive",
    "copy-in-memory",
    "copy-on-zfs",
    "copy-place-unknown",
    "copy-drive-no-id",
    "system-drive-unknown",
    "marked-drive-not-found",
    "unplug-drive",
)


def result(status, rule, code, **details):
    return {"status": status, "rule": rule, "code": code, "details": details}


def as_list(value):
    """An Option that lists things, which a hand-edited file may give as one."""
    values = value if isinstance(value, list) else [value]
    return [str(v) for v in values if v]


def utc_time(text):
    """hopover.json's created time in UTC, or None. Windows writes seven digits of fractions, one
    more than Python reads, and Python 3.10 reads no Z."""
    m = re.fullmatch(r"(\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d)(\.\d+)?(Z|[+-]\d\d:\d\d)?", str(text))
    if not m:
        return None
    zone = m.group(3) or "Z"
    try:
        t = datetime.fromisoformat(m.group(1) + ("+00:00" if zone == "Z" else zone))
    except ValueError:
        return None
    return t.astimezone(timezone.utc) + timedelta(seconds=float(m.group(2) or 0))


def marked_ids(options):
    """The disks the linux.wipedDrives Option marks as wiped, by ID."""
    linux = options.get("linux")
    listed = as_list(linux.get("wipedDrives")) if isinstance(linux, dict) else []
    return [i.strip().lower() for i in listed]


def wiped_devices(options, probe):
    """The disks a reinstall wipes: those that hold the system, and those the user marked."""
    marked = marked_ids(options)
    return [
        d["device"]
        for d in probe["drives"]
        if d["system"] or (d["id"] and d["id"].lower() in marked)
    ]


def why_wiped(place, options, probe):
    """Why a copy at this place goes with the wipe (docs/adr/0005-linux-wipes-whole-disks.md), as a
    code and its details, or None when Hopover can tell that the place survives."""
    path, kind = place["path"], place["kind"]
    if kind == "network":
        return None
    if kind != "disk" or not place["disks"]:
        code = {"memory": "copy-in-memory", "zfs": "copy-on-zfs"}.get(kind, "copy-place-unknown")
        return code, {"path": path, "fileSystem": place["fileSystem"]}
    drives = [d for d in probe["drives"] if d["device"] in place["disks"]]
    wiped = [d["name"] for d in drives if d["device"] in wiped_devices(options, probe)]
    if wiped:
        return "copy-on-wiped-drive", {"path": path, "drives": wiped}
    # A drive with no ID can't be marked, so nothing says whether the user will erase it.
    unnamed = [d["name"] for d in drives if not d["id"]]
    if unnamed or len(drives) < len(place["disks"]):
        return "copy-drive-no-id", {"path": path, "drives": unnamed}
    if not probe["systemKnown"] and not all(d["removable"] for d in drives):
        return "system-drive-unknown", {"path": path}
    return None


def surviving(copies, options, probe):
    """The copies that will survive the wipe: where a reinstall leaves them, or in a synced folder,
    which the user confirms has finished uploading."""
    places = {p["path"]: p for p in probe["copies"]}
    return [c for c in copies if places[c]["synced"] or not why_wiped(places[c], options, probe)]


def judge(copies, options, probe, tested, now, max_age_hours=24):
    """Runs every rule of the Ready check on the copies of one Backup: `copies` are their paths,
    `probe` the system probe, and `tested` what testing each gave, for every copy that survives, or
    every copy when none does. `now` is the time to judge its age by. Returns { ready, wiped (the
    disks judged wiped), results, confirm }."""
    results, confirm = [], []

    def add(*args, **details):
        results.append(result(*args, **details))

    names = {d["device"]: d["name"] for d in probe["drives"]}
    places = {p["path"]: p for p in probe["copies"]}
    wiped = wiped_devices(options, probe)
    kept = surviving(copies, options, probe)
    for c in copies:
        if places[c]["synced"]:
            confirm.append(
                result(
                    "confirm",
                    "survives-wipe",
                    "confirm-upload",
                    path=c,
                    service=places[c]["synced"],
                )
            )
    if kept:
        add("pass", "survives-wipe", "backup-survives", copies=kept)
    else:
        add(
            "fail",
            "survives-wipe",
            "all-copies-wiped",
            copies=list(copies),
            wiped=[names[d] for d in wiped],
        )
    for c in copies:
        if c not in kept:
            code, details = why_wiped(places[c], options, probe)
            add("info", "survives-wipe", code, **details)
    # A mark that names no drive here (a device name, a mistyped ID) marks nothing.
    here = {d["id"].lower() for d in probe["drives"] if d["id"]}
    for i in dict.fromkeys(marked_ids(options)):
        if i not in here:
            add("warn", "survives-wipe", "marked-drive-not-found", id=i)

    # The Backup opens with the password typed again, where it is saved: every copy that survives,
    # or every copy when none does, since the password is worth knowing either way.
    by_path = {t["path"]: t for t in tested}
    opened = []
    for c in kept or copies:
        t = by_path[c]
        if t["result"] == "ok":
            add("pass", "opens", "copy-opens", path=c)
            opened.append(t)
        else:
            add("fail", "opens", f"copy-{t['result']}", path=c, message=t["message"])
    # Copies of one Backup: a copy of an older one would pass for the Backup just made.
    if len({t["identity"] for t in opened}) > 1:
        add("fail", "same-backup", "copies-differ", copies=[t["path"] for t in opened])
    first = opened[0] if opened else None

    # The Backup is recent, going by when it was made (a copied file can carry any date).
    created = utc_time(first["created"]) if first else None
    if created is None:
        add("info", "recent", "backup-age-unknown")
    else:
        hours = round((now - created).total_seconds() / 3600, 1)
        age = {"hours": hours, "limit": max_age_hours, "created": created.isoformat()}
        if hours > max_age_hours:
            add("fail", "recent", "backup-old", **age)
        else:
            add("pass", "recent", "backup-recent", **age)

    # Your files are kept: in the Backup, or by a cloud backup service, whose status Hopover can't
    # read on Linux.
    cloud = probe["cloudBackup"]
    if first and "your-files" in first["groups"]:
        add("pass", "your-files", "your-files-in-backup")
    elif not cloud:
        add("fail", "your-files", "no-cloud-backup")
    else:
        add("warn", "your-files", "cloud-backup-unsupported", service=cloud["service"])

    # Repos under the dev root are committed and pushed, apart from the use-only ones. One git can't
    # read may hold anything, so it fails too.
    use_only = [u.replace("\\", "/") for u in as_list(options.get("useOnlyRepos"))]
    repos = [r for r in probe["repos"] if r["name"] not in use_only]
    unsaved = False
    for r in repos:
        if not r["readable"]:
            add("fail", "repos", "repo-unreadable", path=r["path"], name=r["name"])
        elif r["uncommitted"] or r["unpushed"] or r["stashes"] or not r["remotes"]:
            counts = {k: r[k] for k in ("uncommitted", "unpushed", "stashes", "remotes")}
            add("fail", "repos", "repo-unsaved", path=r["path"], name=r["name"], **counts)
        else:
            continue
        unsaved = True
    if repos and not unsaved:
        add("pass", "repos", "repos-saved", count=len(repos))

    # A USB drive holding the Backup is safest unplugged while the installer runs, and an encrypted
    # drive is no use without its passphrase.
    on_drives = [places[c] for c in kept if not why_wiped(places[c], options, probe)]
    holding = {device for p in on_drives for device in p["disks"]}
    for d in probe["drives"]:
        if d["removable"] and d["device"] in holding:
            label = next((v["label"] for v in d["volumes"] if v["label"]), None)
            add("info", "survives-wipe", "unplug-drive", drive=d["name"], label=label)
    for p in on_drives:
        if p["encrypted"]:
            confirm.append(result("confirm", "survives-wipe", "confirm-passphrase", path=p["path"]))

    # What no probe can see, for the user to confirm.
    built_in = ["confirm-password-manager", "confirm-recovery-codes"]
    if cloud:
        built_in.append("confirm-cloud-backup-account")
    built_in += ["confirm-sync-clients", "confirm-licences"]
    confirm += [result("confirm", "confirm-yourself", c) for c in built_in]
    for text in dict.fromkeys(as_list(options.get("confirm"))):
        confirm.append(result("confirm", "confirm-yourself", "confirm-custom", text=text))

    return {
        "ready": not any(r["status"] == "fail" for r in results),
        "wiped": wiped,
        "results": results,
        "confirm": confirm,
    }


def test_copies(copies, password, seven_zip=None):
    """Tests each copy where it is saved with the password typed again, and reads its hopover.json:
    { path, result (test_backup's, or newer), message, and, when it opened, created, groups and
    identity }. An archive whose hopover.json can't be read is no Backup to rely on."""
    tested = []
    for c in copies:
        opened = backup.test_backup(c, password, seven_zip)
        found, message = opened
        checked = None
        if found == "ok":
            checked = backup.read_manifest(c, password, seven_zip)
            found, message = checked.result, checked.message
        manifest = checked.manifest if found == "ok" else {}
        groups = manifest.get("groups")
        tested.append(
            {
                "path": c,
                "result": found,
                "message": message,
                "created": manifest.get("created"),
                "groups": groups if isinstance(groups, list) else [],
                "identity": backup.backup_identity(checked.raw) if found == "ok" else None,
            }
        )
    return tested


# Keep unittest from taking it for a test.
test_copies.__test__ = False


# ---------------------------------------------------------------------------
# The command line
# ---------------------------------------------------------------------------
RULE_NAMES = {
    "survives-wipe": "Survives the wipe",
    "opens": "Opens with its password",
    "same-backup": "One Backup",
    "recent": "Recent",
    "your-files": "Your files",
    "repos": "Repos",
}
TAG_COLORS = {"pass": "32", "fail": "31", "warn": "33", "info": "90"}
SERVICES = {"dropbox": "Dropbox", "backblaze": "Backblaze"}
ELSEWHERE = "a USB drive, a network share or your Dropbox folder"

# What the command says for each code, filled in by the result's details. The page words the codes
# both systems share in its own table (MSG in ui/index.html).
WORDS = {
    "backup-survives": "a copy survives: {copies}",
    "all-copies-wiped": "no copy is sure to survive the wipe: {copies}. "
    f"Copy the Backup to {ELSEWHERE}.",
    "copy-on-wiped-drive": "{path} is on a drive that will be wiped ({drives}). A reinstall can "
    "erase the whole drive, with every partition on it.",
    "copy-in-memory": "{path} is held in memory ({fileSystem}): it goes when this PC turns off.",
    "copy-on-zfs": "{path} is on ZFS, and Hopover can't tell which drives that uses.",
    "copy-place-unknown": "Hopover can't tell which drive {path} is on ({fileSystem}), so it "
    "counts as wiped.",
    "copy-drive-no-id": "{path} is on a drive with no ID ({drives}), so Hopover can't tell it from "
    "the ones you'll erase.",
    "system-drive-unknown": "Hopover can't tell which drives hold this system, so {path}, on a "
    "drive inside this PC, counts as wiped.",
    "marked-drive-not-found": "linux.wipedDrives names {id}, and no drive here has that ID. Use an "
    "ID from the list above.",
    "unplug-drive": "{drive}{label} holds the Backup: unplug it before starting the installer, so "
    "it can't be erased by mistake.",
    "copy-opens": "{path} opens",
    "copy-wrong-password": "that password doesn't open {path}. Type the one you chose when you "
    "made it.",
    "copy-password-needed": "{path} is encrypted: type its password.",
    "copy-missing": "there is no Backup at {path}.",
    "copy-damaged": "{path} is damaged ({message}). Copy it again, or make a new Backup.",
    "copy-newer": "a newer Hopover made {path}. Check it with that one.",
    "copies-differ": "these aren't copies of one Backup: {copies}. Give only the copies of the "
    "Backup you'll restore.",
    "backup-recent": "made {hours} h ago",
    "backup-old": "made {hours} h ago (limit {limit} h). Make a new Backup.",
    "backup-age-unknown": "its age is known once a copy opens.",
    "your-files-in-backup": "in the Backup",
    "no-cloud-backup": "the Backup doesn't hold Your files (Desktop, Documents, Pictures...). Make "
    "one that does. If a cloud backup service keeps them, name it in the backup.provider Option.",
    "cloud-backup-unsupported": "Hopover can't read {service}'s status: check that it has finished "
    "uploading.",
    "repos-saved": "{count} found, all committed and pushed",
    "repo-unsaved": "{name}: {unsaved}. Commit and push it.",
    "repo-unreadable": "git couldn't read {path} (is git installed, and does it trust the folder?). "
    "Make sure it's pushed, or add it to useOnlyRepos.",
    "confirm-upload": "{path} is in a folder {service} syncs: {service} shows it finished "
    "uploading.",
    "confirm-passphrase": "{path} is on an encrypted drive: you know its passphrase, and opening "
    "it needs no key file kept on this PC.",
    "confirm-password-manager": "Password manager: you can sign in from another device, and its "
    "recovery kit or secret key is somewhere other than this PC.",
    "confirm-recovery-codes": "2FA recovery codes are saved somewhere other than this PC.",
    "confirm-cloud-backup-account": "Cloud backup service: you know the account password and 2FA, "
    "and its version history keeps deleted files long enough to restore them.",
    "confirm-sync-clients": 'Dropbox (or any other sync client) shows "up to date", with no '
    "pending uploads.",
    "confirm-licences": "Licences for anything not tied to an account sign-in are saved.",
    "confirm-custom": "{text}",
}


def words(r):
    """A result in words."""
    d = r["details"]
    said = {k: ", ".join(map(str, v)) if isinstance(v, list) else v for k, v in d.items()}
    said["label"] = f" ({d['label']})" if d.get("label") else ""
    said["service"] = SERVICES.get(d.get("service"), d.get("service"))
    said["fileSystem"] = d.get("fileSystem") or "nothing is mounted there"
    counts = [("uncommitted", "uncommitted"), ("unpushed", "unpushed"), ("stashes", "stashed")]
    unsaved = [f"{d[k]} {name}" for k, name in counts if d.get(k)]
    said["unsaved"] = ", ".join(unsaved + ([] if d.get("remotes") else ["no remote"]))
    return WORDS[r["code"]].format(**said)


def print_drives(probe, wiped, options_file):
    """The drives in this PC, which are wiped, and how to say another will be."""
    print("Drives in this PC:")
    for d in probe["drives"]:
        labels = ", ".join(v["label"] for v in d["volumes"] if v["label"])
        if d["system"]:
            state = "wiped: it holds this system, so it is always wiped"
        elif d["device"] in wiped:
            state = "wiped: linux.wipedDrives lists it"
        elif not d["id"]:
            state = "no ID, so no copy on it counts"
        elif not probe["systemKnown"] and not d["removable"]:
            state = "it may hold this system, so no copy on it counts"
        else:
            state = "kept"
        print(f"  {d['name']}{f' ({labels})' if labels else ''}: {state} [{d['id'] or 'no ID'}]")
    if not probe["drives"]:
        print("  Hopover couldn't list them (is lsblk installed?).")
    print(
        "If you'll erase one it says is kept, add its ID to linux.wipedDrives in "
        f"{options_file}, then check again."
    )


def check(args):
    """The check as the command line runs it. Returns whether it is a go."""
    copies = list(dict.fromkeys(os.path.abspath(c) for c in args.copy))
    options = restore_linux.load_options(
        args.data or os.environ.get("HOPOVER_DATA") or TOOL / "data"
    )
    password = backup.read_password("Type the Backup's password again (Enter if it has none)")
    print("Checking this PC and testing the Backup; a big Backup takes a while...", flush=True)
    if args.probe_file:
        probe = restore_linux.load_json(args.probe_file)
    else:
        probe = system.system_probe(export_settings.run_command, Path.home(), options, copies)
    tested = test_copies(surviving(copies, options, probe) or copies, password)
    found = judge(copies, options, probe, tested, datetime.now(timezone.utc), args.max_age_hours)

    print()
    print_drives(probe, found["wiped"], restore_linux.options_path())
    print()
    for r in found["results"]:
        tag = f"[{r['status'].upper()}] {RULE_NAMES[r['rule']]:<24}"
        print(restore_linux.color(TAG_COLORS[r["status"]], f"{tag} {words(r)}"))
    print("\nConfirm yourself (no script can check these):")
    for c in found["confirm"]:
        print(f"  [ ] {words(c)}")
    print()
    failed = sum(r["status"] == "fail" for r in found["results"])
    if failed:
        said = f"NOT READY: {failed} {'check' if failed == 1 else 'checks'} failed."
        print(restore_linux.color("31", said))
    else:
        said = "READY to wipe, once you have confirmed the list above."
        print(restore_linux.color("32", said))
    return found["ready"]


def main(argv=None):
    ap = argparse.ArgumentParser(description="Go or no-go before wiping, for one Backup.")
    ap.add_argument("copy", nargs="+", help="a copy of the Backup: its .hopover.7z, or its .001")
    ap.add_argument("--max-age-hours", type=int, default=24, help="how old it may be")
    ap.add_argument("--data", help="data folder (default: $HOPOVER_DATA, else <tool>/data)")
    ap.add_argument("--probe-file", help="for tests: a system probe to read instead of this PC")
    args = ap.parse_args(argv)
    # Root's Options aren't the user's: the drives they marked would seem kept.
    if getattr(os, "geteuid", lambda: 1)() == 0 and os.environ.get("SUDO_USER"):
        print(
            "Run this without sudo: it checks your files and Options, not root's.", file=sys.stderr
        )
        return 1
    try:
        return 0 if check(args) else 1
    except KeyboardInterrupt:
        print("\nStopped: the check didn't finish.", file=sys.stderr)
    except Exception as e:
        print(f"The check couldn't finish: {e}", file=sys.stderr)
    return 1


if __name__ == "__main__":
    sys.exit(main())
