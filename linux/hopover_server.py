"""hopover_server.py: Hopover's page on Linux, in your browser: the same page (ui/index.html) and
the same API as Hopover.ps1 serves on Windows (tests/api-cases.json is the contract both pass).
hopover.sh starts it; on its own:

    python3 linux/hopover_server.py
    python3 linux/hopover_server.py --port 8800 --no-browser

Back up first looks through this PC (scan.py, a job of its own) for the groups and items a Back up
would hold, which its "What to back up" and Customize show and turn off in the restore plan
(plan.py), and suggests places to save (probe.py): mounted drives and Dropbox. Then it makes a
Backup of this PC with its password, and a second copy when asked, as a job in a child process
(backup_job.py), leaving out what the plan turns off. Check I'm ready runs ready.py as a job
and judges its saved results again when the user marks a disk. Restore lists the Backups it finds on
mounted drives (/media, /run/media, /mnt), in Dropbox's Hopover Backups folder, in the Downloads
folder (XDG_DOWNLOAD_DIR, else ~/Downloads) and beside Hopover's folder (or one chosen in a file
dialog, or in the page's own folder browser where there is none). Open unpacks a Backup for Customize. Restore uses that copy
and its plan. Both run as jobs (restore_job.py): closing the browser tab doesn't stop a job, and opening the page
again reconnects to it; a confirmed Stop on the page, or closing this terminal, ends it. What's
left for you to do is a to-do list the page shows every time Hopover opens, until each item is
ticked (todo.py).

The page is served on http://127.0.0.1 only, and every API request has to carry a token that
changes each run, so other sites in the browser can't use it. The server makes no network request
of its own.

Options:
    --port n            first port to try (default 8765; the next ten are tried after it)
    --no-browser        don't open the page
    --search-folder     for tests: look for Backups in this folder (two folders deep) instead of
                        the drives and your folders
    --restore-script    for tests: the script a Restore runs in place of restore_linux.py
    --backup-script     for tests: the script a Back up runs in place of backup_job.py
    --scan-script       for tests: the script a scan runs in place of scan.py
    --probe-file        for tests: the Ready check's system probe

Standard library only, Python 3.10+. Run it as your normal user, not with sudo.
"""

import argparse
import contextlib
import ctypes
import json
import os
import re
import secrets
import shutil
import signal
import socket
import subprocess
import sys
import tempfile
import time
import webbrowser
import zipfile
from datetime import date, datetime, timezone
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path
from urllib.parse import parse_qs, urlsplit

import backup
import export_settings
import jobs
import plan
import probe
import ready
import restore_linux
import todo

HERE = Path(__file__).resolve().parent
TOOL = HERE.parent
PAGE = TOOL / "ui" / "index.html"
RESTORE_JOB = HERE / "restore_job.py"
BACKUP_JOB = HERE / "backup_job.py"
SCAN_JOB = HERE / "scan.py"
READY_JOB = HERE / "ready.py"
# Customize's part of the page API (Hopover.ps1 serves lib/Plan.ps1's), and the method each takes.
# Only an open Backup has the archives needed for Preview restore.
PLAN_ROUTES = {
    "/api/data": "GET",
    "/api/file": "GET",
    "/api/archive": "GET",
    "/api/dryrun": "POST",
    "/api/plan": "POST",
    "/api/plan/group": "POST",
}
# The largest file Customize's viewer shows, as lib/Plan.ps1's.
VIEW_LIMIT = 4 * 1024 * 1024
PAGE_CSP = (
    "default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; "
    "connect-src 'self'; img-src data:; base-uri 'none'; form-action 'none'"
)
JOB_ROUTE = re.compile(r"^/api/jobs/([^/]+)/(events|stop)$")
# What a Backup's name can't hold, as on Windows, where the Backup may be opened: the characters
# Windows refuses in a file name, a dot at either end, and a name Windows keeps for a device.
BAD_NAME_CHARS = re.compile(r'[\\/:*?"<>|\x00-\x1f]')
DEVICE_NAME = re.compile(r"^(con|prn|aux|nul|com[0-9]|lpt[0-9])$", re.IGNORECASE)


def save_settings(path, settings):
    """Replace the file only after the whole update is on disk."""
    path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    with tempfile.TemporaryDirectory(dir=path.parent) as folder:
        tmp = Path(folder) / path.name
        backup.write_json(tmp, settings)
        tmp.chmod(0o600)
        tmp.replace(path)


def computer_name():
    return socket.gethostname().split(".")[0] or "linux"


def hopover_version():
    """The release this is (lib/version.txt, stamped in a release zip), or git's description of
    a clone, as lib/Backup.ps1's Get-HopoverVersion reads it."""
    try:
        v = (TOOL / "lib" / "version.txt").read_text(encoding="utf-8").strip()
        if v and not v.startswith("$Format:"):
            return v
    except OSError:
        pass
    if (TOOL / ".git").exists() and shutil.which("git"):
        r = subprocess.run(
            ["git", "-C", str(TOOL), "describe", "--tags", "--always"],
            capture_output=True,
            text=True,
            stdin=subprocess.DEVNULL,
        )
        if r.returncode == 0:
            return r.stdout.strip()
    return ""


def mounted_drives(root="/"):
    """The folders drives are mounted on: /media/<user>/<drive> (Ubuntu, Debian), /media/<drive>,
    /run/media/<user>/<drive> (Fedora, Arch) and /mnt/<drive>. A /media/<user> folder is listed
    too, since nothing tells it from a drive mounted there."""
    r = Path(root)
    found = []
    for pattern in probe.DRIVE_FOLDERS:
        found += sorted(p for p in r.glob(pattern) if p.is_dir())
    return found


