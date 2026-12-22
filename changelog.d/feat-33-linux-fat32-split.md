### Added

- On Linux, a Backup saved on a FAT32 drive, such as most USB sticks, is written in 4000 MB pieces
  (`.hopover.7z.001`, `.002`, ...), since no file there can pass 4 GB. Keep the pieces together: a
  restore takes them as one Backup.
- `linux/backup_job.py --split-mb <n>` writes a Backup in pieces of that size on any drive, as
  `New-Backup.ps1 -SplitMB` does on Windows.
