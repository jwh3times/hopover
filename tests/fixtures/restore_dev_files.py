"""Restore the Windows archives from DevFiles.Tests.ps1 without probing a Linux desktop."""

import sys
from pathlib import Path
from types import SimpleNamespace

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "linux"))

import restore_linux  # noqa: E402

restore_linux.step_dev_extras(
    SimpleNamespace(
        args=SimpleNamespace(extras=sys.argv[1]),
        dev_root=Path(sys.argv[2]),
        planned=lambda group, name: True,
        dry=False,
    )
)
