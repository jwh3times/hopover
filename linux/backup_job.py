"""backup_job.py: makes a Backup of this Linux PC in one go, as Back up on Hopover's page runs it
(linux/hopover_server.py), the way New-Backup.ps1 does on Windows. It captures into a staging
folder only you can read: the apps (linux/apps.py, listed in hopover.json by catalog key), the
settings export (linux/export_settings.py) and the extras (linux/extras.py), with the data folder's
Options, restore plan and notes, leaving out the extras the plan turns off (linux/plan.py's
leaves_out), since no restore would put them back. Then it packs the lot with linux/backup.py into
<name>.hopover.7z, AES-256 encrypted with its file names hidden, and removes the staging folder.
Beside the Backup it leaves a Hopover folder, a copy of the tool, and START HERE.txt. With
--copy-to it also saves the Backup in a second folder, tests that copy there with the password, and
leaves the tool beside it too; if the copy fails, the Backup is kept.

    python3 linux/backup_job.py --destination "/media/me/USB" --name "Laptop 2026-12-08"

It reads the password from standard input (the page pipes it in), or asks for it twice. An
encrypted Backup includes your passwords and keys, as on Windows: the values of secret environment
variables, the tokens the settings export redacts, gitignored local files and your ~/.ssh, in a
part of their own. --no-passwords-and-keys leaves them out. Your files come from the desktop's
XDG folders. Saved NetworkManager Wi-Fi profiles go only into a Backup with passwords and keys.

Options:
    --destination           the folder to save the Backup in, made if the folder it goes in is there
    --copy-to               also save a copy in this folder, tested there with the password
    --name                  the Backup's name (default: "<PC name> <yyyy-mm-dd>")
    --no-passwords-and-keys leave passwords and keys out
    --steps a,b             capture only these: catalog, settings, extras (default: all)
    --staging-dir           where to build it first (default: the system's temporary folder)
    --scan-dir              finished scan to use for the space estimate (otherwise measure now)
    --split-mb n            write the Backup in pieces of n MB (.001, .002, ...); on FAT32, 4000 MB
                            unless given
    --data                  data folder (default: $HOPOVER_DATA, else <tool>/data)
    --event-log             append progress events to this job event log (linux/jobs.py)

Standard library only, Python 3.10+.
"""

import argparse
import getpass
import os
import shutil
import signal
import socket
import sys
import tempfile
from datetime import date, datetime
from pathlib import Path

import apps
import backup
import export_settings
import extras
import jobs
import plan as restore_plan
import probe
import restore_linux

HERE = Path(__file__).resolve().parent
TOOL = HERE.parent
STEPS = ("catalog", "settings", "extras")


class NoRoom(backup.BackupError):
    def __init__(self, estimate, drives):
        self.details = {"bytes": estimate, "drives": drives}
        shortages = " ".join(
            f"{d['drive']} needs {d['needed']} bytes free and has {d['free']}." for d in drives
        )
        super().__init__(f"Not enough space. {shortages} Free space or choose another folder.")


class CopyFailed(backup.BackupError):
    """The Backup is made, but its second copy isn't."""

    def __init__(self, made, copy, reason):
        self.details = {"path": made.path, "copy": str(copy), "reason": str(reason)}
        super().__init__(
            f"The copy at {copy} failed, so it was removed: {reason}\n"
            f"The Backup itself is saved at {made.path}. Copy it there yourself, or back up again."
        )


def existing_folder(folder):
    """The folder itself, or the one it will be made in: what's there to ask about its drive."""
    return folder if folder.is_dir() else folder.parent


