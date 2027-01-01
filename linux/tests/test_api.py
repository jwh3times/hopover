"""Tests for linux/hopover_server.py, Hopover's page server on Linux (seam 2 of spec #12).

The shared cases in tests/api-cases.json (those for every server, and those for Linux) run against
a real server, one per case, for a user with nothing on record: their own HOME and XDG folders
inside a temporary folder, and a folder of Backups it looks in instead of the drives. The rules a
case follows are in that file's $comment; tests/Api.Tests.ps1 runs the same cases against
Hopover.ps1. The tests after them are this server's own.

python -m unittest discover -s linux/tests

The server is Linux's, and its Restore runs restore_linux.py, so these run on Linux only, with a
7-Zip (7z, 7zz or 7za) on PATH. Without one they are skipped, except in CI, where they fail: CI's
Linux runner installs the 7zip package.
"""

import contextlib
import fnmatch
import json
import math
import os
import random
import re
import shutil
import signal
import subprocess
import sys
import tempfile
import threading
import time
import unittest
import unittest.mock
import urllib.error
import urllib.parse
import urllib.request
import uuid
import zipfile
from pathlib import Path
from types import SimpleNamespace

ROOT = Path(__file__).resolve().parents[2]
LINUX = ROOT / "linux"
sys.path.insert(0, str(LINUX))

import backup  # noqa: E402
import ready  # noqa: E402
import test_ready  # noqa: E402

CASES = json.loads((ROOT / "tests" / "api-cases.json").read_text(encoding="utf-8"))["cases"]
LINUX_CASES = [c for c in CASES if not c.get("os") or "linux" in c["os"]]
SERVER = LINUX / "hopover_server.py"
STUB_RESTORE = Path(__file__).resolve().parent / "fixtures" / "stub_restore_linux.py"
STUB_BACKUP = Path(__file__).resolve().parent / "fixtures" / "stub_backup_job.py"
STUB_SCAN = Path(__file__).resolve().parent / "fixtures" / "stub_scan.py"
PASSWORD = "correct horse battery"
SEVEN_ZIP = backup.find_seven_zip()


def needs_linux_and_seven_zip():
    if not sys.platform.startswith("linux"):
        raise unittest.SkipTest("the Linux page server's tests run on Linux")
    if not SEVEN_ZIP:
        if os.environ.get("CI"):
            raise RuntimeError("No 7-Zip on this runner: CI installs the 7zip package.")
        raise unittest.SkipTest("no 7-Zip on PATH: install the 7zip package")


def make_fixture_backup(folder):
    """The Backup the Restore cases restore, as tests/Api.Tests.ps1 makes it on Windows: a
    version-1 Backup (password PASSWORD) holding the exports under data/ and two app-data items,
    app-fixture and app-waiting. 7-Zip gets the password on its command line, fine in a test."""
    stage = Path(folder) / "fixture-staging"
    (stage / "data" / "settings" / "dev").mkdir(parents=True)
    (stage / "extras").mkdir()
    created = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())
    (stage / "hopover.json").write_text(
        f'{{ "formatVersion": 1, "hopoverVersion": "v0.9.0", "created": "{created}", '
        '"sourceOs": "windows", "computerName": "FIXTURE-PC", "encrypted": true, '
        '"includesPasswordsAndKeys": false, "captured": ["settings", "extras"], '
        '"groups": ["settings"], "apps": [] }',
        encoding="utf-8",
    )
    (stage / "data" / "settings" / "dev" / "gitconfig").write_text(
        "[user]\n\tname = Fixture User\n", encoding="utf-8"
    )
    (stage / "data" / "restore-plan.json").write_text(
        json.dumps({"SkipSteps": [], "Skip": {"extras": ["files-pictures"]}}), encoding="utf-8"
    )
    items = []
    for folder_name in ("Documents", "Pictures"):
        name = "files-" + folder_name.lower()
        with zipfile.ZipFile(stage / "extras" / f"{name}.zip", "w") as z:
            z.writestr("keepsake.txt", "fixture contents")
        items.append({"Name": name, "File": f"{name}.zip", "Folder": folder_name, "Status": "ok"})
    for name, to in (
        ("app-fixture", "%LOCALAPPDATA%\\FixtureApp"),
        ("app-waiting", "%LOCALAPPDATA%\\NotInstalled\\Data"),
    ):
        with zipfile.ZipFile(stage / "extras" / f"{name}.zip", "w") as z:
            z.writestr("FixtureApp/settings.txt", "fixture settings\n")
        items.append(
            {
                "Name": name,
                "File": f"{name}.zip",
                "Status": "ok",
                "Kind": "folder",
                "Admin": False,
                "RestoreTo": to,
            }
        )
    (stage / "extras" / "manifest.json").write_text(json.dumps({"Items": items}), encoding="utf-8")
    archive = Path(folder) / ("Fixture PC" + backup.SUFFIX)
    cmd = [SEVEN_ZIP, "a", "-t7z", "-sccUTF-8", "-bd", "-y", f"-p{PASSWORD}", "-mhe=on"]
    r = subprocess.run(
        [*cmd, str(archive), "*"],
        cwd=stage,
        env=dict(os.environ, LC_ALL="C.UTF-8"),
        capture_output=True,
        stdin=subprocess.DEVNULL,
    )
    if r.returncode != 0:
        raise RuntimeError(r.stdout.decode("utf-8", "replace"))
    return archive


def ready_probe(probe, backups):
    """Give each drive in a shared case a disk of its own. The fixture is on 'here'."""
    drives = []
    for disk in probe["drives"]:
        label = disk["label"]
        drives.append(
            {
                "device": "sd" + chr(97 + len(drives)),
                "id": disk["letter"],
                "name": f"{label} SSD",
                "sizeBytes": disk["sizeBytes"],
                "system": disk["system"],
                "removable": disk["removable"],
                "volumes": [{"label": label, "folder": "/", "fileSystem": "ext4"}],
            }
        )
    here = next(d for d in drives if d["id"] == "data-id")
    synced = probe["syncedFolders"]
    return {
        **probe,
        "drives": drives,
        "systemKnown": True,
        "copies": [
            {
                "path": str(backups / "Fixture PC.hopover.7z"),
                "kind": "disk",
                "disks": [here["device"]],
                "fileSystem": "ext4",
                "encrypted": False,
                "synced": synced[0]["service"] if synced else None,
            }
        ],
        "installerMedia": [d["name"] for d in drives if d["removable"] and probe["installerMedia"]],
    }


def matches(expected, actual):
    """Does `actual` hold `expected`? The rules are in api-cases.json's $comment."""
    if expected is None:
        return actual is None
    if isinstance(expected, dict):
        return isinstance(actual, dict) and all(
            matches(v, actual.get(k)) for k, v in expected.items()
        )
    if isinstance(expected, list):
        items = actual if isinstance(actual, list) else ([] if actual is None else [actual])
        if not expected:
            return not items
        i = 0
        for e in expected:
            while i < len(items) and not matches(e, items[i]):
                i += 1
            if i >= len(items):
                return False
            i += 1
        return True
    if isinstance(expected, str):
        if actual is None or isinstance(actual, (dict, list)):
            return False
        return fnmatch.fnmatchcase(str(actual), expected)
    if isinstance(expected, bool):
        return isinstance(actual, bool) and actual == expected
    return actual is not None and not isinstance(actual, bool) and actual == expected


def expand(step, values):
    """A step with every {name} filled in, as JSON text so each string is escaped once."""
    text = json.dumps(step)
    for k, v in values.items():
        text = text.replace("{" + k + "}", json.dumps(str(v))[1:-1])
    return json.loads(text)


def json_path(value, path):
    """A dotted path into JSON; a number picks an array's item."""
    for part in path.split("."):
        value = value[int(part)] if part.isdigit() else value[part]
    return value


