### Fixed

- For contributors, `docs/agents/test-proof.md` says what the newer Linux unit tests need to
  prove anything in a container: `test_backup_job.py` a 7-Zip with `CI=1`; `test_extras.py`,
  `test_export_settings.py` and `test_capture_restore.py` `git`, which `python:3.10-slim` lacks;
  and their not-root tests a container run as a normal user, where root skips them. It also says
  that two file-mode checks run only on Linux, inside their tests, so a green run on Windows
  proves nothing about them.
