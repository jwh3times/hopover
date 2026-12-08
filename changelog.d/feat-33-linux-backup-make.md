### Added

- For contributors, the Linux Backup module (`linux/backup.py`) makes Backups as well as finding,
  testing and unpacking them: `python3 linux/backup.py make <staging folder> --destination <folder>
  --name <name>`, with the password on standard input. It makes the same Backup Windows makes:
  AES-256 with hidden file names, a `hopover.json` with Windows' fields in their order that says the
  Backup comes from Linux, pieces when it is split, and no passwords or keys in an unprotected Backup
  or one made without them. It gives the password twice, because p7zip 16.02 asks again to verify
  it. Nothing on Linux fills a staging folder yet, so the Linux page still offers Restore only; this
  is the first part of backing up a Linux PC.
