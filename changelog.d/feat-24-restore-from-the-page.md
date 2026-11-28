### Added

- **Restore** on the page works. It lists the Backups it finds on this PC's drives (their root
  and `Hopover` folder), in Desktop, Documents, Downloads and OneDrive, and beside the folder
  Hopover started from, newest first, with each one's date and size. **Choose file…** opens
  Windows' file dialog for a Backup kept anywhere else, or renamed.
- You type the Backup's password once, and Windows asks for administrator rights once, as the
  restore starts. Hopover restores the steps that need the rights first (drivers, drive letters,
  Windows settings), then your own steps as you, then the app data under Program Files once the
  apps it belongs to are installed. Say No when Windows asks, and your own steps still run.
- What only you can do after a restore (sign in, install what no installer covers, set secrets)
  is a to-do list on Hopover's start page, shown every time Hopover opens until each item is
  ticked. It survives closing Hopover.
- The start page shows the size of the Backup's unpacked copy, which holds its files unencrypted.
  **I'm done**, or ticking the last to-do item, deletes it. Hopover deletes only a copy it
  unpacked, and never while a restore is running from it.
- `Restore-Backup.ps1` restores a Backup in one go from PowerShell, with the same single
  administrator prompt; the page runs it. `Restore.ps1 -Pass first|user|last` runs one of its
  three passes.

### Changed

- `Restore.ps1 -Backup` puts its unpacked copy on the same to-do list, so **I'm done** on the
  page deletes it too.
- A restore puts the Claude Code, Codex and repos reminders on its list only when the Backup holds
  those settings or repos.

### Fixed

- A renamed Backup (one whose name no longer ends in `.hopover.7z`) no longer stops a restore with
  "Cannot find an overload for GetFileNameWithoutExtension".