class ServerTest(unittest.TestCase):
    """A user with nothing on record, and the server run for them."""

    @classmethod
    def setUpClass(cls):
        needs_linux_and_seven_zip()
        cls.tmp = Path(tempfile.mkdtemp(prefix="hopover-api-"))
        cls.fixture = make_fixture_backup(cls.tmp)

    @classmethod
    def tearDownClass(cls):
        shutil.rmtree(cls.tmp, ignore_errors=True)

    def setUp(self):
        self.servers = []
        self.addCleanup(lambda: [self.stop_server(s) for s in self.servers])

    def new_profile(self):
        d = self.tmp / uuid.uuid4().hex
        p = SimpleNamespace(
            dir=d,
            home=d / "home",
            config=d / "config",
            share=d / "share",
            state=d / "state",
            data=d / "data",
            out=d / "out",
            backups=d / "backups",
        )
        for f in (p.home, p.config, p.share, p.state, p.data, p.out, p.backups / "old"):
            f.mkdir(parents=True)
        shutil.copy(self.fixture, p.backups / "Fixture PC.hopover.7z")
        shutil.copy(self.fixture, p.backups / "old" / "renamed.7z")
        p.env = dict(
            os.environ,
            HOME=str(p.home),
            XDG_CONFIG_HOME=str(p.config),
            XDG_DATA_HOME=str(p.share),
            XDG_STATE_HOME=str(p.state),
            HOPOVER_DATA=str(p.data),
            LC_ALL="C.UTF-8",
        )
        p.env.pop("HOPOVER_OPTIONS", None)
        # Real scan/Backup jobs must never query the test machine's NetworkManager.
        nmcli = p.dir / "nmcli"
        nmcli.write_text("#!/bin/sh\nexit 127\n", encoding="utf-8")
        nmcli.chmod(0o755)
        shutil.copy(nmcli, p.dir / "lpstat")
        # Nor suggest its drives.
        shutil.copy(nmcli, p.dir / "lsblk")
        p.env["PATH"] = f"{p.dir}:{p.env['PATH']}"
        # No display, so no file dialog: Choose file... opens the page's own folder browser.
        p.env.pop("DISPLAY", None)
        p.env.pop("WAYLAND_DISPLAY", None)
        return p

    def start_server(self, profile, waits=False, backup_stub="finishes", real_scan=False):
        """hopover_server.py for that user; returns once it is serving. With `waits` its Restore
        runs a stand-in for restore_linux.py that starts a step and works on it until stopped. Its
        Back up runs a stand-in for backup_job.py that does what `backup_stub` says (the case's
        'backup'), or the real one for "real"."""
        port = random.randint(20000, 45000)
        cmd = [sys.executable, str(SERVER), "--no-browser", "--port", str(port)]
        cmd += ["--search-folder", str(profile.backups)]
        if (profile.dir / "probe.json").exists():
            cmd += ["--probe-file", str(profile.dir / "probe.json")]
        if not real_scan:
            cmd += ["--scan-script", str(STUB_SCAN)]
        if waits:
            cmd += ["--restore-script", str(STUB_RESTORE)]
        if backup_stub != "real":
            cmd += ["--backup-script", str(STUB_BACKUP)]
        log = open(profile.dir / f"server-{len(self.servers)}.log", "wb")  # noqa: SIM115
        proc = subprocess.Popen(
            cmd,
            env=dict(profile.env, HOPOVER_STUB=backup_stub),
            stdin=subprocess.DEVNULL,
            stdout=log,
            stderr=subprocess.STDOUT,
        )
        log.close()
        info = profile.state / "hopover" / "server.json"
        deadline = time.monotonic() + 30
        while time.monotonic() < deadline:
            try:
                s = json.loads(info.read_text(encoding="utf-8"))
            except (OSError, ValueError):
                s = None
            if s and s.get("pid") == proc.pid:
                server = SimpleNamespace(
                    proc=proc, base=s["url"].rstrip("/"), token=s["token"], profile=profile
                )
                self.servers.append(server)
                return server
            if proc.poll() is not None:
                self.fail(f"hopover_server.py exited with {proc.returncode} before serving.")
            time.sleep(0.1)
        proc.kill()
        self.fail("hopover_server.py did not start serving within 30 seconds.")

    def stop_server(self, server):
        """Ends the server as closing its terminal does: a hangup."""
        if server.proc.poll() is None:
            server.proc.send_signal(signal.SIGHUP)
            try:
                server.proc.wait(20)
            except subprocess.TimeoutExpired:
                server.proc.kill()
                server.proc.wait()

    def api(self, server, method, path, body=None, token=True):
        data = None if body is None else json.dumps(body).encode("utf-8")
        req = urllib.request.Request(server.base + path, data=data, method=method)
        if token:
            req.add_header("X-Token", server.token)
        if data is not None:
            req.add_header("Content-Type", "application/json")
        try:
            with urllib.request.urlopen(req, timeout=60) as r:
                status, headers, raw = r.status, dict(r.headers), r.read()
        except urllib.error.HTTPError as e:
            with e:
                status, headers, raw = e.code, dict(e.headers), e.read()
        text = raw.decode("utf-8")
        kind = (headers.get("Content-Type") or "").split(";")[0].strip()
        return SimpleNamespace(
            status=status,
            headers=headers,
            text=text,
            json=json.loads(text) if kind == "application/json" else None,
        )

    def wait_job(self, server, job, until):
        deadline = time.monotonic() + 60
        while True:
            r = self.api(server, "GET", f"/api/jobs/{job}/events?since=0").json
            if until(r) or time.monotonic() > deadline:
                return r
            time.sleep(0.25)


class ApiCases(ServerTest):
    """The shared cases, one test each (added below the class)."""

    def run_case(self, case):
        profile = self.new_profile()
        options = dict(case.get("options") or {})
        waits = case.get("helper") == "waits"
        stub = case.get("backup") or "finishes"
        values = {
            "destination": profile.out,
            "home": profile.home,
            "missing": profile.dir / "nowhere",
            "data": profile.data,
            "backups": profile.backups,
            # No 'appdata': it is Windows' LOCALAPPDATA, so a case for Linux never names it.
            "restore": profile.share / "hopover" / "restore",
            "userstep": "dev-extras",
            "os": "linux",
            "options": profile.config / "hopover" / "options.json",
            "systemError": "drive-system",
            "windows": "system-id",
            "here": "data-id",
            "hereName": "Windows SSD",
            "usb": "usb-id",
        }
        if case.get("probe"):
            probe = ready_probe(expand(case["probe"], values), profile.backups)
            backup.write_json(profile.dir / "probe.json", probe)
            if cloud := probe["cloudBackup"]:
                options.setdefault("backup", {"provider": cloud["service"]})
        if options:
            path = values["options"]
            path.parent.mkdir(parents=True, exist_ok=True)
            backup.write_json(path, options)
        server = self.start_server(profile, waits, stub)
        for n, raw in enumerate(case["steps"], 1):
            if raw.get("os") and "linux" not in raw["os"]:
                continue
            if raw.get("restart"):
                self.stop_server(server)
                server = self.start_server(profile, waits, stub)
                continue
            step = expand(raw, values)
            r = step["request"]
            request = (server, r["method"], r["path"], r.get("body"), r.get("token", True))
            res = self.api(*request)
            if "until" in step:
                deadline = time.monotonic() + 30
                while not matches(step["until"], res.json) and time.monotonic() < deadline:
                    time.sleep(0.25)
                    res = self.api(*request)
            where = f"step {n} ({r['method']} {r['path']}), which answered {res.status} {res.text}"
            expect = step["expect"]
            self.assertEqual(res.status, expect["status"], where)
            for name, pattern in (expect.get("headers") or {}).items():
                self.assertTrue(fnmatch.fnmatchcase(res.headers.get(name) or "", pattern), where)
            if "json" in expect:
                self.assertTrue(matches(expect["json"], res.json), where)
            if "text" in expect:
                self.assertTrue(fnmatch.fnmatchcase(res.text, expect["text"]), where)
            for name, path in (step.get("save") or {}).items():
                values[name] = json_path(res.json, path)
            files = step.get("files") or {}
            for f in files.get("present") or []:
                self.assertTrue(Path(f).exists(), f"{f} should exist after {where}")
            for f in files.get("absent") or []:
                self.assertFalse(Path(f).exists(), f"{f} should not exist after {where}")


def _case_test(case):
    def test(self):
        self.run_case(case)

    test.__doc__ = case["name"]
    return test


