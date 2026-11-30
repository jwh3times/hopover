"""A stand-in for restore_linux.py, for linux/tests/test_api.py. It takes restore_linux.py's
parameters and reads only --event-log. By default it starts the packages step, as a restore that
installs apps does, and works on it until it is stopped. With HOPOVER_STUB_RESTORE=fails it ends
at once with exit code 3, as a restore that stops before its first step does."""

import argparse
import os
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2]))

import jobs  # noqa: E402

ap = argparse.ArgumentParser()
ap.add_argument("--event-log")
args, _ = ap.parse_known_args()
if os.environ.get("HOPOVER_STUB_RESTORE") == "fails":
    sys.exit(3)
if args.event_log:
    jobs.add_job_event(args.event_log, "step-started", step="packages")
while True:
    time.sleep(1)