def download_folder(home):
    """The user's Downloads folder: XDG_DOWNLOAD_DIR in ~/.config/user-dirs.dirs, which a
    desktop in another language names in it, else ~/Downloads."""
    config = Path(os.environ.get("XDG_CONFIG_HOME") or home / ".config")
    try:
        text = (config / "user-dirs.dirs").read_text(encoding="utf-8")
    except OSError:
        text = ""
    m = re.search(r'^XDG_DOWNLOAD_DIR="([^"]+)"', text, re.MULTILINE)
    if m and m.group(1).startswith("$HOME/"):
        return home / m.group(1)[len("$HOME/") :]
    if m and m.group(1).startswith("/"):
        return Path(m.group(1))
    return home / "Downloads"


def search_places(started_from, root="/"):
    """Where Restore looks for Backups without the user browsing, each with how many folders down,
    as lib/Backup.ps1's Get-BackupSearchPlaces does on Windows: each mounted drive's top folder and
    its Hopover folder, the Hopover Backups folder Back up suggests in each Dropbox account, the
    Downloads folder, and Hopover's own folder and the one it is in (Hopover is written beside a
    Backup)."""
    home = Path(os.path.expanduser("~"))
    started = Path(started_from)
    places = []
    for drive in mounted_drives(root):
        places += [(drive, 0), (drive / "Hopover", 1)]
    places += [(d / probe.SYNCED_BACKUP_FOLDER, 1) for d in probe.dropbox_folders(home)]
    return places + [(download_folder(home), 2), (started, 1), (started.parent, 0)]


def save_folder(given):
    """A folder to save a Backup in, from what the user gave: its whole path, and None or the
    refusal's code and details, as Hopover.ps1's Resolve-SaveFolder does."""
    path = os.path.expandvars(os.path.expanduser(str(given or "").strip()))
    # A whole path: anything else would be taken from wherever Hopover happens to run.
    if not os.path.isabs(path):
        return path, ("destination-not-whole", {"path": path})
    path = os.path.normpath(path)
    if not backup.save_folder_ready(path):
        return path, ("destination-not-found", {"path": path})
    return path, None


