### Added

- A Back up can save a second copy in another folder: tick **Also save a copy to** on the page, or
  give `New-Backup.ps1 -CopyTo <folder>`. The copy gets its own `Hopover` folder and
  `START HERE.txt`, and it's tested where it lands, with the password, before the Back up says it's
  done. If the copy fails, it's removed and the Back up ends saying so, while the Backup itself
  stays where it was saved. The room check counts the copy's drive too, and if either place is
  FAT32 the Backup is saved in 4000 MB pieces.
- Back up's page suggests places to save, each with its free space: USB drives first, then
  OneDrive, Dropbox and Google Drive folders (a `Hopover Backups` folder in each), then your other
  drives. A drive you marked to be wiped is shown but can't be picked, and the Windows drive isn't
  offered. Windows only for now.
- **Check I'm ready** starts with every copy of the Backup you just made ticked, the second copy
  too.

### Changed

- A Back up makes the folder you save to, or copy to, when the folder it would go in is there, so
  `E:\Backups` works on a drive that has no such folder yet. It makes it only once it knows
  there's room, and a folder whose own folder is missing is still refused.
