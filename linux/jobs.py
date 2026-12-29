"""Jobs on Linux, as lib/Jobs.ps1 keeps them on Windows: a Back up or a Restore runs as a job in
a child process, never in the server's request handling. The job appends progress events, one
JSON object per line, to its events.jsonl; the server reads that file, so a page opened again
reconnects by reading it again.

    ~/.local/state/hopover/jobs/<id>/job.json      what was asked: kind, name, started, a Back up's
                                                   destination and a Restore's backup (its path)
                                     events.jsonl  the events, in order (an event's index is its line)
                                     staging/      the job's working copy, removed when it ends

An event is { type, time, step?, code?, details?, percent?, ok? }. Types: job-started,
step-started, step-finished, copy-created, item, percent, message, job-finished. Codes name a message in the
page's string table (ui/index.html); details fill it in. Standard library only, Python 3.10+.
"""

import contextlib
import json
import os
import re
import secrets
import shutil
import time
from datetime import datetime, timezone
from pathlib import Path

import backup

JOB_ID = re.compile(r"^\d{8}-\d{6}-[0-9a-f]{6}$")


def hopover_home():
    """Where Hopover keeps its jobs, its to-do list and its server record on Linux:
    $XDG_STATE_HOME/hopover (~/.local/state). Only this user can read it: a job's events name the
    Backup, and the server record holds the page's token."""
    base = os.environ.get("XDG_STATE_HOME") or os.path.join(
        os.path.expanduser("~"), ".local", "state"
    )
    return Path(base) / "hopover"


def ensure_home():
    home = hopover_home()
    home.mkdir(mode=0o700, parents=True, exist_ok=True)
    os.chmod(home, 0o700)
    return home


def jobs_root():
    return hopover_home() / "jobs"


def now_utc(millis=False):
    """The time now in UTC, as the Windows server writes it (to the millisecond for an event)."""
    t = datetime.now(timezone.utc)
    if millis:
        return t.strftime("%Y-%m-%dT%H:%M:%S.") + f"{t.microsecond // 1000:03d}Z"
    return t.strftime("%Y-%m-%dT%H:%M:%SZ")


def new_job_id():
    return f"{time.strftime('%Y%m%d-%H%M%S')}-{secrets.token_hex(3)}"


def events_path(folder):
    return Path(folder) / "events.jsonl"


def add_job_event(path, kind, step=None, code=None, details=None, percent=None, ok=None):
    """Appends one event of type `kind`. The job and the server both write to the file, so each
    event is one append. A job killed part-way through writing leaves a line without its end: the
    next event starts on a line of its own, and readers skip the broken one."""
    e = {"type": kind, "time": now_utc(millis=True)}
    if step:
        e["step"] = step
    if code:
        e["code"] = code
    if details is not None:
        e["details"] = details
    if percent is not None and percent >= 0:
        e["percent"] = int(percent)
    if ok is not None:
        e["ok"] = bool(ok)
    line = (json.dumps(e, ensure_ascii=False, separators=(",", ":")) + "\n").encode("utf-8")
    # O_BINARY (Windows only, for the tests there) keeps the newlines as they are.
    flags = os.O_RDWR | os.O_CREAT | os.O_APPEND | getattr(os, "O_BINARY", 0)
    fd = os.open(path, flags, 0o600)
    try:
        size = os.fstat(fd).st_size
        if size:
            # With O_APPEND every write goes to the end, wherever this read leaves the offset.
            os.lseek(fd, size - 1, os.SEEK_SET)
            if os.read(fd, 1) != b"\n":
                line = b"\n" + line
        os.write(fd, line)
    finally:
        os.close(fd)


def capture_problem(event, step, code, folder, fallback):
    """Give the page a reason for missing volumes. Keep the general warning for other items."""
    if step == "extras":
        manifest = backup.read_json(folder / "extras/manifest.json") or {}
        bad = [
            i for i in manifest.get("Items", []) if i["Status"] in ("FAILED", "PARTIAL", "NOT RUN")
        ]
        for item in bad:
            if item.get("DockerProblem"):
                event(
                    "message",
                    step=step,
                    code="docker-volumes-left-out",
                    details={"reason": item["DockerProblem"]},
                )
                if len(bad) == 1:
                    return
    event("message", step=step, code=fallback, details={"exitCode": code})


