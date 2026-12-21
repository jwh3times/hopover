"""scan.py: looks through this Linux PC for what a Back up would hold, and archives nothing: the scan
Hopover's page runs when Back up opens (linux/hopover_server.py), so it can show the groups found
here and list every item, with its size, in Customize (linux/plan.py). It is the counterpart of
Measure-Backup.ps1 on Windows. Into its folder it writes:

  - data/apps.json: the apps, found by their launchers (linux/apps.py), as hopover.json lists them
  - data/settings: the settings export (linux/export_settings.py), redacted as in a Back up
  - extras/manifest.json: the extras (linux/extras.py --list-only), each with what it would archive

    python3 linux/scan.py --destination ~/.local/state/hopover/jobs/<id>/scan

The scan lists what the plan turns off too. A Back up from the page is encrypted and includes
passwords and keys unless unticked, so it lists their items as well; it holds no secret value and
no passwords and keys part. Hopover keeps only the latest scan, in its own folder.

Options:
    --destination   the folder to write the scan to (made if missing)
    --steps a,b     look only at these: catalog, settings, extras (default: all)
    --data          the data folder whose Options apply (default: $HOPOVER_DATA, else <tool>/data);
                    it is only read
    --event-log     also append progress events to this job event log (linux/jobs.py)

Standard library only, Python 3.10+.
"""

import argparse
import json
import os
import sys
from pathlib import Path

import apps
import backup
import export_settings
import extras
import jobs
import restore_linux

HERE = Path(__file__).resolve().parent
TOOL = HERE.parent
STEPS = ("catalog", "settings", "extras")


def make_scan(
    destination,
    steps=("all",),
    data=None,
    home=None,
    root="/",
    system=None,
    run=export_settings.run_command,
    event_log=None,
):
    """Writes the scan of this PC into `destination`. Its progress goes to `event_log`, ending
    with job-finished; a failure is said there too, then raised."""

    def event(kind, **kw):
        if event_log:
            jobs.add_job_event(event_log, kind, **kw)

    try:
        return _scan(destination, steps, data, home, root, system, run, event)
    except Exception as e:
        event("job-finished", ok=False, code="scan-failed", details={"reason": str(e)})
        raise


def _scan(destination, steps, data, home, root, system, run, event):
    steps = [s.lower() for s in steps]
    if "all" in steps:
        steps = list(STEPS)
    unknown = [s for s in steps if s not in STEPS]
    if unknown:
        raise ValueError(f"Unknown step(s): {', '.join(unknown)}. Choose from: {', '.join(STEPS)}.")
    data = Path(data or os.environ.get("HOPOVER_DATA") or TOOL / "data")
    home = Path(home or Path.home())
    capture = export_settings.capture_options(data)
    out = Path(destination)
    scan_data = out / "data"
    scan_data.mkdir(parents=True, exist_ok=True)
    # The scan's data folder carries the Options it was made with, as a Back up's does.
    backup.write_json(scan_data / "config.json", restore_linux.load_options(data))

    def catalog():
        found = apps.find_apps(home, system or restore_linux.System(), run, root=root)
        (scan_data / "apps.json").write_text(
            json.dumps({"apps": found}, indent=2, ensure_ascii=False) + "\n", encoding="utf-8"
        )
        print(f"  {len(found)} app(s) found", flush=True)
        return 0

    def export():
        leaks = export_settings.export(
            scan_data / "settings",
            home=home,
            dev_root=capture.dev_root,
            repo_depth=capture.repo_depth,
            use_only=capture.use_only,
            run=run,
        )
        return 1 if leaks else 0

    def listing():
        bad = extras.backup_extras(
            out / "extras",
            dev_root=capture.dev_root,
            settings_dir=scan_data / "settings",
            home=home,
            include=[n for n, _, _ in extras.OPTIONAL_APP_DATA] + capture.app_include,
            exclude=capture.app_exclude,
            list_only=True,
            wifi=True,
            use_only=capture.use_only,
            run=run,
        )
        return 1 if bad else 0

    runs = {"catalog": catalog, "settings": export, "extras": listing}
    todo = [s for s in STEPS if s in steps]
    for n, step in enumerate(todo, 1):
        print(f"\n== Looking at: {step}", flush=True)
        event("step-started", step=step)
        code = runs[step]()
        if code:
            event("message", step=step, code="scan-step-problem", details={"exitCode": code})
        event("step-finished", step=step, ok=not code)
        event("percent", percent=100 * n // len(todo))
    print(f"\nScan written to {out}", flush=True)
    event("job-finished", ok=True, code="scan-made", details={"path": str(out)})
    return out


def main(argv=None):
    ap = argparse.ArgumentParser(
        description="Look through this Linux PC for what a Back up would hold."
    )
    ap.add_argument("--destination", required=True)
    ap.add_argument("--steps", default="all")
    ap.add_argument("--data")
    ap.add_argument("--event-log")
    args = ap.parse_args(argv)
    try:
        make_scan(
            args.destination,
            steps=[s for s in args.steps.split(",") if s],
            data=args.data,
            event_log=args.event_log,
        )
    except Exception as e:
        print(f"The scan failed: {e}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
