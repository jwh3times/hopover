"""A stand-in for scan.py, for linux/tests/test_api.py, as tests/fixtures/Stub-Scan.ps1 is for
Measure-Backup.ps1: scan.py's parameters, and events written the way it writes them. It "finds" a
Linux PC with one app (Firefox, a Flatpak), a secret environment variable (GH_TOKEN), Git's config
(25 bytes, for Customize's file viewer) and one dev folder of 2 MB, dev-folder-notes: so the groups
found are Apps, Settings and Developer tools."""

import argparse
import json
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2]))

import jobs  # noqa: E402

ap = argparse.ArgumentParser()
ap.add_argument("--destination", required=True)
ap.add_argument("--steps", default="all")
ap.add_argument("--data")
ap.add_argument("--event-log")
args = ap.parse_args()
out = Path(args.destination)
data = out / "data"


def write(path, value):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(value, indent=2) + "\n", encoding="utf-8")


for step in ("catalog", "settings", "extras"):
    jobs.add_job_event(args.event_log, "step-started", step=step)
    if step == "catalog":
        write(
            data / "apps.json",
            {"apps": [{"catalogKey": "Mozilla.Firefox", "flatpak": "org.mozilla.firefox"}]},
        )
    elif step == "settings":
        write(
            data / "settings" / "windows" / "env-user.json",
            {"Variables": {}, "SecretNames": ["GH_TOKEN"]},
        )
        gitconfig = data / "settings" / "dev" / "gitconfig"
        gitconfig.parent.mkdir(parents=True, exist_ok=True)
        gitconfig.write_text("[core]\n\tautocrlf = input\n", encoding="utf-8", newline="\n")
    else:
        item = {
            "Name": "dev-folder-notes",
            "Kind": "files",
            "File": "dev-folder-notes.zip",
            "RestoreTo": "~/dev/",
            "Admin": False,
            "Files": 3,
            "SizeMB": 2.0,
            "Bytes": 2097152,
            "Status": "listed",
            "Note": "folder not in git",
        }
        write(
            out / "extras" / "manifest.json",
            {"Computer": "stub", "Updated": "2026-12-12 09:00", "Items": [item]},
        )
    jobs.add_job_event(args.event_log, "step-finished", step=step, ok=True)
jobs.add_job_event(
    args.event_log, "job-finished", ok=True, code="scan-made", details={"path": str(out)}
)
