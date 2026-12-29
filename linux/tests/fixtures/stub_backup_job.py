"""A stand-in for backup_job.py, for linux/tests/test_api.py, as tests/fixtures/Stub-Backup.ps1 is
for New-Backup.ps1: backup_job.py's parameters and the password on standard input, with events
written the way backup_job.py writes them. HOPOVER_STUB says what it does: "finishes" (the default)
makes a pretend Backup file (and its copy, given --copy-to) and ends; "copy-fails" makes it and
ends with its copy failed (copy-failed); "waits" leaves a staging file and a part-written Backup
behind, then waits to be stopped; "copying" waits with an unfinished split copy; "packed"
finishes the Backup but waits before saying so. It
records what it was given in received.json beside its event log, so tests can see the password
came on standard input only."""

import argparse
import json
import os
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2]))

import jobs  # noqa: E402

ap = argparse.ArgumentParser()
ap.add_argument("--destination")
ap.add_argument("--name")
ap.add_argument("--no-passwords-and-keys", action="store_true", dest="keys_left_out")
ap.add_argument("--steps", default="all")
ap.add_argument("--staging-dir")
ap.add_argument("--scan-dir")
ap.add_argument("--data")
ap.add_argument("--copy-to")
ap.add_argument("--event-log")
args = ap.parse_args()
mode = os.environ.get("HOPOVER_STUB") or "finishes"
events = args.event_log

line = sys.stdin.readline().rstrip("\n")
received = {
    "commandLine": sys.argv,
    "stdin": line,
    "steps": args.steps,
    "keysIncluded": not args.keys_left_out,
}
Path(events).with_name("received.json").write_text(json.dumps(received), encoding="utf-8")

Path(args.destination).mkdir(exist_ok=True)
backup = Path(args.destination) / f"{args.name}.hopover.7z"
if mode == "waits":
    # Left behind before the step says it started: tests wait for that event, then look for these.
    Path(args.staging_dir).mkdir(parents=True, exist_ok=True)
    (Path(args.staging_dir) / "unencrypted.txt").write_text("a copy of everything\n")
    backup.write_text("half written\n")
jobs.add_job_event(events, "step-started", step="catalog")
if mode == "copying":
    files = [backup.with_name(f"{backup.name}.{piece}") for piece in ("001", "002")]
    for file in files:
        file.write_text("whole")
    info = {"path": str(files[0]), "copyTo": args.copy_to}
    jobs.add_job_event(events, "step-finished", step="pack", ok=True, details=info)
    jobs.add_job_event(events, "step-started", step="copy")
    Path(args.copy_to).mkdir()
    for file in files:
        (Path(args.copy_to) / file.name).write_text("copying")
        details = {"name": file.name, "madeFolder": True}
        jobs.add_job_event(events, "copy-created", details=details)
if mode == "packed":
    # The Backup is complete, but the job hasn't said it finished yet.
    backup.write_text("a whole Backup\n")
    jobs.add_job_event(events, "step-finished", step="pack", ok=True)
if mode in ("waits", "packed", "copying"):
    while True:
        time.sleep(0.2)
jobs.add_job_event(events, "step-finished", step="catalog", ok=True)
jobs.add_job_event(events, "percent", percent=50)
backup.write_text("a pretend Backup\n")
size = backup.stat().st_size
jobs.add_job_event(events, "item", code="backup-file", details={"path": str(backup), "bytes": size})
jobs.add_job_event(events, "percent", percent=100)
copies = [str(backup)]
if args.copy_to:
    copy = Path(args.copy_to) / backup.name
    if mode == "copy-fails":
        details = {"path": str(backup), "copy": str(copy), "reason": "it didn't pass its test"}
        jobs.add_job_event(events, "job-finished", ok=False, code="copy-failed", details=details)
        sys.exit(1)
    copy.parent.mkdir(exist_ok=True)
    copy.write_bytes(backup.read_bytes())
    copies.append(str(copy))
jobs.add_job_event(
    events,
    "job-finished",
    ok=True,
    code="backup-made",
    details={
        "path": str(backup),
        "bytes": size,
        "pieces": 1,
        "encrypted": True,
        "copies": copies,
    },
)