def backup_entry(found):
    """A Backup as the page lists it."""
    modified = found.modified.astimezone(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    return {
        "name": found.name,
        "path": found.path,
        "size": found.size,
        "split": found.split,
        "modified": modified,
    }


def find_in_places(places):
    """Every Backup in those places, each once, newest first."""
    seen, found = set(), []
    for folder, depth in places:
        for b in backup.find_backups([folder], depth):
            real = os.path.realpath(b.path)
            if real not in seen:
                seen.add(real)
                found.append(b)
    return sorted(found, key=lambda b: b.modified, reverse=True)


def file_entry(path):
    """A file the user chose, listed as a Backup: whatever it's called (a renamed Backup keeps its
    own name), a split one's size being all its pieces."""
    st = os.stat(path)
    split = path.endswith(".001")
    size = (
        sum(p.stat().st_size for p in backup.pieces(Path(path).parent, Path(path).name[:-4]))
        if split
        else st.st_size
    )
    modified = datetime.fromtimestamp(st.st_mtime, timezone.utc)
    return backup_entry(backup.Found(backup.backup_name(path), path, size, split, modified))


def file_dialog():
    """The desktop's file dialog: zenity, or kdialog on KDE, when there is a display to show it
    on; None otherwise, and the page browses the folders itself (/api/browse)."""
    if not (os.environ.get("DISPLAY") or os.environ.get("WAYLAND_DISPLAY")):
        return None
    return next((d for d in ("zenity", "kdialog") if shutil.which(d)), None)


def file_command(dialog, start):
    if dialog == "zenity":
        cmd = ["zenity", "--file-selection", "--title=Choose a Backup"]
        cmd += [f"--filename={start.rstrip('/')}/"]
        cmd += ["--file-filter=Hopover Backups | *.hopover.7z *.hopover.7z.001"]
        cmd += ["--file-filter=7-Zip files | *.7z *.7z.001", "--file-filter=All files | *"]
    else:
        cmd = ["kdialog", "--title", "Choose a Backup", "--getopenfilename", start]
        cmd += [
            "Hopover Backups (*.hopover.7z *.hopover.7z.001)\n7-Zip files (*.7z *.7z.001)\nAll files (*)"
        ]
    return cmd


def folder_command(dialog, start):
    title = "Choose where to save the Backup"
    if dialog == "zenity":
        cmd = ["zenity", "--file-selection", "--directory", f"--title={title}"]
        cmd += [f"--filename={start.rstrip('/')}/"]
    else:
        cmd = ["kdialog", "--title", title, "--getexistingdirectory", start]
    return cmd


class Picker:
    """One native dialog per server. Only its initiating page knows the polling ID."""

    def __init__(self, dialog, start, key):
        self.key = key
        self.id = secrets.token_hex(16)
        self.last_poll = time.monotonic()
        start = start if start and os.path.isdir(start) else os.path.expanduser("~")
        command = file_command if key == "backup" else folder_command
        self.proc = subprocess.Popen(
            command(dialog, start),
            stdin=subprocess.DEVNULL,
            stdout=subprocess.PIPE,
            preexec_fn=_die_with_parent,
        )

    def close(self):
        if self.proc.poll() is None:
            # An abandoned picker must not hold up the request loop during cleanup.
            with contextlib.suppress(ProcessLookupError):
                os.killpg(self.proc.pid, signal.SIGKILL)
            self.proc.wait()
        self.proc.stdout.close()

    def result(self):
        # Exit 1 means Cancel. Other failures use the page's own folder browser.
        code = self.proc.returncode
        value = None
        if code == 0:
            # A desktop helper might keep the pipe open after the dialog exits.
            os.set_blocking(self.proc.stdout.fileno(), False)
            path = os.fsdecode(self.proc.stdout.read() or b"").removesuffix("\n")
            if self.key == "backup" and os.path.isfile(path):
                value = file_entry(path)
            elif self.key == "path" and os.path.isdir(path):
                value = path
        return {"picker": code in (0, 1), self.key: value}


def browse(text):
    """A folder as the page's own folder browser shows it, for Choose file... where there's no file
    dialog: its folders (not hidden ones) and the 7-Zip files in it, which may be renamed Backups,
    with places to jump to (home, Downloads and the mounted drives). An error code and its
    details instead, for a folder that isn't a whole path or isn't there."""
    home = Path(os.path.expanduser("~"))
    path = os.path.expandvars(os.path.expanduser(text.strip())) if text.strip() else str(home)
    if not os.path.isabs(path):
        return None, ("folder-not-whole", {"path": path})
    path = os.path.normpath(path)
    try:
        entries = sorted(os.scandir(path), key=lambda e: e.name.casefold())
    except (FileNotFoundError, NotADirectoryError):
        return None, ("folder-not-found", {"path": path})
    except OSError as e:
        return None, ("folder-not-readable", {"path": path, "reason": e.strerror or str(e)})
    folders, backups = [], []
    for e in entries:
        if e.name.startswith("."):
            continue
        with contextlib.suppress(OSError):
            if e.is_dir():
                folders.append({"name": e.name, "path": e.path})
            elif e.is_file() and e.name.lower().endswith((".7z", ".7z.001")):
                backups.append(file_entry(e.path))
    places = [{"kind": "home", "name": home.name, "path": str(home)}]
    downloads = download_folder(home)
    if downloads.is_dir():
        places.append({"kind": "downloads", "name": downloads.name, "path": str(downloads)})
    places += [{"kind": "drive", "name": d.name, "path": str(d)} for d in mounted_drives()]
    parent = os.path.dirname(path)
    listing = {
        "path": path,
        "parent": parent if parent != path else None,
        "folders": folders,
        "backups": backups,
        "places": places,
    }
    return listing, None


def view_file(root, rel):
    """A file of the scan's data folder `root` for Customize's viewer, as (status, text), with
    lib/Plan.ps1's statuses and texts for GET /api/file: only a file inside the folder, never one
    under a .git folder in it, and none over VIEW_LIMIT. Stricter than Windows' on links: a path
    a link takes outside the folder is refused, where GetFullPath there doesn't follow links."""
    not_found = (404, "Not found")
    if not rel:
        return not_found
    try:
        base = Path(root).resolve()
        full = (base / rel).resolve()
        inside = full.is_relative_to(base) and full != base
        if not inside or ".git" in full.relative_to(base).parts or not full.is_file():
            return not_found
        if full.stat().st_size > VIEW_LIMIT:
            return 413, "File too large to show"
        return 200, full.read_text(encoding="utf-8-sig", errors="replace")
    except (OSError, ValueError, RuntimeError):
        return not_found


def view_archive(folder, name):
    """List a catalog archive by item name, never by a path supplied by the page."""
    archive = plan.archive_path(folder, name)
    if archive:
        try:
            with zipfile.ZipFile(archive) as z:
                names = []
                notice = "Listing truncated."
                remaining = VIEW_LIMIT - len(notice)
                for item in z.infolist():
                    remaining -= len(item.filename.encode("utf-8")) + 1
                    if len(names) == 5000 or remaining < 0:
                        names.append(notice)
                        break
                    names.append(item.filename)
                return 200, "\n".join(names)
        except (OSError, zipfile.BadZipFile):
            pass
    return 404, "Not found"


def _die_with_parent():
    """In a job's process, before it runs: its own process group (a Stop ends all of it, and the
    terminal's Ctrl+C doesn't reach it), and an end when the server ends, however that ends."""
    os.setpgid(0, 0)
    with contextlib.suppress(OSError, AttributeError):
        ctypes.CDLL(None, use_errno=True).prctl(1, signal.SIGTERM)  # PR_SET_PDEATHSIG


class Hopover:
    """The server's state: its token, the jobs it started, and what it serves."""

    def __init__(
        self,
        search_folder=None,
        restore_script=None,
        backup_script=None,
        scan_script=None,
        probe_file=None,
    ):
        self.token = secrets.token_hex(16)
        self.picker = None
        self.running = {}  # job id -> the Popen of a job this server started
        self.search_folder = search_folder
        self.restore_script = restore_script
        self.backup_script = backup_script
        self.scan_script = scan_script
        self.probe_file = probe_file

    def expire_picker(self):
        if self.picker and time.monotonic() >= self.picker.last_poll + 120:
            self.picker.close()
            self.picker = None

    def start_picker(self, req, key, body):
        if self.picker:
            return req.send_error_code(409, "picker-busy")
        dialog = file_dialog()
        if dialog:
            start = str(body.get("start") or "") if isinstance(body, dict) else ""
            with contextlib.suppress(OSError):  # Fall back to the page browser on launch failure.
                self.picker = Picker(dialog, start, key)
        if not self.picker:
            return req.send_json({"picker": False, key: None})
        return req.send_json({"pending": self.picker.id}, 202)

    def poll_picker(self, req, picker_id):
        picker = self.picker
        if not picker or picker.id != picker_id:
            return req.send_error_code(404, "picker-missing")
        if picker.proc.poll() is None:
            picker.last_poll = time.monotonic()
            return req.send_json({"pending": picker.id}, 202)
        self.picker = None
        try:
            return req.send_json(picker.result())
        finally:
            picker.close()

    # ---------------------------------------------------------------- jobs
    def sync_job(self, folder):
        """A job's summary, once any end it didn't say is recorded: a job of this server whose
        process exited without a job-finished event, or a job of an earlier run, whose processes
        ended with it."""
        job = jobs.read_job(folder)
        if not job:
            return None
        mine = self.running.get(job["id"])
        if mine is not None and mine.poll() is not None:
            jobs.close_ended_job(folder, "job-ended", {"exitCode": mine.returncode})
            jobs.remove_staging(folder)
            del self.running[job["id"]]
        elif mine is None:
            jobs.close_ended_job(folder, "job-interrupted")
        _, events, _ = jobs.read_job_events(jobs.events_path(folder))
        summary = {
            "id": job["id"],
            "kind": job.get("kind"),
            "status": jobs.job_status(events),
            "started": job.get("started"),
            "name": job.get("name"),
            "destination": job.get("destination"),
        }
        if job.get("kind") in jobs.COPY_JOBS:
            summary["backup"] = job.get("backup")
        if job.get("kind") == "ready":
            summary["copies"] = job.get("copies")
        return summary

    def active_job(self):
        for folder in jobs.job_dirs():
            s = self.sync_job(folder)
            if s and s["status"] == "running":
                return s
        return None

    def last_job(self):
        for folder in jobs.job_dirs():
            if (jobs.read_job(folder) or {}).get("kind") not in ("scan", "open", "ready"):
                return self.sync_job(folder)
        return None

    def last_backup(self):
        """Offer the last Backup made, even if its second copy failed or was stopped."""
        kept = ("copy-failed", "job-stopped", "job-interrupted", "job-ended")
        for folder in jobs.job_dirs():
            if (jobs.read_job(folder) or {}).get("kind") != "backup":
                continue
            _, events, _ = jobs.read_job_events(jobs.events_path(folder))
            for end in reversed(events):
                if end["type"] != "job-finished" or not (end.get("ok") or end.get("code") in kept):
                    continue
                details = end.get("details") or {}
                if path := details.get("path"):
                    return {
                        "name": backup.backup_name(path),
                        "path": path,
                        "copies": details.get("copies") or [path],
                        "made": end["time"],
                    }
        return None

    def start_ready(self, req, body):
        if self.active_job():
            return req.send_error_code(409, "job-running")
        paths = body.get("paths")
        if not isinstance(paths, list) or not paths:
            return req.send_error_code(400, "backup-path-missing")
        for path in paths:
            if not isinstance(path, str) or not path or "\0" in path:
                return req.send_error_code(400, "backup-path-missing")
            if not os.path.isabs(path):
                return req.send_error_code(400, "backup-path-not-whole", {"path": path})
        copies = ready.copy_paths(paths)
        job_id = jobs.new_job_id()
        folder = jobs.jobs_root() / job_id
        name = backup.backup_name(copies[0])
        job = {
            "id": job_id,
            "kind": "ready",
            "name": name,
            "copies": copies,
            "started": jobs.now_utc(),
        }
        jobs.write_job(folder, job)
        events = jobs.events_path(folder)
        jobs.add_job_event(
            events, "job-started", code="ready-started", details={"name": name, "copies": copies}
        )
        cmd = [sys.executable, str(READY_JOB), "--event-log", str(events)]
        if self.probe_file:
            cmd += ["--probe-file", self.probe_file]
        return self.launch_job(req, folder, job, cmd + copies, body.get("password") or "")

    def ready_record(self):
        """An interrupted attempt mustn't replace the last completed check."""
        latest = None
        for folder in jobs.job_dirs():
            if (jobs.read_job(folder) or {}).get("kind") != "ready":
                continue
            job = self.sync_job(folder)
            latest = latest or job
            if job["status"] == "finished" and (record := backup.read_json(folder / "ready.json")):
                return latest, dict(record, job=job["id"], name=job["name"])
        return latest, None

    def ready_view(self, req, action=None, body=None):
        latest, record = self.ready_record()
        extra = {"latest": latest, "lastBackup": self.last_backup()}
        if not record:
            if action:
                return req.send_error_code(404, "ready-check-needed")
            return req.send_json({**extra, "check": None, "drives": []})

        options = restore_linux.load_options(os.environ.get("HOPOVER_DATA") or TOOL / "data")
        ticks = jobs.hopover_home() / "ready-confirmed.json"
        done = set((backup.read_json(ticks) or {}).get("done", []))
        if action == "drive":
            disk_id = body.get("id")
            matches = [d for d in record["probe"]["drives"] if disk_id and d["id"] == disk_id]
            if not matches or all(d["removable"] for d in matches):
                return req.send_error_code(400, "drive-unknown")
            if all(d["system"] or d["removable"] for d in matches):
                return req.send_error_code(400, "drive-system")
            marked = [i for i in ready.marked_ids(options) if i != disk_id.lower()]
            if body.get("wiped") is True:
                marked.append(disk_id)
            path = restore_linux.options_path()
            settings = restore_linux.load_json(path, {}) or {}
            settings.setdefault("linux", {})["wipedDrives"] = marked
            save_settings(path, settings)
            options.setdefault("linux", {})["wipedDrives"] = marked

        view = ready.ready_view(record, options, done)
        if action == "confirm":
            item = next((i for i in view["check"]["confirm"] if i["id"] == body.get("id")), None)
            if not item:
                return req.send_error_code(404, "confirm-not-found")
            item["done"] = body.get("done") is True
            if item["done"]:
                done.add(item["id"])
            else:
                done.discard(item["id"])
            save_settings(ticks, {"done": sorted(done)})
        return req.send_json({**extra, **view})

    def open_backup(self):
        """Recover the last successful Open until a Restore uses it or its copy goes away."""
        for folder in jobs.job_dirs():
            job = jobs.read_job(folder)
            if not job or job.get("kind") not in jobs.COPY_JOBS:
                continue
            status = self.sync_job(folder)["status"]
            if job["kind"] == "restore":
                if status in ("running", "finished"):
                    return None
            elif status == "finished":
                path = job["backup"]
                if todo.open_copy(path):
                    return {"name": job["name"], "path": path}
                return None
        return None

    def last_scan_dir(self):
        """The latest scan's folder, whatever its state, or None when this user has none."""
        return next(
            (f for f in jobs.job_dirs() if (jobs.read_job(f) or {}).get("kind") == "scan"), None
        )

    def scan_folder(self):
        """What Customize plans: the latest scan that finished, or None before one has."""
        folder = self.last_scan_dir()
        if not folder or (self.sync_job(folder) or {}).get("status") != "finished":
            return None
        return folder / "scan"

    def start_scan(self, req):
        """A scan of this PC for Back up's groups and Customize, as Hopover.ps1's Start-ScanJob
        starts it. Only the latest scan is kept: it holds the settings export (redacted)."""
        if self.active_job():
            return req.send_error_code(409, "job-running")
        for old in jobs.job_dirs():
            shutil.rmtree(old / "scan", ignore_errors=True)
        job_id = jobs.new_job_id()
        folder = jobs.jobs_root() / job_id
        job = {"id": job_id, "kind": "scan", "started": jobs.now_utc(), "name": computer_name()}
        jobs.write_job(folder, job)
        events = jobs.events_path(folder)
        jobs.add_job_event(events, "job-started", code="scan-started")
        script = self.scan_script or str(SCAN_JOB)
        cmd = [sys.executable, script, "--destination", str(folder / "scan")]
        cmd += ["--event-log", str(events)]
        try:
            proc = subprocess.Popen(cmd, stdin=subprocess.DEVNULL, preexec_fn=_die_with_parent)
        except OSError as e:
            jobs.close_ended_job(folder, "scan-failed", {"reason": str(e)})
            raise
        self.running[job_id] = proc
        print("Looking through this PC for what a Back up would hold...", flush=True)
        req.send_json({"job": self.sync_job(folder)})

    # ---------------------------------------------------------------- the plan
    def plan_request(self, req, method, path, text, body, query=""):
        """Customize's part of the page API, as lib/Plan.ps1's Invoke-PlanRequest answers it: the
        latest scan's catalog, a config file of it to view, saving the plan Customize wrote, and
        turning a group off or on."""
        if PLAN_ROUTES[path] != method:
            return req.send_error_code(405, "wrong-method")
        params = parse_qs(query)
        opened = params.get("over", [""])[0] == "backup"
        if opened:
            active = self.active_job()
            if active and active["kind"] in jobs.COPY_JOBS:
                return req.send_error_code(409, "job-running")
            current = self.open_backup()
            if not current:
                return req.send_error_code(404, "backup-not-open")
            scan_folder = backup.unpack_folder(current["path"])
            data = scan_folder / "data"
        else:
            scan_folder = self.scan_folder()
            if scan_folder is None:
                return req.send_error_code(404, "scan-needed")
            data = Path(os.environ.get("HOPOVER_DATA") or TOOL / "data")
        plan_path = data / "restore-plan.json"

        def catalog():
            return plan.scan_catalog(
                scan_folder,
                plan_path,
                dev_root=export_settings.capture_options(data).dev_root,
                computer=computer_name(),
                opened=opened,
            )

        if path == "/api/data":
            return req.send_json(catalog())
        if path == "/api/dryrun":
            if not opened:
                return req.send_error_code(404, "backup-not-open")
            # Only the report goes to the page. Never return command output or a traceback.
            with tempfile.TemporaryDirectory(prefix="hopover-preview-") as scratch:
                report = Path(scratch) / "preview.md"
                try:
                    subprocess.run(
                        [
                            sys.executable,
                            str(HERE / "restore_linux.py"),
                            "--dry-run",
                            "--data",
                            str(data),
                            "--extras",
                            str(scan_folder),
                            "--report",
                            str(report),
                        ],
                        stdin=subprocess.DEVNULL,
                        stdout=subprocess.DEVNULL,
                        stderr=subprocess.DEVNULL,
                        timeout=90,
                    )
                except subprocess.TimeoutExpired:
                    return req.send_text(504, "text/plain", "The preview took too long.")
                if not report.is_file():
                    return req.send_text(500, "text/plain", "Could not preview this Backup.")
                return req.send_text(
                    200, "text/plain; charset=utf-8", report.read_text(encoding="utf-8")
                )
        if path in ("/api/file", "/api/archive"):
            if path == "/api/file":
                status, shown = view_file(scan_folder / "data", params.get("path", [""])[0])
            elif opened:
                status, shown = view_archive(scan_folder, params.get("name", [""])[0])
            else:
                status, shown = 404, "Not found"
            kind = "text/plain; charset=utf-8" if status == 200 else "text/plain"
            return req.send_text(status, kind, shown)
        if path == "/api/plan":
            if not (isinstance(body, dict) and "SkipSteps" in body and "Skip" in body):
                return req.send_error_code(400, "plan-invalid")
            plan.save_plan_text(plan_path, text)
            print(f"Saved {plan_path}", flush=True)
            groups = catalog()["groups"]
            return req.send_json({"ok": True, "path": str(plan_path), "groups": groups})
        group = str((body or {}).get("group") or "") if isinstance(body, dict) else ""
        current_catalog = catalog()
        try:
            p = plan.set_plan_group(
                plan.read_plan(current_catalog["planText"]),
                current_catalog,
                group,
                off=body.get("off") is True,
            )
        except ValueError:
            return req.send_error_code(400, "group-unknown", {"group": group})
        p.setdefault("Note", plan.PLAN_NOTE)
        p["Updated"] = datetime.now().strftime("%Y-%m-%d %H:%M")
        saved = plan.save_plan_text(plan_path, json.dumps(p, indent=2, ensure_ascii=False))
        print(f"Saved {plan_path}", flush=True)
        groups = plan.plan_groups(current_catalog, plan.read_plan(saved))
        return req.send_json({"ok": True, "planText": saved, "groups": groups})

    def close_interrupted_jobs(self):
        for folder in jobs.job_dirs():
            self.sync_job(folder)

    def stop_all(self):
        """Ends every job this server started, as closing its terminal does."""
        if self.picker:
            self.picker.close()
            self.picker = None
        for job_id, proc in list(self.running.items()):
            stop_process(proc)
            folder = jobs.job_dir(job_id)
            if folder:
                jobs.close_ended_job(folder, "job-interrupted")
            self.running.pop(job_id, None)

    def start_restore(self, req, body, opening=False):
        if self.active_job():
            return req.send_error_code(409, "job-running")
        path = os.path.expandvars(
            os.path.expanduser(str(body.get("path") or "").strip().strip('"'))
        )
        if not path:
            return req.send_error_code(400, "backup-path-missing")
        if not os.path.isabs(path):
            return req.send_error_code(400, "backup-path-not-whole", {"path": path})
        path = os.path.normpath(path)
        from_copy = not opening and (self.open_backup() or {}).get("path") == path
        if not from_copy and not os.path.isfile(path):
            return req.send_error_code(400, "backup-missing", {"path": path})
        name = backup.backup_name(path)

        job_id = jobs.new_job_id()
        folder = jobs.jobs_root() / job_id
        job = {
            "id": job_id,
            "kind": "open" if opening else "restore",
            "started": jobs.now_utc(),
            "name": name,
            "backup": path,
        }
        jobs.write_job(folder, job)
        events = jobs.events_path(folder)
        jobs.add_job_event(
            events,
            "job-started",
            code="open-started" if opening else "restore-started",
            details={"name": name, "path": path},
        )
        cmd = [sys.executable, str(RESTORE_JOB), "--backup", path, "--event-log", str(events)]
        if opening:
            cmd.append("--open-only")
        elif from_copy:
            cmd.append("--from-copy")
        if self.restore_script:
            cmd += ["--restore-script", self.restore_script]
        # For tests, as on Windows: only these steps of the restore.
        if "steps" in body:
            cmd += ["--steps", ",".join(str(s) for s in body.get("steps") or []) + ","]
        return self.launch_job(
            req, folder, job, cmd, None if from_copy else body.get("password") or ""
        )

    def launch_job(self, req, folder, job, cmd, password):
        try:
            # The password on standard input, never on the command line.
            proc = subprocess.Popen(cmd, stdin=subprocess.PIPE, preexec_fn=_die_with_parent)
            if password is not None:
                proc.stdin.write((str(password) + "\n").encode("utf-8"))
            proc.stdin.close()
        except OSError as e:
            kind = "restore" if job["kind"] == "open" else job["kind"]
            code = kind + "-failed"
            jobs.close_ended_job(folder, code, {"reason": str(e)})
            raise
        self.running[job["id"]] = proc
        print(f"{job['kind'].capitalize()} started: {job['name']}", flush=True)
        req.send_json({"job": self.sync_job(folder)})

    def start_backup(self, req, body):
        """A Back up from the page, as Hopover.ps1's Start-BackupJob checks and starts it."""
        if self.active_job():
            return req.send_error_code(409, "job-running")
        name = str(body.get("name") or "").strip()
        password = str(body.get("password") or "")
        if not name:
            return req.send_error_code(400, "name-missing")
        if (
            BAD_NAME_CHARS.search(name)
            or name.strip(".") != name
            or DEVICE_NAME.match(name.split(".")[0].strip())
        ):
            return req.send_error_code(400, "name-invalid", {"name": name})
        if not str(body.get("destination") or "").strip():
            return req.send_error_code(400, "destination-missing")
        destination, problem = save_folder(body["destination"])
        if problem:
            return req.send_error_code(400, *problem)
        if backup.backup_name_taken(destination, name):
            return req.send_error_code(400, "backup-exists", {"name": name, "path": destination})
        copy_to = ""
        if str(body.get("copyTo") or "").strip():
            copy_to, problem = save_folder(body["copyTo"])
            if problem:
                return req.send_error_code(400, *problem)
            if backup.same_folder(copy_to, destination):
                return req.send_error_code(400, "copy-same-place", {"path": copy_to})
            if backup.backup_name_taken(copy_to, name):
                return req.send_error_code(400, "backup-exists", {"name": name, "path": copy_to})
        if len(password) < 8:
            return req.send_error_code(400, "password-too-short")
        if password != str(body.get("passwordAgain") or ""):
            return req.send_error_code(400, "passwords-differ")

        job_id = jobs.new_job_id()
        folder = jobs.jobs_root() / job_id
        job = {
            "id": job_id,
            "kind": "backup",
            "started": jobs.now_utc(),
            "name": name,
            "destination": destination,
        }
        jobs.write_job(folder, job)
        events = jobs.events_path(folder)
        jobs.add_job_event(
            events,
            "job-started",
            code="backup-started",
            details={"name": name, "destination": destination, "copyTo": copy_to},
        )
        script = self.backup_script or str(BACKUP_JOB)
        cmd = [sys.executable, script, "--destination", destination, "--name", name]
        cmd += ["--staging-dir", str(folder / "staging"), "--event-log", str(events)]
        if copy_to:
            cmd += ["--copy-to", copy_to]
        scan = self.scan_folder()
        if scan:
            cmd += ["--scan-dir", str(scan)]
        # "Include passwords and keys", ticked unless the page says false.
        if body.get("passwordsAndKeys") is False:
            cmd.append("--no-passwords-and-keys")
        # The tests' quick Backup, as on Windows; the page sends none, so every step runs.
        if "steps" in body:
            cmd += ["--steps", ",".join(str(s) for s in body.get("steps") or []) + ","]
        return self.launch_job(req, folder, job, cmd, password)

    def stop_job(self, req, folder, body):
        if not (isinstance(body, dict) and body.get("confirm") is True):
            return req.send_error_code(400, "confirm-needed")
        job = jobs.read_job(folder)
        proc = self.running.pop(job["id"], None)
        if proc is not None:
            stop_process(proc)
            if jobs.close_ended_job(folder, "job-stopped"):
                print(f"Stopped the {job.get('kind')}: {job.get('name')}", flush=True)
        req.send_json({"job": self.sync_job(folder)})

    def job_events(self, req, folder, query):
        try:
            since = int((query.get("since") or ["0"])[0])
        except ValueError:
            since = 0
        summary = self.sync_job(folder)
        raw, _, nxt = jobs.read_job_events(jobs.events_path(folder), since)
        text = (
            '{"job":'
            + json.dumps(summary, separators=(",", ":"))
            + ',"events":['
            + ",".join(raw)
            + '],"next":'
            + str(nxt)
            + "}"
        )
        req.send_text(200, "application/json; charset=utf-8", text)

    # ---------------------------------------------------------------- to-do
    def set_todo(self, req, body):
        active = self.active_job()
        restoring = bool(active and active["kind"] in jobs.COPY_JOBS)
        if not todo.set_todo_item(
            str(body.get("id") or ""), body.get("done") is True, keep_copy=restoring
        ):
            return req.send_error_code(404, "todo-not-found")
        req.send_json({"todo": todo.todo_state()})

    def finish_restore(self, req):
        active = self.active_job()
        if active and active["kind"] in jobs.COPY_JOBS:
            return req.send_error_code(409, "job-running")
        problem = todo.remove_restore_copy()
        if problem:
            return req.send_error_code(500, "copy-not-removed", {"reason": problem})
        req.send_json({"todo": todo.todo_state()})

    # ---------------------------------------------------------------- state
    def state(self):
        computer = computer_name()
        return {
            "computer": computer,
            "os": "linux",
            "version": hopover_version(),
            "suggestedName": f"{computer} {date.today().isoformat()}",
            "suggestedDestination": "",
            "activeJob": self.active_job(),
            "lastJob": self.last_job(),
            "scan": self.sync_job(scan) if (scan := self.last_scan_dir()) else None,
            "todo": todo.todo_state(),
            "openBackup": self.open_backup(),
        }

    def found_backups(self):
        places = [(Path(self.search_folder), 2)] if self.search_folder else search_places(TOOL)
        return [backup_entry(b) for b in find_in_places(places)]

    # ---------------------------------------------------------------- routing
    def handle(self, req, method):
        url = urlsplit(req.path)
        path = url.path
        # The page goes out without the token: it takes it from the address this server opened.
        if path == "/" and method == "GET":
            html = (
                PAGE.read_text(encoding="utf-8")
                .replace("__TOKEN__", "")
                .replace("__START__", "home")
            )
            return req.send_text(
                200, "text/html; charset=utf-8", html, {"Content-Security-Policy": PAGE_CSP}
            )
        if not path.startswith("/api/"):
            return req.send_text(404, "text/plain", "Not found")
        if req.headers.get("X-Token") != self.token:
            return req.send_text(403, "text/plain", "Forbidden")

        body = None
        text = ""
        if method == "POST":
            text = req.read_body()
            if text.strip():
                try:
                    body = json.loads(text)
                except ValueError:
                    return req.send_error_code(400, "not-json")

        # Customize: the latest scan's items and its config files, the plan and its groups (plan.py).
        if path in PLAN_ROUTES:
            return self.plan_request(req, method, path, text, body, url.query)

        m = JOB_ROUTE.match(path)
        if m:
            folder = jobs.job_dir(m.group(1))
            if not folder:
                return req.send_error_code(404, "job-not-found")
            if m.group(2) == "events" and method == "GET":
                return self.job_events(req, folder, parse_qs(url.query))
            if m.group(2) == "stop" and method == "POST":
                return self.stop_job(req, folder, body)
            return req.send_error_code(405, "wrong-method")

        route = f"{method} {path}"
        if route == "GET /api/ping":
            return req.send_json({"ok": True})
        if route == "GET /api/state":
            return req.send_json(self.state())
        if route == "GET /api/backups":
            return req.send_json({"backups": self.found_backups()})
        if route == "GET /api/ready":
            return self.ready_view(req)
        if route == "GET /api/destinations":
            home = os.path.expanduser("~")
            data = os.environ.get("HOPOVER_DATA") or TOOL / "data"
            marked = ready.marked_ids(restore_linux.load_options(data))
            # Bound the whole list, even when several drives have stopped responding.
            deadline = time.monotonic() + 2

            def quick(args):
                left = deadline - time.monotonic()
                if left <= 0:
                    return 127, ""
                return export_settings.run_command(args, page_timeout=left)

            return req.send_json({"places": probe.save_places(quick, home, marked=marked)})
        if route == "POST /api/pick-file":
            return self.start_picker(req, "backup", body)
        if route == "POST /api/pick-folder":
            return self.start_picker(req, "path", body)
        if route.startswith("GET /api/pickers/"):
            return self.poll_picker(req, path.removeprefix("/api/pickers/"))
        if route == "GET /api/browse":
            listing, problem = browse((parse_qs(url.query).get("path") or [""])[0])
            if problem:
                return req.send_error_code(400, *problem)
            return req.send_json(listing)
        if route in (
            "POST /api/backup",
            "POST /api/restore",
            "POST /api/restore/open",
            "POST /api/todo",
            "POST /api/ready",
            "POST /api/ready/drive",
            "POST /api/ready/confirm",
        ):
            if not isinstance(body, dict):
                return req.send_error_code(400, "not-json")
            if route == "POST /api/backup":
                return self.start_backup(req, body)
            if route == "POST /api/ready":
                return self.start_ready(req, body)
            if path.startswith("/api/ready/"):
                return self.ready_view(req, path.rsplit("/", 1)[1], body)
            if route in ("POST /api/restore", "POST /api/restore/open"):
                return self.start_restore(req, body, opening=path.endswith("/open"))
            return self.set_todo(req, body)
        if route == "POST /api/restore/finish":
            return self.finish_restore(req)
        if route == "POST /api/scan":
            return self.start_scan(req)
        return req.send_error_code(404, "not-found")


def stop_process(proc):
    """Ends a job's process group, all of it, and waits for its own process to exit."""
    with contextlib.suppress(ProcessLookupError, PermissionError):
        os.killpg(proc.pid, signal.SIGTERM)
    try:
        proc.wait(10)
    except subprocess.TimeoutExpired:
        with contextlib.suppress(ProcessLookupError, PermissionError):
            os.killpg(proc.pid, signal.SIGKILL)
        proc.wait()
    # Anything of the group still there (a step that ignored SIGTERM) goes now.
    with contextlib.suppress(ProcessLookupError, PermissionError):
        os.killpg(proc.pid, signal.SIGKILL)


def make_handler(hopover):
    class Handler(BaseHTTPRequestHandler):
        server_version = "Hopover"
        sys_version = ""

        def do_GET(self):
            self.dispatch("GET")

        def do_POST(self):
            self.dispatch("POST")

        def dispatch(self, method):
            try:
                hopover.handle(self, method)
            except (BrokenPipeError, ConnectionResetError):
                pass  # the browser dropped the connection (tab reloaded or closed)
            except Exception as e:
                print(f"Request failed: {e}", flush=True)
                with contextlib.suppress(OSError):
                    self.send_error_code(500, "server-error", {"reason": str(e)})

        def read_body(self):
            n = int(self.headers.get("Content-Length") or 0)
            return self.rfile.read(n).decode("utf-8", "replace") if n > 0 else ""

        def send_text(self, status, kind, text, headers=None):
            data = text.encode("utf-8")
            self.send_response(status)
            self.send_header("Content-Type", kind)
            self.send_header("Content-Length", str(len(data)))
            self.send_header("Cache-Control", "no-store")
            self.send_header("X-Content-Type-Options", "nosniff")
            for k, v in (headers or {}).items():
                self.send_header(k, v)
            self.end_headers()
            self.wfile.write(data)

        def send_json(self, obj, status=200):
            text = json.dumps(obj, separators=(",", ":"), ensure_ascii=False)
            self.send_text(status, "application/json; charset=utf-8", text)

        def send_error_code(self, status, code, details=None):
            """An API refusal: a message code for the page's string table, and the details that
            fill it in."""
            body = {"error": code}
            if details is not None:
                body["details"] = details
            self.send_json(body, status)

        def log_message(self, *args):
            pass  # quiet: the terminal shows what Hopover does, not every request

    return Handler


def listen(port):
    """A server on 127.0.0.1, on the first free port from `port` up."""
    for p in range(port, port + 11):
        try:
            return HTTPServer(("127.0.0.1", p), None)
        except OSError:
            continue
    raise SystemExit(f"Couldn't listen on ports {port}-{port + 10}. Pass --port with a free port.")


def open_page(url, token):
    address = f"{url}#token={token}"
    opener = shutil.which("xdg-open")
    if opener:
        subprocess.Popen(
            [opener, address],
            stdin=subprocess.DEVNULL,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            start_new_session=True,
        )
    else:
        webbrowser.open(address)


def main(argv=None):
    ap = argparse.ArgumentParser(description="Hopover's page on Linux.")
    ap.add_argument("--port", type=int, default=8765)
    ap.add_argument("--no-browser", action="store_true")
    ap.add_argument("--search-folder")
    ap.add_argument("--restore-script")
    ap.add_argument("--backup-script")
    ap.add_argument("--scan-script")
    ap.add_argument("--probe-file")
    args = ap.parse_args(argv)
    if os.geteuid() == 0 and os.environ.get("SUDO_USER"):
        print(
            "Run Hopover as your normal user (not with sudo); it asks for sudo when it needs it.",
            file=sys.stderr,
        )
        return 1

    home = jobs.ensure_home()
    record = home / "server.json"
    # One Hopover per user. A second start opens that one's page and never touches its jobs.
    import fcntl  # here, so the rest of this module (its search places) imports on any OS

    lock = open(home / "server.lock", "a")  # noqa: SIM115 - held for the server's life
    try:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except OSError:
        running = None
        deadline = time.monotonic() + 10
        while not running and time.monotonic() < deadline:
            try:
                running = json.loads(record.read_text(encoding="utf-8"))
            except (OSError, ValueError):
                running = None
            if not (running and running.get("url") and running.get("token")):
                running = None
                time.sleep(0.25)
        if running:
            print(f"Hopover is already running: {running['url']}", flush=True)
            if not args.no_browser:
                open_page(running["url"], running["token"])
            return 0
        print(
            "Hopover is already running, but its page address can't be read. Close its terminal, then start Hopover again.",
            file=sys.stderr,
        )
        return 1

    hopover = Hopover(
        args.search_folder,
        args.restore_script,
        args.backup_script,
        args.scan_script,
        args.probe_file,
    )
    hopover.close_interrupted_jobs()
    server = listen(args.port)
    server.RequestHandlerClass = make_handler(hopover)
    server.service_actions = hopover.expire_picker
    port = server.server_address[1]
    url = f"http://127.0.0.1:{port}/"
    fd = os.open(record, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w", encoding="utf-8") as f:
        json.dump(
            {"port": port, "token": hopover.token, "pid": os.getpid(), "url": url}, f, indent=2
        )

    def quit_on(signum, frame):
        raise KeyboardInterrupt

    for s in (signal.SIGHUP, signal.SIGTERM):
        signal.signal(s, quit_on)
    print(f"Hopover: {url}", flush=True)
    print(
        "Leave this terminal open while Hopover works. Closing it stops Hopover, and anything it is doing.",
        flush=True,
    )
    if not args.no_browser:
        open_page(url, hopover.token)
    try:
        server.serve_forever(poll_interval=0.3)
    except KeyboardInterrupt:
        pass
    finally:
        hopover.stop_all()
        server.server_close()
        with contextlib.suppress(OSError):
            record.unlink()
        print("Stopped.", flush=True)
    return 0


if __name__ == "__main__":
    sys.exit(main())
