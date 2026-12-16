### Fixed

- Windows Backups now keep files with names such as `Café.txt` and `日本.txt` in dev folders,
  directly in the dev root and among a repo's local files. They restore with their original names
  on Windows and Linux. Local files such as `.env` still require an encrypted Backup that includes
  passwords and keys.