for _case in LINUX_CASES:
    _slug = re.sub(r"[^a-z0-9]+", "_", _case["name"].lower()).strip("_")
    setattr(ApiCases, f"test_{_slug}", _case_test(_case))


class ServerOwnTests(ServerTest):
    """What this server does that the shared cases don't show."""

    def children_of(self, pid):
        """The command lines of every process descended from `pid`, as text."""
        kids = {}
        for stat in Path("/proc").glob("[0-9]*/stat"):
            try:
                text = stat.read_text()
                ppid = int(text[text.rindex(")") + 2 :].split()[1])
                cmdline = (stat.parent / "cmdline").read_bytes().replace(b"\0", b" ").decode()
            except (OSError, ValueError):
                continue
            kids.setdefault(ppid, []).append((int(stat.parent.name), cmdline))
        found, todo = [], [pid]
        while todo:
            for child, cmdline in kids.get(todo.pop(), []):
                found.append((child, cmdline))
                todo.append(child)
        return found

    @staticmethod
    def still_running(pid):
        """Is the process there and not a zombie? An orphan's zombie stays listed until whoever
        adopted it reaps it, which in a container may be no one."""
        try:
            text = Path(f"/proc/{pid}/stat").read_text()
        except OSError:
            return False
        return text[text.rindex(")") + 2 :].split()[0] != "Z"

    def start_waiting_restore(self, server):
        body = {"path": str(server.profile.backups / "Fixture PC.hopover.7z"), "password": PASSWORD}
        r = self.api(server, "POST", "/api/restore", body)
        self.assertEqual(r.status, 200, r.text)
        job = r.json["job"]["id"]
        self.wait_job(
            server,
            job,
            lambda r: any(
                e["type"] == "step-started" and e.get("step") == "packages" for e in r["events"]
            ),
        )
        return job

    def open_fixture(self, server):
        path = server.profile.backups / "Fixture PC.hopover.7z"
        response = self.api(
            server, "POST", "/api/restore/open", {"path": str(path), "password": PASSWORD}
        )
        self.assertEqual(response.status, 200, response.text)
        job = response.json["job"]["id"]
        done = self.wait_job(server, job, lambda r: r["job"]["status"] != "running")
        self.assertEqual(done["job"]["status"], "finished", done)
        return path, server.profile.share / "hopover" / "restore" / "Fixture PC"

    def test_open_marks_an_archive_listing_cut_short(self):
        server = self.start_server(self.new_profile())
        _, copy = self.open_fixture(server)
        with zipfile.ZipFile(copy / "extras/files-documents.zip", "w") as z:
            for n in range(5002):
                z.writestr(f"file-{n}", "")
        shown = self.api(server, "GET", "/api/archive?over=backup&name=files-documents")
        self.assertEqual(shown.status, 200)
        self.assertIn("file-4999", shown.text)
        self.assertNotIn("file-5000", shown.text)
        self.assertTrue(shown.text.endswith("Listing truncated."))
        # The first 64 names with separators leave just one byte for the notice.
        with zipfile.ZipFile(copy / "extras/files-documents.zip", "w") as z:
            for n in range(65):
                z.writestr(f"{n:02}-" + "é" * 32766, "")
        shown = self.api(server, "GET", "/api/archive?over=backup&name=files-documents")
        self.assertEqual(shown.status, 200)
        self.assertTrue(shown.text.endswith("Listing truncated."))
        self.assertLessEqual(len(shown.text.encode()), 4 * 1024 * 1024)

    def test_open_lists_saved_volumes_and_apps_implied_by_settings(self):
        server = self.start_server(self.new_profile())
        _, copy = self.open_fixture(server)
        (copy / "data/settings/claude").mkdir()
        (copy / "data/config.json").write_text(
            json.dumps({"linux": {"extra": ["Mozilla.Firefox"]}})
        )
        volumes = copy / "extras/docker-volumes"
        volumes.mkdir()
        (volumes / "work.db.tgz").touch()
        (volumes / "notes.txt").touch()
        (volumes / "directory.tgz").mkdir()
        (volumes / "alias.tgz").symlink_to(volumes / "notes.txt")
        catalog = self.api(server, "GET", "/api/data?over=backup").json
        choices = {
            group["id"]: {i["key"] for i in group["items"]}
            for step in catalog["steps"]
            for group in step["groups"]
        }
        self.assertEqual(choices.get("docker-volumes"), {"work.db"})
        self.assertEqual(choices.get("linux-packages"), {"linux:claude-code", "Mozilla.Firefox"})
        moved = volumes.rename(copy.parent / "elsewhere")
        volumes.symlink_to(moved)
        catalog = self.api(server, "GET", "/api/data?over=backup").json
        docker = next(step for step in catalog["steps"] if step["name"] == "docker-volumes")
        self.assertEqual(docker["groups"], [])

    def test_open_keeps_todo_items_only_for_the_same_backup(self):
        profile = self.new_profile()
        server = self.start_server(profile)
        path = profile.backups / "Fixture PC.hopover.7z"
        body = {"path": str(path), "password": PASSWORD, "steps": ["dev-extras"]}
        job = self.api(server, "POST", "/api/restore", body).json["job"]["id"]
        self.wait_job(server, job, lambda r: r["job"]["status"] != "running")
        self.assertTrue((profile.share / "hopover/restore/Fixture PC" / backup.MARKER).is_file())
        self.open_fixture(server)
        first = self.api(server, "GET", "/api/state").json["todo"]
        self.assertTrue(first["items"])
        body = {"path": str(profile.backups / "old/renamed.7z"), "password": PASSWORD}
        job = self.api(server, "POST", "/api/restore/open", body).json["job"]["id"]
        self.wait_job(server, job, lambda r: r["job"]["status"] != "running")
        second = self.api(server, "GET", "/api/state").json["todo"]
        self.assertEqual(second["backup"]["name"], "renamed")
        self.assertEqual(second["items"], [])

    def test_interrupted_open_removes_only_its_own_incomplete_copy_on_restart(self):
        profile = self.new_profile()
        for index, name in enumerate(("Partial", "Complete", "Unrelated")):
            path = str(profile.backups / (name + backup.SUFFIX))
            job_id = f"20261201-101010-00000{index}"
            job = profile.state / "hopover/jobs" / job_id
            job.mkdir(parents=True)
            (job / "job.json").write_text(
                json.dumps({"id": job_id, "kind": "open", "backup": path})
            )
            copy = profile.share / "hopover/restore" / name
            copy.mkdir(parents=True)
            marker = {
                "from": path if name != "Unrelated" else "other",
                "complete": name == "Complete",
            }
            (copy / backup.MARKER).write_text(json.dumps(marker))
        server = self.start_server(profile)
        self.assertIsNone(self.api(server, "GET", "/api/state").json["openBackup"])
        root = profile.share / "hopover/restore"
        self.assertFalse((root / "Partial").exists())
        self.assertTrue((root / "Complete").exists())
        self.assertTrue((root / "Unrelated").exists())

    def test_stop_during_open_removes_the_partial_copy(self):
        profile = self.new_profile()
        # Let 7-Zip check the password, then hold extraction after the marker is written.
        wrapper = profile.dir / "7z"
        wrapper.write_text(
            f'#!/bin/sh\ncase " $* " in *" -o"*) exec sleep 60;; esac\nexec "{SEVEN_ZIP}" "$@"\n'
        )
        wrapper.chmod(0o700)
        profile.env["PATH"] = f"{profile.dir}:{profile.env['PATH']}"
        server = self.start_server(profile)
        body = {"path": str(profile.backups / "Fixture PC.hopover.7z"), "password": PASSWORD}
        result = self.api(server, "POST", "/api/restore/open", body)
        self.assertEqual(result.status, 200, result.text)
        job = result.json["job"]["id"]
        copy = profile.share / "hopover/restore/Fixture PC"
        self.wait_job(
            server,
            job,
            lambda r: (copy / backup.MARKER).exists() or r["job"]["status"] != "running",
        )
        self.assertTrue((copy / backup.MARKER).exists())
        self.assertEqual(self.api(server, "GET", "/api/data?over=backup").status, 409)
        self.assertEqual(self.api(server, "POST", "/api/restore/finish").status, 409)
        stopped = self.api(server, "POST", f"/api/jobs/{job}/stop", {"confirm": True})
        self.assertEqual(stopped.json["job"]["status"], "stopped")
        self.assertFalse(copy.exists())
        self.assertIsNone(self.api(server, "GET", "/api/state").json["openBackup"])

    def test_original_plan_survives_open_and_unplugging_the_backup(self):
        profile = self.new_profile()
        server = self.start_server(profile)
        path, _ = self.open_fixture(server)
        path.unlink()
        body = {"path": str(path), "steps": ["your-files"]}
        result = self.api(server, "POST", "/api/restore", body)
        self.assertEqual(result.status, 200, result.text)
        job = result.json["job"]["id"]
        done = self.wait_job(server, job, lambda r: r["job"]["status"] != "running")
        self.assertEqual(done["job"]["status"], "finished", done)
        self.assertFalse((profile.home / "Pictures/keepsake.txt").exists())
        self.assertEqual((profile.home / "Documents/keepsake.txt").read_text(), "fixture contents")
        self.assertIsNone(self.api(server, "GET", "/api/state").json["openBackup"])

    def test_open_catalog_lists_only_restorable_items_and_keeps_views_inside_the_copy(self):
        server = self.start_server(self.new_profile())
        _, copy = self.open_fixture(server)
        data = copy / "data"
        (data / "winget-packages.json").write_text(
            json.dumps({"Sources": [{"Packages": [{"PackageIdentifier": "Mozilla.Firefox"}]}]})
        )
        manifest = copy / "extras/manifest.json"
        saved = json.loads(manifest.read_text())
        saved["Items"][0]["Subfolders"] = [
            {"Key": "documents/Work"},
            {"Key": "documents/Gone", "LeftOut": True},
        ]
        saved["Items"].extend(
            [
                {
                    "Name": "wifi",
                    "Status": "ok",
                    "File": "wifi.zip",
                    "Networks": [{"Name": "Office"}],
                },
                {
                    "Name": "browsers",
                    "Status": "ok",
                    "File": "browsers.zip",
                    "Profiles": [{"Key": "chrome/Default"}],
                },
                {"Name": "dev-outside", "Status": "ok", "File": "../outside.zip"},
            ]
        )
        manifest.write_text(json.dumps(saved))
        with zipfile.ZipFile(copy / "outside.zip", "w") as z:
            z.writestr("hidden.txt", "private")
        (data / "link").symlink_to(manifest)
        for route in ("archive?name=dev-outside", "archive?name=missing", "file?path=link"):
            self.assertEqual(self.api(server, "GET", f"/api/{route}&over=backup").status, 404)
        catalog = self.api(server, "GET", "/api/data?over=backup").json
        keys = {
            i["key"]
            for step in catalog["steps"]
            for group in step["groups"]
            for i in group["items"]
        }
        self.assertTrue(
            {"Mozilla.Firefox", "documents/Work", "Office", "chrome/Default"} <= keys, keys
        )
        self.assertFalse({"documents/Gone", "app-fixture", "dev-outside"} & keys)

    def test_restart_rejects_an_open_copy_marked_for_a_different_backup(self):
        profile = self.new_profile()
        server = self.start_server(profile)
        _, copy = self.open_fixture(server)
        self.stop_server(server)
        (copy / backup.MARKER).write_text(json.dumps({"from": "another", "complete": True}))
        server = self.start_server(profile)
        self.assertIsNone(self.api(server, "GET", "/api/state").json["openBackup"])
        self.assertEqual(self.api(server, "GET", "/api/data?over=backup").status, 404)

    def test_open_requires_a_complete_copy_with_its_own_data_and_plan(self):
        server = self.start_server(self.new_profile())
        _, copy = self.open_fixture(server)
        marker = copy / backup.MARKER
        original = marker.read_text()
        marker.write_text(json.dumps(dict(json.loads(original), complete=False)))
        self.assertIsNone(self.api(server, "GET", "/api/state").json["openBackup"])
        marker.write_text(original)
        for part in ("data", "extras", "data/restore-plan.json", "extras/manifest.json"):
            with self.subTest(part=part):
                item = copy / part
                moved = item.rename(copy.parent / item.name)
                item.symlink_to(moved)
                try:
                    response = self.api(server, "GET", "/api/data?over=backup")
                    self.assertEqual(response.status, 404)
                finally:
                    item.unlink()
                    moved.rename(item)
        self.assertEqual(self.api(server, "GET", "/api/data?over=backup").status, 200)

    def test_opening_the_same_backup_on_another_drive_records_the_new_path(self):
        profile = self.new_profile()
        server = self.start_server(profile)
        path, _ = self.open_fixture(server)
        other = profile.backups / "old" / path.name
        shutil.copy(path, other)
        body = {"path": str(other), "password": PASSWORD}
        job = self.api(server, "POST", "/api/restore/open", body).json["job"]["id"]
        done = self.wait_job(server, job, lambda r: r["job"]["status"] != "running")
        self.assertEqual(done["job"]["status"], "finished", done)
        self.assertEqual(
            self.api(server, "GET", "/api/state").json["openBackup"],
            {"path": str(other), "name": "Fixture PC"},
        )

    def test_keeps_its_token_out_of_the_page_which_another_user_could_fetch(self):
        server = self.start_server(self.new_profile())
        page = self.api(server, "GET", "/", token=False)
        self.assertEqual(page.status, 200)
        self.assertIn("<html", page.text.lower())
        self.assertNotIn(server.token, page.text)

    def test_keeps_the_server_record_and_the_job_folders_to_this_user(self):
        profile = self.new_profile()
        self.start_server(profile)
        home = profile.state / "hopover"
        self.assertEqual((home / "server.json").stat().st_mode & 0o077, 0)
        self.assertEqual(home.stat().st_mode & 0o077, 0)

    def test_gives_a_restore_its_password_on_standard_input_never_on_its_command_line(self):
        server = self.start_server(self.new_profile(), waits=True)
        job = self.start_waiting_restore(server)
        lines = [c for _, c in self.children_of(server.proc.pid)]
        self.assertTrue(any("restore_job.py" in c for c in lines), lines)
        self.assertFalse(any("horse" in c for c in lines), lines)
        self.api(server, "POST", f"/api/jobs/{job}/stop", {"confirm": True})

    def test_ready_rejudges_both_copies_without_the_files_or_the_password(self):
        profile = self.new_profile()
        path = profile.config / "hopover/options.json"
        path.parent.mkdir(exist_ok=True)
        settings = {
            "_comment": "keep me",
            "backup": {"provider": "crashplan"},
            "linux": {"devRoot": "/work", "wipedDrives": ["id-marked"]},
        }
        backup.write_json(path, settings)
        first = profile.backups / "Fixture PC.hopover.7z"
        other = profile.backups / "old/renamed.7z"
        probe = test_ready.pc(
            [
                test_ready.place(str(first), disks=["sdb"]),
                test_ready.place(str(other), disks=["sdc"]),
            ],
            cloudBackup={"service": "crashplan", "supported": False},
        )
        backup.write_json(profile.dir / "probe.json", probe)
        server = self.start_server(profile)
        body = {"paths": [str(first), str(other)], "password": PASSWORD}
        job = self.api(server, "POST", "/api/ready", body).json["job"]["id"]
        result = self.wait_job(server, job, lambda r: r["job"]["status"] != "running")
        self.assertEqual(result["job"]["status"], "finished")
        folder = profile.state / "hopover/jobs" / job
        for name in ("job.json", "events.jsonl", "ready.json"):
            file = folder / name
            record = file.read_text(encoding="utf-8")
            self.assertNotIn(PASSWORD, record)
            self.assertNotIn('"sdb"', record)
        first.unlink()
        other.unlink()
        for disk in ("id-usb", "id-system", None):
            refused = self.api(server, "POST", "/api/ready/drive", {"id": disk, "wiped": True})
            self.assertEqual(refused.status, 400)
            error = "drive-system" if disk == "id-system" else "drive-unknown"
            self.assertEqual(refused.json["error"], error)
        for disk, wiped, expected in (("id-kept", True, False), ("id-marked", False, True)):
            view = self.api(server, "POST", "/api/ready/drive", {"id": disk, "wiped": wiped})
            self.assertEqual(view.status, 200, view.text)
            self.assertEqual(view.json["check"]["ready"], expected)
        settings["linux"]["wipedDrives"] = ["id-kept"]
        self.assertEqual(backup.read_json(path), settings)
        settings["backup"]["provider"] = "none"
        backup.write_json(path, settings)
        check = self.api(server, "GET", "/api/ready").json["check"]
        self.assertFalse(check["ready"])
        self.assertIn("no-cloud-backup", [r["code"] for r in check["results"]])

    def test_ready_can_be_stopped_during_7zip_and_keeps_its_password_off_the_command_line(self):
        profile = self.new_profile()
        # Like the real 7-Zip, this starts in its own session, outside the job's process group.
        seven = profile.dir / "7z"
        seven.write_text("#!/bin/sh\nexec sleep 20\n", encoding="utf-8")
        seven.chmod(0o755)
        path = str(profile.backups / "Fixture PC.hopover.7z")
        backup.write_json(
            profile.dir / "probe.json", test_ready.pc([test_ready.place(path, disks=["sdc"])])
        )
        server = self.start_server(profile)
        body = {"paths": [path], "password": PASSWORD}
        job = self.api(server, "POST", "/api/ready", body).json["job"]["id"]
        self.wait_job(
            server,
            job,
            lambda r: (
                r["job"]["status"] != "running"
                or any("sleep 20" in c for _, c in self.children_of(server.proc.pid))
            ),
        )
        children = self.children_of(server.proc.pid)
        lines = [c for _, c in children]
        self.assertTrue(any("sleep 20" in c for c in lines), lines)
        self.assertTrue(any("ready.py" in c for c in lines), lines)
        self.assertFalse(any("horse" in c for c in lines), lines)
        active = self.api(server, "GET", "/api/state").json["activeJob"]
        self.assertEqual(active["id"], job)
        self.assertEqual(active["copies"], body["paths"])
        self.assertEqual(self.api(server, "POST", "/api/ready", body).status, 409)
        self.api(server, "POST", f"/api/jobs/{job}/stop", {"confirm": True})
        view = self.api(server, "GET", "/api/ready").json
        self.assertEqual(view["latest"]["status"], "stopped")
        self.assertIsNone(view["check"])
        self.assertFalse(any(self.still_running(pid) for pid, _ in children))

    def test_room_check_uses_the_finished_scan_before_starting_capture(self):
        profile = self.new_profile()
        server = self.start_server(profile, backup_stub="real")
        scan = self.api(server, "POST", "/api/scan", {}).json["job"]["id"]
        done = self.wait_job(server, scan, lambda r: r["job"]["status"] != "running")
        self.assertEqual(done["job"]["status"], "finished", done)
        jobs = profile.state / "hopover/jobs"
        manifest = jobs / scan / "scan/extras/manifest.json"
        # A scan larger than the filesystem, without filling the test machine's disk.
        listing = json.loads(manifest.read_text(encoding="utf-8"))
        size = 1_000_000_000_000_001
        listing["Items"][0]["Bytes"] = size
        listing["Items"].extend(
            [
                {"Name": "app-ssh", "Bytes": 50, "Status": "listed"},
                {
                    "Name": "browsers",
                    "Status": "listed",
                    "Bytes": 42,
                    "Profiles": [{"Key": "chrome/Default", "Bytes": 42}],
                },
            ]
        )
        manifest.write_text(json.dumps(listing), encoding="utf-8")
        plan = {"SkipSteps": [], "Skip": {"browsers": ["chrome/Default"]}}
        self.assertEqual(self.api(server, "POST", "/api/plan", plan).status, 200)
        body = {
            "name": "Big",
            "passwordsAndKeys": False,
            "destination": str(profile.out),
            "password": PASSWORD,
            "passwordAgain": PASSWORD,
        }
        job = self.api(server, "POST", "/api/backup", body).json["job"]["id"]
        result = self.wait_job(server, job, lambda r: r["job"]["status"] != "running")
        self.assertEqual(result["job"]["status"], "failed", result)
        self.assertEqual([e["code"] for e in result["events"]], ["backup-started", "no-room"])
        details = result["events"][-1]["details"]
        self.assertEqual(details["bytes"], size)
        self.assertEqual(details["drives"][0]["needed"], 2_200_000_000_000_004)
        self.assertEqual(list(profile.out.iterdir()), [])

    def test_xdg_scan_and_saved_plan_control_the_real_backup(self):
        profile = self.new_profile()
        (profile.config / "user-dirs.dirs").write_text('XDG_DOWNLOAD_DIR="$HOME/Inbox"\n')
        inbox = profile.home / "Inbox"
        (inbox / "Old").mkdir(parents=True)
        (inbox / "note").write_bytes(b"new")
        (inbox / "Old/bill").write_bytes(b"paid")
        server = self.start_server(profile, backup_stub="real", real_scan=True)

        def run_job(route, body):
            response = self.api(server, "POST", route, body)
            self.assertEqual(response.status, 200, response.text)
            job = response.json["job"]["id"]
            done = self.wait_job(server, job, lambda r: r["job"]["status"] != "running")
            self.assertEqual(done["job"]["status"], "finished", done)

        run_job("/api/scan", {})
        catalog = self.api(server, "GET", "/api/data").json
        group = next(g for g in catalog["groups"] if g["id"] == "your-files")
        self.assertEqual((group["found"], group["size"]), (True, 7))
        plan = {
            "SkipSteps": ["docker-volumes"],
            "LinuxSkipSteps": ["docker-volumes"],
            "Skip": {"your-files": ["Downloads/Old"]},
        }
        self.assertEqual(self.api(server, "POST", "/api/plan", plan).status, 200)
        run_job(
            "/api/backup",
            {
                "name": "Papers",
                "destination": str(profile.out),
                "steps": ["extras"],
                "password": PASSWORD,
                "passwordAgain": PASSWORD,
                "passwordsAndKeys": False,
            },
        )
        run_job(
            "/api/restore/open",
            {"path": str(profile.out / "Papers.hopover.7z"), "password": PASSWORD},
        )
        listing = self.api(server, "GET", "/api/archive?over=backup&name=files-downloads")
        self.assertEqual(listing.status, 200, listing.text)
        self.assertIn("note", listing.text)
        self.assertNotIn("bill", listing.text)

    def test_suggests_the_drives_and_dropbox_as_places_to_save(self):
        profile = self.new_profile()
        (profile.home / "Dropbox").mkdir()
        (profile.home / ".dropbox").mkdir()
        info = {"personal": {"path": str(profile.home / "Dropbox")}}
        (profile.home / ".dropbox/info.json").write_text(json.dumps(info), encoding="utf-8")
        # A drive is one mounted under /media, /run/media or /mnt, which a test can't add to.
        rows = [{"label": "Disk", "mountpoints": [str(profile.out)], "hotplug": True, "rm": True}]
        asked = profile.dir / "asked"
        listing = profile.dir / "lsblk.json"
        listing.write_text(json.dumps({"blockdevices": rows}), encoding="utf-8")
        (profile.dir / "lsblk").write_text(f'#!/bin/sh\necho "$@" > "{asked}"\ncat "{listing}"\n')
        server = self.start_server(profile)
        r = self.api(server, "GET", "/api/destinations")
        self.assertEqual(r.status, 200, r.text)
        [place] = r.json["places"]
        self.assertEqual(place["path"], str(profile.home / "Dropbox" / "Hopover Backups"))
        self.assertEqual((place["kind"], place["service"]), ("synced", "dropbox"))
        self.assertGreater(place["freeBytes"], 0)
        self.assertIn("MOUNTPOINTS", asked.read_text("utf-8"))

    def test_the_real_back_up_saves_and_tests_a_second_copy(self):
        profile = self.new_profile()
        server = self.start_server(profile, backup_stub="real")
        body = {
            "name": "Twice",
            "destination": str(profile.out / "one"),
            "copyTo": str(profile.out / "two"),
            "steps": [],
            "password": PASSWORD,
            "passwordAgain": PASSWORD,
        }
        r = self.api(server, "POST", "/api/backup", body)
        self.assertEqual(r.status, 200, r.text)
        job = r.json["job"]["id"]
        done = self.wait_job(server, job, lambda r: r["job"]["status"] != "running")
        self.assertEqual(done["job"]["status"], "finished", done)
        copies = done["events"][-1]["details"]["copies"]
        self.assertEqual(
            copies, [str(profile.out / place / "Twice.hopover.7z") for place in ("one", "two")]
        )
        for path in copies:
            self.assertEqual(backup.test_backup(path, PASSWORD).result, "ok")

    def test_refuses_a_copy_where_that_backup_is_already(self):
        profile = self.new_profile()
        there = profile.backups / "Fixture PC.hopover.7z"
        whole = there.read_bytes()
        server = self.start_server(profile)
        body = {
            "name": "Fixture PC",
            "destination": str(profile.out),
            "copyTo": str(profile.backups),
            "password": PASSWORD,
            "passwordAgain": PASSWORD,
        }
        r = self.api(server, "POST", "/api/backup", body)
        self.assertEqual((r.status, r.json["error"]), (400, "backup-exists"))
        self.assertEqual(r.json["details"]["path"], str(profile.backups))
        self.assertEqual(there.read_bytes(), whole)
        self.assertEqual(list(profile.out.iterdir()), [])

    def test_gives_a_backup_its_password_on_standard_input_never_on_its_command_line(self):
        profile = self.new_profile()
        server = self.start_server(profile, backup_stub="waits")
        body = {
            "name": "Waiting PC",
            "destination": str(profile.out),
            "password": PASSWORD,
            "passwordAgain": PASSWORD,
            "passwordsAndKeys": False,
        }
        job = self.api(server, "POST", "/api/backup", body).json["job"]["id"]
        self.wait_job(server, job, lambda r: r["events"][-1]["type"] == "step-started")
        received = profile.state / "hopover" / "jobs" / job / "received.json"
        received = json.loads(received.read_text("utf-8"))
        self.assertEqual(received["stdin"], PASSWORD)
        self.assertFalse(received["keysIncluded"])
        self.assertFalse(any("horse" in a for a in received["commandLine"]))
        self.api(server, "POST", f"/api/jobs/{job}/stop", {"confirm": True})

    def test_keeps_a_backup_made_before_the_server_closed_though_the_job_had_not_said_so(self):
        profile = self.new_profile()
        server = self.start_server(profile, backup_stub="packed")
        body = {
            "name": "Packed PC",
            "destination": str(profile.out),
            "password": PASSWORD,
            "passwordAgain": PASSWORD,
        }
        job = self.api(server, "POST", "/api/backup", body).json["job"]["id"]
        self.wait_job(
            server,
            job,
            lambda r: any(
                e["type"] == "step-finished" and e.get("step") == "pack" for e in r["events"]
            ),
        )
        self.stop_server(server)
        server = self.start_server(profile, backup_stub="packed")
        self.assertEqual(self.api(server, "GET", "/api/state").json["lastJob"]["status"], "failed")
        self.assertTrue((profile.out / "Packed PC.hopover.7z").is_file())

    def test_ends_a_job_when_the_server_closes_and_says_so_when_it_starts_again(self):
        profile = self.new_profile()
        server = self.start_server(profile, waits=True)
        job = self.start_waiting_restore(server)
        kids = self.children_of(server.proc.pid)
        self.assertTrue(kids)
        self.stop_server(server)
        deadline = time.monotonic() + 20
        alive = kids
        while alive and time.monotonic() < deadline:
            alive = [(p, c) for p, c in kids if self.still_running(p)]
            time.sleep(0.2)
        self.assertEqual(alive, [], "closing the server ends its job's processes")

        server = self.start_server(profile)
        state = self.api(server, "GET", "/api/state").json
        self.assertIsNone(state["activeJob"])
        self.assertEqual(state["lastJob"]["id"], job)
        self.assertEqual(state["lastJob"]["status"], "failed")
        events = self.api(server, "GET", f"/api/jobs/{job}/events?since=0").json["events"]
        ends = [e for e in events if e["type"] == "job-finished"]
        self.assertEqual([e["code"] for e in ends], ["job-interrupted"])

    def test_ends_a_job_when_the_server_is_killed_and_says_so_when_it_starts_again(self):
        # Killed outright, the server can't stop its jobs or say they ended: its jobs end with it
        # anyway, and the next start records it.
        profile = self.new_profile()
        server = self.start_server(profile, waits=True)
        job = self.start_waiting_restore(server)
        kids = self.children_of(server.proc.pid)
        self.assertTrue(kids)
        server.proc.kill()
        server.proc.wait()
        deadline = time.monotonic() + 20
        alive = kids
        while alive and time.monotonic() < deadline:
            alive = [(p, c) for p, c in kids if self.still_running(p)]
            time.sleep(0.2)
        self.assertEqual(alive, [], "a killed server's job ends with it")

        server = self.start_server(profile)
        self.assertEqual(self.api(server, "GET", "/api/state").json["lastJob"]["status"], "failed")
        events = self.api(server, "GET", f"/api/jobs/{job}/events?since=0").json["events"]
        ends = [e["code"] for e in events if e["type"] == "job-finished"]
        self.assertEqual(ends, ["job-interrupted"])

    def test_never_deletes_a_copy_outside_its_restore_folder_on_i_m_done(self):
        # A to-do list naming a folder Hopover didn't unpack where it unpacks, marker or not.
        profile = self.new_profile()
        elsewhere = profile.home / "Fixture PC"
        elsewhere.mkdir()
        (elsewhere / backup.MARKER).write_text("{}", encoding="utf-8")
        (elsewhere / "keep.txt").write_text("mine", encoding="utf-8")
        home = profile.state / "hopover"
        home.mkdir(parents=True)
        listed = {
            "backup": {
                "name": "Fixture PC",
                "path": str(profile.backups / "Fixture PC.hopover.7z"),
            },
            "restored": "2026-11-27T09:00:00Z",
            "copy": str(elsewhere),
            "copyBytes": 4,
            "items": [],
        }
        (home / "todo.json").write_text(json.dumps(listed), encoding="utf-8")
        server = self.start_server(profile)
        r = self.api(server, "POST", "/api/restore/finish")
        self.assertEqual(r.status, 500, r.text)
        self.assertEqual(r.json["error"], "copy-not-removed")
        self.assertTrue((elsewhere / "keep.txt").exists())

    def test_says_so_on_the_page_when_restore_linux_py_ends_with_an_error(self):
        profile = self.new_profile()
        profile.env["HOPOVER_STUB_RESTORE"] = "fails"
        server = self.start_server(profile, waits=True)
        body = {"path": str(profile.backups / "Fixture PC.hopover.7z"), "password": PASSWORD}
        job = self.api(server, "POST", "/api/restore", body).json["job"]["id"]
        done = self.wait_job(server, job, lambda r: r["job"]["status"] != "running")
        problems = [e for e in done["events"] if e.get("code") == "step-problem"]
        self.assertEqual([p["details"] for p in problems], [{"exitCode": 3, "kind": "restore"}])
        self.assertEqual(done["job"]["status"], "finished", "the copy is kept to try again")

    def with_stand_in_zenity(self, profile):
        """A zenity on PATH that does what the file it returns says: choose (the renamed Backup),
        cancel, or fail to open."""
        bin_dir = profile.dir / "bin"
        bin_dir.mkdir()
        mode = profile.dir / "mode"
        (bin_dir / "zenity").write_text(
            "#!/bin/sh\n"
            f'case "$(cat {mode})" in\n'
            f"  hold) touch '{profile.dir}/opened'\n"
            "    for i in $(seq 1 400); do\n"
            f"      [ -f '{profile.dir}/release' ] && exit 1\n"
            "      sleep .05\n"
            "    done; exit 2 ;;\n"
            f"  choose) echo '{profile.backups / 'old' / 'renamed.7z'}' ;;\n"
            "  cancel) exit 1 ;;\n"
            "  *) echo 'cannot open display' >&2; exit 255 ;;\n"
            "esac\n",
            encoding="utf-8",
        )
        os.chmod(bin_dir / "zenity", 0o755)
        profile.env["PATH"] = f"{bin_dir}:{profile.env['PATH']}"
        return mode

    def poll_picker(self, server, response):
        self.assertEqual(response.status, 202)
        path = "/api/pickers/" + response.json["pending"]
        deadline = time.monotonic() + 10
        while response.status == 202 and time.monotonic() < deadline:
            time.sleep(0.05)
            response = self.api(server, "GET", path)
        self.assertEqual(response.status, 200)
        self.assertEqual(self.api(server, "GET", path).status, 404)
        return response

    def test_picker_expires_after_two_idle_minutes_or_at_shutdown(self):
        import hopover_server

        profile = self.new_profile()
        self.with_stand_in_zenity(profile).write_text("hold", encoding="utf-8")
        server = hopover_server.Hopover()
        self.addCleanup(server.stop_all)
        for shutdown in (False, True):
            with unittest.mock.patch.dict(os.environ, {"PATH": profile.env["PATH"]}):
                picker = hopover_server.Picker("zenity", str(profile.dir), "path")
            server.picker = picker
            if shutdown:
                server.stop_all()
            else:
                # At this start time, subtracting it from the deadline rounds below 120.
                picker.last_poll = 60.003
                deadline = picker.last_poll + 120
                with unittest.mock.patch.object(
                    time, "monotonic", return_value=math.nextafter(deadline, -math.inf)
                ):
                    server.expire_picker()
                self.assertIs(server.picker, picker)
                self.assertIsNone(picker.proc.poll())
                with unittest.mock.patch.object(time, "monotonic", return_value=deadline):
                    server.expire_picker()
            self.assertIsNone(server.picker)
            self.assertIsNotNone(picker.proc.poll())

    def test_picker_allows_state_job_events_and_stop_while_open(self):
        profile = self.new_profile()
        self.with_stand_in_zenity(profile).write_text("hold", encoding="utf-8")
        profile.env["DISPLAY"] = ":99"
        server = self.start_server(profile, waits=True)
        pick = self.api(server, "POST", "/api/pick-file", {})
        self.assertEqual(pick.status, 202)
        poll = "/api/pickers/" + pick.json["pending"]
        deadline = time.monotonic() + 10
        opened = profile.dir / "opened"
        while not opened.exists() and time.monotonic() < deadline:
            time.sleep(0.05)
        self.assertTrue(opened.exists())
        self.assertEqual(self.api(server, "GET", poll, token=False).status, 403)
        self.assertEqual(self.api(server, "GET", "/api/pickers/other").status, 404)
        self.assertEqual(self.api(server, "POST", "/api/pick-folder", {}).status, 409)
        self.assertEqual(self.api(server, "GET", "/api/state").status, 200)
        job = self.start_waiting_restore(server)
        events = self.api(server, "GET", f"/api/jobs/{job}/events?since=0")
        self.assertTrue(any(e["type"] == "step-started" for e in events.json["events"]))
        stopped = self.api(server, "POST", f"/api/jobs/{job}/stop", {"confirm": True})
        self.assertEqual(stopped.json["job"]["status"], "stopped")
        self.assertEqual(self.api(server, "GET", poll).status, 202)
        (profile.dir / "release").touch()
        self.assertEqual(self.poll_picker(server, pick).json, {"picker": True, "backup": None})

    def test_browses_the_folders_without_a_display_though_zenity_is_installed(self):
        profile = self.new_profile()
        self.with_stand_in_zenity(profile).write_text("choose", encoding="utf-8")
        server = self.start_server(profile)
        r = self.api(server, "POST", "/api/pick-file", {"start": str(profile.backups)})
        self.assertEqual((r.json["backup"], r.json["picker"]), (None, False))

    def test_shows_the_desktop_s_dialog_on_a_wayland_only_desktop(self):
        profile = self.new_profile()
        self.with_stand_in_zenity(profile).write_text("choose", encoding="utf-8")
        profile.env["WAYLAND_DISPLAY"] = "wayland-0"
        server = self.start_server(profile)
        r = self.api(server, "POST", "/api/pick-file", {"start": str(profile.backups)})
        r = self.poll_picker(server, r)
        chosen = str(profile.backups / "old" / "renamed.7z")
        self.assertEqual(
            (r.json["backup"] and r.json["backup"]["path"], r.json["picker"]), (chosen, True)
        )

    def test_leaves_hidden_folders_and_files_out_of_the_folder_browser(self):
        profile = self.new_profile()
        (profile.backups / ".cache").mkdir()
        shutil.copy(profile.backups / "Fixture PC.hopover.7z", profile.backups / ".secret.7z")
        server = self.start_server(profile)
        r = self.api(server, "GET", "/api/browse?path=" + urllib.parse.quote(str(profile.backups)))
        self.assertEqual(r.status, 200, r.text)
        self.assertEqual([f["name"] for f in r.json["folders"]], ["old"])
        self.assertEqual([b["name"] for b in r.json["backups"]], ["Fixture PC"])

    def test_chooses_a_file_in_the_desktop_s_dialog_and_browses_when_the_dialog_fails(self):
        profile = self.new_profile()
        mode = self.with_stand_in_zenity(profile)
        chosen = profile.backups / "old" / "renamed.7z"
        profile.env["DISPLAY"] = ":99"
        server = self.start_server(profile)
        answers = {}
        for m in ("choose", "cancel", "fails"):
            mode.write_text(m, encoding="utf-8")
            r = self.api(server, "POST", "/api/pick-file", {"start": str(profile.backups)})
            r = self.poll_picker(server, r)
            answers[m] = (r.json["backup"] and r.json["backup"]["path"], r.json["picker"])
        self.assertEqual(
            answers,
            {"choose": (str(chosen), True), "cancel": (None, True), "fails": (None, False)},
        )

    def test_opens_the_hopover_already_running_instead_of_starting_a_second_one(self):
        profile = self.new_profile()
        server = self.start_server(profile)
        record = (profile.state / "hopover" / "server.json").read_text(encoding="utf-8")
        r = subprocess.run(
            [sys.executable, str(SERVER), "--no-browser", "--port", "1"],
            env=profile.env,
            capture_output=True,
            text=True,
            timeout=60,
        )
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertIn(f"already running: {server.base}/", r.stdout)
        self.assertEqual(
            (profile.state / "hopover" / "server.json").read_text(encoding="utf-8"), record
        )