def check_room(estimate, staging, places):
    """Staging and the packed Backup, in each of its places, coexist. Charge all of them to a
    shared filesystem."""
    each = estimate + max(2**30, (estimate + 9) // 10)
    needs = {}
    for folder in (staging, *places):
        on = existing_folder(folder)
        need = needs.setdefault(probe.drive_of(on), {"on": on, "drive": str(folder), "needed": 0})
        need["needed"] += each
    short = []
    for need in needs.values():
        free = shutil.disk_usage(need["on"]).free
        if free < need["needed"]:
            short.append({"drive": need["drive"], "needed": need["needed"], "free": free})
    if short:
        raise NoRoom(estimate, short)


def make_linux_backup(
    destination,
    name,
    password,
    with_keys=True,
    steps=("all",),
    staging_dir=None,
    data=None,
    home=None,
    root="/",
    system=None,
    run=export_settings.run_command,
    event_log=None,
    seven_zip=None,
    scan_dir=None,
    split_mb=0,
    tool=None,
    copy_to=None,
):
    """Makes <destination>/<name>.hopover.7z of this PC, as New-Backup.ps1 does, with a tested copy
    of it in `copy_to` when given, and returns backup.make_backup's Made. Its progress goes to
    `event_log`, ending with job-finished; a failure is said there too, then raised."""

    def event(kind, **kw):
        if event_log:
            jobs.add_job_event(event_log, kind, **kw)

    try:
        return _make(
            destination,
            name,
            password,
            with_keys=with_keys,
            steps=steps,
            staging_dir=staging_dir,
            data=data,
            home=home,
            root=root,
            system=system,
            run=run,
            event=event,
            seven_zip=seven_zip,
            scan_dir=scan_dir,
            split_mb=split_mb,
            tool=tool or TOOL,
            copy_to=copy_to,
        )
    except NoRoom as e:
        event("job-finished", ok=False, code="no-room", details=e.details)
        raise
    except CopyFailed as e:
        event("job-finished", ok=False, code="copy-failed", details=e.details)
        raise
    except Exception as e:
        event("job-finished", ok=False, code="backup-failed", details={"reason": str(e)})
        raise


def save_tool_beside(folder, places, tool, data, event):
    """The tool and START HERE.txt beside the Backup in `folder`, one of the `places` it is saved, so a fresh PC can open it. The
    Backup is made by now: what goes wrong here is a problem to say, not a failed Backup."""
    tool_there = False
    tool_folder = folder / backup.TOOL_FOLDER
    try:
        copied = backup.copy_tool_folder(folder, tool, data_dir=data, save_folders=places)
        tool_there = copied.written
        if not tool_there:
            print(
                f"  [!] There is a Hopover folder in {folder} that isn't Hopover's, so the tool "
                "wasn't saved beside the Backup; START HERE.txt says where to download it.",
                flush=True,
            )
            event("message", code="tool-folder-taken", details={"path": copied.path})
    except Exception as e:
        print(f"  [!] Couldn't save the Hopover folder beside the Backup: {e}", flush=True)
        event(
            "message",
            code="tool-folder-failed",
            details={"path": str(tool_folder), "reason": str(e)},
        )
    start = folder / backup.START_HERE
    try:
        backup.write_start_here(folder, tool_there)
    except Exception as e:
        print(f"  [!] Couldn't write START HERE.txt beside the Backup: {e}", flush=True)
        event("message", code="start-here-failed", details={"path": str(start), "reason": str(e)})


def _make(
    destination,
    name,
    password,
    *,
    with_keys,
    steps,
    staging_dir,
    data,
    home,
    root,
    system,
    run,
    event,
    seven_zip,
    scan_dir,
    split_mb,
    tool,
    copy_to,
):
    steps = [s.lower() for s in steps]
    if "all" in steps:
        steps = list(STEPS)
    unknown = [s for s in steps if s not in STEPS]
    if unknown:
        raise ValueError(f"Unknown step(s): {', '.join(unknown)}. Choose from: {', '.join(STEPS)}.")
    # As make_backup reads it, so everything lands beside the Backup.
    destination = Path(os.path.abspath(destination))
    copy_to = Path(os.path.abspath(copy_to)) if copy_to else None
    places = [destination, copy_to] if copy_to else [destination]
    data = Path(data or os.environ.get("HOPOVER_DATA") or TOOL / "data")
    home = Path(home or Path.home())
    options = restore_linux.load_options(data)
    capture = export_settings.capture_options(data)
    plan = restore_plan.load_plan(data)
    seven_zip = backup.need_seven_zip(seven_zip)
    # Refused before anything is captured, as New-Backup.ps1 refuses it.
    one_folder = backup.BackupError(
        f"The copy needs a folder of its own, not the Backup's: {copy_to}. Nothing was backed up."
    )
    if copy_to and backup.same_folder(destination, copy_to):
        raise one_folder
    for place in places:
        if not backup.save_folder_ready(place):
            raise backup.BackupError(
                f"{place} isn't there, and Hopover can't make it. Nothing was backed up."
            )
        if backup.backup_name_taken(place, name):
            raise backup.BackupError(
                f'There is already a Backup called "{name}" in {place}. Choose another name.'
            )

    base = Path(staging_dir or tempfile.gettempdir())
    base.mkdir(parents=True, exist_ok=True)

    def capture_extras(folder, settings, list_only=False):
        optional = [n for n, _, _ in extras.OPTIONAL_APP_DATA] if with_keys else []
        return extras.backup_extras(
            folder,
            dev_root=capture.dev_root,
            settings_dir=settings,
            home=home,
            include=optional + capture.app_include,
            exclude=capture.app_exclude + ([] if with_keys else list(backup.SECRET_EXTRAS)),
            use_only=capture.use_only,
            plan=plan,
            wifi=bool(password and with_keys),
            run=run,
            list_only=list_only,
        )

    def measure():
        if scan_dir:
            saved = backup.read_json(Path(scan_dir) / "extras/manifest.json")
            if isinstance(saved, dict) and isinstance(saved.get("Items"), list):
                return saved
        with tempfile.TemporaryDirectory(dir=base, prefix="hopover-measure-") as temp:
            listing = Path(temp) / "extras"
            settings_dir = Path(temp) / "settings"
            if "settings" in steps and with_keys:
                # The listing needs the repo inventory to count gitignored local files.
                inventory = export_settings.Export(settings_dir)
                export_settings.export_repos(
                    inventory, capture.dev_root, capture.repo_depth, capture.use_only, run
                )
                inventory.find_leaks()
            capture_extras(listing, settings_dir, list_only=True)
            return backup.read_json(listing / "manifest.json")

    estimate = restore_plan.backup_estimate(measure(), plan, with_keys) if "extras" in steps else 0
    check_room(estimate, base, places)
    # No file on FAT32 can pass 4 GB: the Backup goes in pieces when either place is.
    file_systems = [probe.file_system(existing_folder(p), run) for p in places]
    split_bytes = backup.auto_split_bytes(file_systems, split_mb)
    if split_bytes and not split_mb:
        print(
            "A place it's saved is FAT32, so the Backup is saved in pieces of "
            f"{split_bytes // 2**20} MB (.001, .002, ...).",
            flush=True,
        )

    new = not destination.is_dir()
    destination.mkdir(exist_ok=True)
    # On a drive that ignores case, two names can turn out to be one folder once it's there.
    if copy_to and new and backup.same_folder(destination, copy_to):
        destination.rmdir()
        raise one_folder
    stamp = datetime.now().strftime("%Y%m%d-%H%M%S")
    staging = base / f"hopover-backup-{stamp}-{os.getpid()}"
    # An unencrypted copy of everything until it's packed: for your eyes only.
    staging.mkdir(mode=0o700)
    os.chmod(staging, 0o700)
    staging_data = staging / "data"
    staging_data.mkdir()
    captured, found_apps = [], []
    # Each capture step, and packing, is an equal share of the progress.
    total, done = len(steps) + 1, 0
    try:
        # The staging data folder carries the Options it was made with, as a restore reads them.
        backup.write_json(staging_data / "config.json", options)
        for f in ("restore-plan.json", "NOTES.md"):
            if (data / f).is_file():
                shutil.copy2(data / f, staging_data / f)

        settings = staging_data / "settings"

        def catalog():
            found_apps.extend(
                apps.find_apps(home, system or restore_linux.System(), run, root=root)
            )
            print(f"  {len(found_apps)} app(s) found", flush=True)
            return 0

        def export():
            leaks = export_settings.export(
                settings,
                home=home,
                dev_root=capture.dev_root,
                repo_depth=capture.repo_depth,
                use_only=capture.use_only,
                secrets_dir=staging / "secrets" if with_keys else None,
                plan=plan,
                run=run,
            )
            return 1 if leaks else 0

        def archive():
            bad = capture_extras(staging / "extras", settings)
            return 1 if bad else 0

        runs = {"catalog": catalog, "settings": export, "extras": archive}
        for step in STEPS:
            if step not in steps:
                continue
            print(f"\n== Backup: {step}", flush=True)
            event("step-started", step=step)
            try:
                code = runs[step]()
            except Exception as e:
                raise RuntimeError(f"The {step} step failed, so no Backup was made: {e}") from e
            if code:
                event("message", step=step, code="step-problem", details={"exitCode": code})
            captured.append(step)
            done += 1
            event("step-finished", step=step, ok=not code)
            event("percent", percent=100 * done // total)

        print(f"\n== Backup: packing {name}{backup.SUFFIX}", flush=True)
        event("step-started", step="pack")
        made = backup.make_backup(
            staging,
            destination,
            name,
            password=password,
            passwords_and_keys=with_keys,
            split_bytes=split_bytes,
            captured=captured,
            apps=found_apps,
            seven_zip=seven_zip,
        )
        event(
            "step-finished",
            step="pack",
            ok=True,
            details={"path": made.path, "copyTo": str(copy_to) if copy_to else ""},
        )
    finally:
        shutil.rmtree(staging, ignore_errors=True)
        if staging.exists():
            print(
                f"Couldn't remove the staging folder {staging}. It holds an unencrypted copy of "
                "the Backup: delete it yourself.",
                file=sys.stderr,
            )
            event("message", code="staging-not-removed", details={"path": str(staging)})

    save_tool_beside(destination, places, tool, data, event)

    # Tested where it landed before the job says it finished: the Backup is made, whatever comes
    # of its copy.
    copies, copy_failed = [made.path], None
    if copy_to:
        print(f"\n== Backup: copying it to {copy_to} and testing the copy", flush=True)
        event("step-started", step="copy")

        def created(leaf, made_folder):
            event("copy-created", details={"name": leaf, "madeFolder": made_folder})

        try:
            copies.append(backup.copy_backup(made.files, copy_to, password, seven_zip, created))
        except Exception as e:
            copy_failed = CopyFailed(made, copy_to / Path(made.path).name, e)
        event("step-finished", step="copy", ok=not copy_failed)
        if not copy_failed:
            save_tool_beside(copy_to, places, tool, data, event)

    size = sum(Path(f).stat().st_size for f in made.files)
    pieces = f" in {len(made.files)} pieces" if len(made.files) > 1 else ""
    print(f"\nBackup made: {made.path} ({size / 1048576:.1f} MB{pieces})", flush=True)
    if len(copies) > 1:
        print(f"A copy, tested with the password: {copies[1]}", flush=True)
    print("It is encrypted. Without its password nobody can open it, including you.", flush=True)
    if not with_keys:
        print("  Passwords and keys were left out, as asked: set them up by hand on the new PC.")
    if len(captured) < len(STEPS):
        event("message", code="only-some-steps", details={"captured": captured})
    for f in made.files:
        event("item", code="backup-file", details={"path": f, "bytes": Path(f).stat().st_size})
    event("percent", percent=100)
    if copy_failed:
        raise copy_failed
    event(
        "job-finished",
        ok=True,
        code="backup-made",
        details={
            "path": made.path,
            "bytes": size,
            "pieces": len(made.files),
            "encrypted": True,
            "copies": copies,
        },
    )
    return made


def _stopped(signum, frame):
    raise SystemExit(128 + signum)


def read_new_password():
    """The password: one line from standard input when a program pipes it in, else typed twice."""
    if not sys.stdin.isatty():
        return backup.read_password()
    print(
        "Choose a password for the Backup. It cannot be recovered if you forget it, so keep it in "
        "your password manager."
    )
    first = getpass.getpass("Password: ")
    if first != getpass.getpass("Type it again: "):
        raise SystemExit("The two passwords are different. Nothing was backed up.")
    return first


def main(argv=None):
    ap = argparse.ArgumentParser(description="Make a Backup of this Linux PC in one go.")
    ap.add_argument("--destination", required=True)
    ap.add_argument("--copy-to")
    ap.add_argument("--name")
    ap.add_argument("--no-passwords-and-keys", action="store_true")
    ap.add_argument("--steps", default="all")
    ap.add_argument("--staging-dir")
    ap.add_argument("--scan-dir")
    ap.add_argument("--split-mb", type=int, default=0)
    ap.add_argument("--data")
    ap.add_argument("--event-log")
    args = ap.parse_args(argv)

    # A Stop, or the server ending, sends this job's process group SIGTERM: here it unwinds, so
    # 7-Zip ends too and the staging folder is removed.
    signal.signal(signal.SIGTERM, _stopped)
    name = args.name or f"{socket.gethostname().split('.')[0]} {date.today().isoformat()}"
    password = read_new_password()
    if not password or len(password) < 8:
        raise SystemExit("The password needs at least 8 characters. Nothing was backed up.")
    try:
        make_linux_backup(
            args.destination,
            name,
            password,
            with_keys=not args.no_passwords_and_keys,
            steps=[s for s in args.steps.split(",") if s],
            staging_dir=args.staging_dir,
            scan_dir=args.scan_dir,
            split_mb=args.split_mb,
            data=args.data,
            event_log=args.event_log,
            copy_to=args.copy_to,
        )
    except CopyFailed as e:
        print(e, file=sys.stderr)
        return 1
    except Exception as e:
        print(f"No Backup was made: {e}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