def read_job_events(path, since=0):
    """The events from line `since` on: (raw, events, next). raw holds each one's JSON text as
    written, events the same parsed, and next the line to ask for next time. A last line without
    its newline is still being written, so it waits for the next read; a line that isn't an event
    (one a killed job left unfinished) is skipped."""
    since = max(0, since)
    raw, events = [], []
    try:
        text = Path(path).read_bytes().decode("utf-8", "replace")
    except OSError:
        return raw, events, since
    lines = text.split("\n")
    complete = len(lines) - 1
    for line in lines[since:complete]:
        line = line.rstrip("\r")
        try:
            e = json.loads(line)
        except ValueError:
            continue
        if not isinstance(e, dict) or not e.get("type"):
            continue
        raw.append(line)
        events.append(e)
    return raw, events, max(since, complete)


def read_job(folder):
    """What a job was asked to do, or None when that record can't be read."""
    try:
        job = json.loads((Path(folder) / "job.json").read_text(encoding="utf-8-sig"))
    except (OSError, ValueError):
        return None
    if not isinstance(job, dict) or not JOB_ID.match(str(job.get("id") or "")):
        return None
    return job


def write_job(folder, job):
    Path(folder).mkdir(mode=0o700, parents=True, exist_ok=True)
    (Path(folder) / "job.json").write_text(json.dumps(job, indent=2), encoding="utf-8")


def job_status(events):
    """A job's status from its events: running until a job-finished event says how it ended. A
    Restore that stopped for Windows to restart is waiting for it (restart), as lib/Jobs.ps1 says;
    a Restore on Linux never does."""
    end = next((e for e in reversed(events) if e.get("type") == "job-finished"), None)
    if not end:
        return "running"
    if end.get("ok"):
        return "finished"
    if end.get("code") == "job-stopped":
        return "stopped"
    if end.get("code") == "restore-restart-needed":
        return "restart"
    return "failed"


def job_dir(job_id):
    if not JOB_ID.match(str(job_id or "")):
        return None
    folder = jobs_root() / job_id
    return folder if read_job(folder) else None


def job_dirs():
    """Every job's folder whose record can be read, newest first."""
    root = jobs_root()
    if not root.is_dir():
        return []
    return sorted(
        (p for p in root.iterdir() if p.is_dir() and JOB_ID.match(p.name) and read_job(p)),
        # The suffix of a job id is random. Open and Restore can start in the same second.
        key=lambda p: (p.name[:15], (p / "job.json").stat().st_mtime_ns),
        reverse=True,
    )


def remove_staging(folder):
    """Removes a job's staging folder, an unencrypted copy of what it worked on."""
    shutil.rmtree(Path(folder) / "staging", ignore_errors=True)


COPY_JOBS = ("open", "restore")


def close_ended_job(folder, code, details=None):
    """Records how a job that ended without saying so ended (`code`, a job-finished message), and
    clears what it left behind: its staging folder, a Back up's part-written Backup and, for a
    Restore ended part-way through unpacking, the half copy, which is unencrypted and of no use.
    Does nothing for a job that already said how it ended, and says whether it recorded the end."""
    job = read_job(folder) or {}
    path = events_path(folder)
    _, events, _ = read_job_events(path)
    if any(e.get("type") == "job-finished" for e in events):
        return False
    remove_staging(folder)
    # A Back up ended before it finished packing leaves part of a Backup, which nothing could open.
    finished = {e.get("step"): e for e in events if e.get("type") == "step-finished"}
    pack = finished.get("pack", {})
    packed = pack.get("ok")
    saved = pack.get("details", {})
    if job.get("kind") == "backup" and packed and saved.get("path"):
        details = {**(details or {}), "path": saved["path"]}
        if saved.get("copyTo") and not finished.get("copy", {}).get("ok"):
            details["copyTo"] = saved["copyTo"]
            # SIGTERM normally unwinds copy_backup. After a hard kill, remove only files
            # that the copy created exclusively, never a later collision by name.
            created = [e["details"] for e in events if e.get("type") == "copy-created"]
            if "copy" not in finished and created:
                dest = Path(saved["copyTo"])
                names = {c["name"] for c in created}
                for file in backup.backup_files(dest, job["name"]):
                    if file.name in names:
                        with contextlib.suppress(OSError):
                            file.unlink()
                if created[0]["madeFolder"]:
                    with contextlib.suppress(OSError):
                        dest.rmdir()
    if job.get("kind") == "backup" and not packed and job.get("destination") and job.get("name"):
        if Path(job["destination"]).is_dir():
            for f in backup.backup_files(job["destination"], job["name"]):
                Path(f).unlink(missing_ok=True)
    if job.get("kind") in COPY_JOBS and job.get("backup"):
        copy = backup.unpack_folder(job["backup"])
        marker = backup.read_marker(copy)
        if marker and marker.get("from") == job["backup"] and marker.get("complete") is False:
            shutil.rmtree(copy, ignore_errors=True)
    add_job_event(path, "job-finished", code=code, details=details, ok=False)
    return True