class SplitBackupNameTests(unittest.TestCase):
    """Run the Linux page's POST handler in process so the drive can ignore case on any OS."""

    def check_collision(self, *, copy, number):
        import hopover_server

        with tempfile.TemporaryDirectory() as tmp:
            save = Path(tmp) / "save"
            save.mkdir()
            folder = Path(tmp) / "copy" if copy else save
            body = {
                "name": "Laptop",
                "destination": str(save),
                "password": PASSWORD,
                "passwordAgain": PASSWORD,
            }
            if copy:
                folder.mkdir()
                body["copyTo"] = str(folder)
            piece = folder / f"laptop.hopover.7z.{number}"
            piece.write_bytes(b"older Backup")
            is_file = Path.is_file

            # The directory lists the original spelling, but either spelling opens the piece.
            def lookup(path):
                if path.parent == folder and path.name.lower() == piece.name:
                    return is_file(piece)
                return is_file(path)

            server = hopover_server.Hopover()
            req = unittest.mock.Mock(path="/api/backup", headers={"X-Token": server.token})
            req.read_body.return_value = json.dumps(body)
            with (
                unittest.mock.patch.object(Path, "is_file", lookup),
                unittest.mock.patch.object(
                    hopover_server.jobs, "jobs_root", return_value=Path(tmp) / "jobs"
                ),
                unittest.mock.patch.object(
                    hopover_server.jobs, "new_job_id", side_effect=AssertionError("Back up started")
                ),
            ):
                server.handle(req, "POST")
            req.send_error_code.assert_called_once_with(
                400, "backup-exists", {"name": "Laptop", "path": str(folder)}
            )
            self.assertEqual(piece.read_bytes(), b"older Backup")

    def test_split_backup_case_alias_in_save_folder(self):
        self.check_collision(copy=False, number="001")

    def test_split_backup_case_alias_in_copy_folder(self):
        self.check_collision(copy=True, number="002")


