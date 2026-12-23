### Added

- On Linux, **Also save a copy to** saves a second copy of the Backup in another folder and tests it
  there with the password before the Back up says it's done, as on Windows. The copy gets its own
  `Hopover` folder and `START HERE.txt`. If it fails, or you stop it, what was copied is removed and
  the Backup itself is kept. It never overwrites a file already there.
- On Linux, Back up suggests places to save, with their free space: USB drives first, then a
  `Hopover Backups` folder in Dropbox, then this PC's other mounted drives.
- `linux/backup_job.py --copy-to <folder>` saves that second copy from the command line, as
  `New-Backup.ps1 -CopyTo` does on Windows.

### Changed

- On Linux, a save folder that isn't there yet is made, as long as the folder it goes in is there
  and you can write to it.
- On Linux, Restore also looks for Backups in the `Hopover Backups` folder in Dropbox.
- On Linux, a Back up checks there is room for the copy too, and counts btrfs subvolumes of one drive
  as one drive. If either place is FAT32, the Backup and its copy are both saved in pieces.
