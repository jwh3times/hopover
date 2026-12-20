"""restore_job.py: restores a Backup onto this Linux install in one go, as Restore on Hopover's
page runs it (linux/hopover_server.py), the way Restore-Backup.ps1 does on Windows. It opens the
Backup with its password (refusing a wrong one, or a Backup made by a newer Hopover, before
anything else), unpacks it to ~/.local/share/hopover/restore/<Backup name> (or reuses that copy),
then runs restore_linux.py against the copy, as restore-linux.sh --backup does from the command
line.

    python3 linux/restore_job.py --backup "/media/me/USB/Laptop 2026-11-27.hopover.7z"

It reads the password from standard input (the page pipes it in), or asks for it. What's left for
the user to do goes on the to-do list the page shows (linux/todo.py). The unpacked copy, which
holds the Backup's files unencrypted, stays until the user clicks I'm done or ticks the last
to-do item.

Options:
    --backup          the Backup: <name>.hopover.7z, a split one's .001, or a renamed one
    --open-only       stop after unpacking so the page can edit the copy's plan
    --from-copy       restore the open copy without opening the original again
    --steps a,b       only these steps of restore_linux.py (for tests)
    --event-log       append progress events to this job event log (linux/jobs.py)
    --restore-script  for tests: a script run in place of restore_linux.py, with its parameters

Standard library only, Python 3.10+.
"""

import argparse
import json
import signal
import subprocess
import sys
import tempfile
from pathlib import Path

import backup
import jobs
import todo

HERE = Path(__file__).resolve().parent


def _stopped(signum, frame):
    raise SystemExit(128 + signum)


def main(argv=None):
    ap = argparse.ArgumentParser(description="Restore a Backup onto this Linux install in one go.")
    ap.add_argument("--backup", required=True)
    mode = ap.add_mutually_exclusive_group()
    mode.add_argument("--open-only", action="store_true")
    mode.add_argument("--from-copy", action="store_true")
    ap.add_argument("--steps", default="")
    ap.add_argument("--event-log")
    ap.add_argument("--restore-script", default=str(HERE / "restore_linux.py"))
    args = ap.parse_args(argv)

    # A Stop, or the server ending, sends this job's process group SIGTERM: restore_linux.py and
    # what it runs end with it. Here it unwinds, so 7-Zip (in a session of its own, see
    # backup.run_seven_zip) is ended too, and a half-unpacked copy removed.
    signal.signal(signal.SIGTERM, _stopped)

    def event(kind, **kw):
        if args.event_log:
            jobs.add_job_event(args.event_log, kind, **kw)

    try:
        return restore(args, event)
    except Exception as e:  # anything unforeseen: say so, rather than end with no word
        print(f"The restore stopped: {e}", file=sys.stderr)
        event("job-finished", ok=False, code="restore-failed", details={"reason": str(e)})
        return 1


def restore(args, event):
    path = args.backup
    name = backup.backup_name(path)
    work = (
        Path(args.event_log).parent
        if args.event_log
        else Path(tempfile.mkdtemp(prefix="hopover-restore-"))
    )
    # Each part is an equal share of the progress: opening, unpacking, and the restore.
    total, done = (2 if args.open_only else 3), 0

    def progress():
        nonlocal done
        done += 1
        event("percent", percent=100 * done // total)

    if args.from_copy:
        copy = todo.open_copy(path)
        if copy is None:
            event("job-finished", ok=False, code="backup-not-open")
            return 1
        total = 1
    else:
        copy = unpack(path, name, event, progress)
        if copy is None:
            return 1
        if args.open_only:
            event(
                "job-finished", ok=True, code="backup-opened", details={"name": name, "path": path}
            )
            return 0

    return run_steps(args, event, progress, work, path, name, copy)


def unpack(path, name, event, progress):
    password = backup.read_password(f"Password for {name}")
    print(f"== Restore: opening {path}", flush=True)
    event("step-started", step="open")
    try:
        seven_zip = backup.need_seven_zip(None)
    except backup.BackupError as e:
        event("step-finished", step="open", ok=False)
        event("job-finished", ok=False, code="restore-failed", details={"reason": str(e)})
        return None
    checked = backup.read_manifest(path, password, seven_zip)
    if checked.result != "ok":
        print(f"{checked.message} Nothing was restored.", file=sys.stderr)
        event("step-finished", step="open", ok=False)
        event(
            "job-finished",
            ok=False,
            code=f"backup-{checked.result}",
            details={"name": name, "path": path},
        )
        return None
    event("step-finished", step="open", ok=True)
    progress()

    print(f"== Restore: unpacking {name}", flush=True)
    event("step-started", step="unpack")
    unpacked = backup.expand_backup(path, password, None, checked, seven_zip)
    print(
        f"  {'already unpacked in' if unpacked.reused else 'unpacked to'} {unpacked.folder}",
        flush=True,
    )
    # The same Backup on another drive has the same identity. Record the path just opened.
    if unpacked.reused and not (Path(unpacked.folder) / backup.MARKER).is_symlink():
        marker = backup.read_marker(unpacked.folder)
        if marker and marker.get("from") != path:
            backup.write_marker(unpacked.folder, {**marker, "from": path})
    todo.save_restore_todo(path, unpacked.folder, None)
    if todo.open_copy(path) is None:
        event("step-finished", step="unpack", ok=False)
        event("job-finished", ok=False, code="backup-not-open")
        return None
    event("step-finished", step="unpack", ok=True)
    progress()
    return Path(unpacked.folder)


def run_steps(args, event, progress, work, path, name, copy):
    # restore_linux.py against the copy, as a data folder plus its extras, in this job's process
    # group: what it asks sudo for, sudo gives from the password hopover.sh asked for once.
    todo_file = work / "todo-linux.json"
    cmd = [sys.executable, args.restore_script, "--data", str(copy / "data"), "--extras", str(copy)]
    cmd += ["--todo-file", str(todo_file)]
    if args.event_log:
        cmd += ["--event-log", args.event_log]
    if args.steps.strip(","):
        cmd += ["--steps", ",".join(s for s in args.steps.split(",") if s)]
    print("== Restore: your apps and settings", flush=True)
    code = subprocess.run(cmd, stdin=subprocess.DEVNULL).returncode
    if code:
        # A step that failed said so itself; this also covers a restore that stopped before one.
        print(
            f"  [!] restore_linux.py ended with exit code {code}; its output is above.", flush=True
        )
        event("message", code="step-problem", details={"exitCode": code, "kind": "restore"})
    progress()

    try:
        items = json.loads(todo_file.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        items = []
    listed = todo.save_restore_todo(path, str(copy), items if isinstance(items, list) else [])
    print(f"Restored from {name}.", flush=True)
    print(
        f"The unpacked copy in {copy} holds the Backup's files unencrypted. Hopover "
        "deletes it when you click I'm done, or tick the last to-do item.",
        flush=True,
    )
    event(
        "job-finished",
        ok=True,
        code="restore-made",
        details={"name": name, "copy": str(copy), "todo": len(listed["items"])},
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