class SearchPlacesTests(unittest.TestCase):
    """Where Restore finds Backups without the user browsing: the drives' top folders and their
    Hopover folders, the Downloads folder, and beside Hopover. Any OS: it reads only folders."""

    def test_finds_backups_on_the_drives_in_downloads_and_beside_hopover_and_nowhere_deeper(self):
        import hopover_server

        root = Path(tempfile.mkdtemp(prefix="hopover-places-"))
        self.addCleanup(shutil.rmtree, root, ignore_errors=True)
        home = root / "home" / "me"
        files = {
            "media/me/USB/Top.hopover.7z": True,
            "media/me/USB/Hopover/InHopover.hopover.7z": True,
            "media/me/USB/photos/Elsewhere.hopover.7z": False,
            "media/OldStick/Old.hopover.7z": True,
            "run/media/me/Disk/Hopover/Fedora.hopover.7z": True,
            "mnt/data/Mounted.hopover.7z": True,
            "mnt/data/a/b/Deep.hopover.7z": False,
            "home/me/Téléchargements/Downloaded.hopover.7z": True,
            "home/me/Downloads/NotTheDownloads.hopover.7z": False,
            "opt/tools/Beside.hopover.7z": True,
            "home/me/Dropbox/Hopover Backups/Synced.hopover.7z": True,
            "home/me/Dropbox/photos/NotSuggested.hopover.7z": False,
        }
        for rel in files:
            (root / rel).parent.mkdir(parents=True, exist_ok=True)
            (root / rel).write_bytes(b"x")
        (home / ".dropbox").mkdir()
        (home / ".dropbox" / "info.json").write_text(
            json.dumps({"personal": {"path": str(home / "Dropbox")}}), encoding="utf-8"
        )
        (home / ".config").mkdir(parents=True)
        (home / ".config" / "user-dirs.dirs").write_text(
            '# written by xdg-user-dirs-update\nXDG_DOWNLOAD_DIR="$HOME/Téléchargements"\n',
            encoding="utf-8",
        )
        env = {"HOME": str(home), "USERPROFILE": str(home), "XDG_CONFIG_HOME": ""}
        with unittest.mock.patch.dict(os.environ, env):
            places = hopover_server.search_places(root / "opt" / "tools" / "Hopover", root)
            found = {b.name for b in hopover_server.find_in_places(places)}
        expected = {Path(rel).name[: -len(backup.SUFFIX)] for rel, ok in files.items() if ok}
        self.assertEqual(found, expected)


class FileViewTests(unittest.TestCase):
    """What Customize's viewer shows of a scan's data folder (GET /api/file), as lib/Plan.ps1
    serves it on Windows: a file inside the folder, never one under a .git folder, nor one a path
    or a link takes outside it, and none too large to show. Any OS: it reads only files."""

    def setUp(self):
        import hopover_server

        self.view = hopover_server.view_file
        self.root = Path(tempfile.mkdtemp(prefix="hopover-view-"))
        self.addCleanup(shutil.rmtree, self.root, ignore_errors=True)
        self.data = self.root / "scan" / "data"
        (self.data / "settings" / "dev").mkdir(parents=True)
        (self.data / "settings" / "dev" / "gitconfig").write_text(
            "[core]\n\tautocrlf = input\n", encoding="utf-8", newline="\n"
        )
        (self.data / ".git").mkdir()
        (self.data / ".git" / "config").write_text("[remote]\n", encoding="utf-8")
        (self.root / "scan" / "secret.txt").write_text("not for the page\n", encoding="utf-8")

    def test_shows_a_file_of_the_data_folder(self):
        self.assertEqual(
            self.view(self.data, "settings/dev/gitconfig"), (200, "[core]\n\tautocrlf = input\n")
        )

    def test_shows_a_file_saved_with_a_byte_order_mark_without_it(self):
        (self.data / "settings" / "bom.json").write_bytes(b'\xef\xbb\xbf{ "a": 1 }')
        self.assertEqual(self.view(self.data, "settings/bom.json"), (200, '{ "a": 1 }'))

    def test_finds_nothing_outside_the_data_folder_under_git_or_that_is_not_a_file(self):
        for rel in (
            "",
            "../secret.txt",
            "settings/../../secret.txt",
            str(self.root / "scan" / "secret.txt"),
            ".git/config",
            "settings/.git/../../.git/config",
            "settings/dev",
            ".",
            "settings/missing.json",
            "settings/\x00",
        ):
            with self.subTest(rel=rel):
                self.assertEqual(self.view(self.data, rel), (404, "Not found"))

    @unittest.skipUnless(sys.platform.startswith("linux"), "symbolic links, as Linux makes them")
    def test_finds_nothing_a_link_in_the_data_folder_points_at_outside_it(self):
        (self.data / "settings" / "link.txt").symlink_to(self.root / "scan" / "secret.txt")
        self.assertEqual(self.view(self.data, "settings/link.txt"), (404, "Not found"))

    @unittest.skipUnless(sys.platform.startswith("linux"), "named pipes, as Linux makes them")
    def test_finds_nothing_that_is_a_pipe_without_waiting_on_it(self):
        # Reading a named pipe waits for a writer, so the viewer must refuse it, not read it.
        pipe = self.data / "settings" / "pipe"
        os.mkfifo(pipe)
        answer = []
        reader = threading.Thread(
            target=lambda: answer.append(self.view(self.data, "settings/pipe")), daemon=True
        )
        reader.start()
        reader.join(5)
        if reader.is_alive():
            # It waits on the pipe: open and close it for writing, so the read ends.
            with contextlib.suppress(OSError):
                os.close(os.open(pipe, os.O_WRONLY | os.O_NONBLOCK))
            reader.join(5)
        self.assertEqual(answer, [(404, "Not found")], "view_file read the pipe")

    def test_refuses_a_file_too_large_to_show_and_shows_one_of_4_mb_exactly(self):
        # lib/Plan.ps1 refuses a file over 4 MB (-gt 4MB), so one of 4 MB exactly is shown.
        for size, status in ((4 * 1024 * 1024 + 1, 413), (4 * 1024 * 1024, 200)):
            with self.subTest(size=size):
                big = self.data / "settings" / "big.json"
                with big.open("wb") as f:
                    f.truncate(size)
                self.assertEqual(self.view(self.data, "settings/big.json")[0], status)


class StringTableTests(unittest.TestCase):
    """Every message code the Linux server, its Restore and restore_linux.py send is worded in the
    page's one string table, as tests/Api.Tests.ps1 checks for the Windows scripts."""

    PATTERNS = (
        r'\bcode="([a-z][a-z-]+)"',
        r'"code": "([a-z][a-z-]+)"',
        r'send_error_code\(\s*\d+,\s*"([a-z][a-z-]+)"',
        r'return \w+, \("([a-z][a-z-]+)"',
        r'close_ended_job\(\s*[\w.]+,\s*"([a-z][a-z-]+)"',
        r'\.todo\(\s*"([a-z][a-z-]+)"',
    )

    def test_words_every_message_code_the_linux_scripts_send(self):
        page = (ROOT / "ui" / "index.html").read_text(encoding="utf-8")
        codes = set(ready.WORDS) | {"rule-" + name for name in ready.RULE_NAMES}
        for f in (
            "hopover_server.py",
            "ready.py",
            "backup_job.py",
            "restore_job.py",
            "restore_linux.py",
            "jobs.py",
        ):
            text = (LINUX / f).read_text(encoding="utf-8")
            for p in self.PATTERNS:
                codes.update(re.findall(p, text))
        self.assertGreater(len(codes), 25)
        for c in sorted(codes):
            self.assertIn(f"'{c}':", page, f"the code {c}")

    def test_words_every_way_a_backup_can_fail_to_open_which_a_restore_reports(self):
        # restore_job.py reports backup.read_manifest's result as backup-<result>.
        page = (ROOT / "ui" / "index.html").read_text(encoding="utf-8")
        job = (LINUX / "restore_job.py").read_text(encoding="utf-8")
        self.assertIn('code=f"backup-{checked.result}"', job)
        for r in ("wrong-password", "password-needed", "missing", "damaged", "newer"):
            self.assertIn(f"'backup-{r}':", page, f"read_manifest's result {r}")


if __name__ == "__main__":
    unittest.main()
