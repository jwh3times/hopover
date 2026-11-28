### Added

- Back up on the page shows what it would hold in plain groups: Apps, Settings, Games and
  Developer tools (Your files comes later), and only the groups found on this PC, each with its
  size. A switch turns a whole group off; a group holding something over 50 GB is marked in amber.
- Back up looks through this PC first, in the background (`Measure-Backup.ps1`): your apps,
  settings, app data and dev folders, with their sizes, archiving nothing. It shows the latest
  look until you choose "Look again".
- **Customize** lists every item of every group, with its size and an amber mark over 50 GB, as
  the restore plan page does, and holds **Preview restore**, which shows what a restore onto this
  PC would change and changes nothing.
- `catalog/groups.json` says which group each restore step belongs to, for the page and both
  restores; `Restore.ps1 -List` and `restore-linux.sh --list` show it. Game app data (Steam,
  SimHub, World of Warcraft) is in Games.
- `Backup-Extras.ps1 -ListOnly` lists what it would archive, with its size, and archives nothing.

### Changed

- A Back up leaves out what the plan (`restore-plan.json`) turns off: the app data, dev folders
  and Docker volumes you untick or whose step is off, and the drivers when their step is off. A
  step the Linux restore has too stays in until the plan turns it off for Linux as well.
  `Backup-Extras.ps1` run on its own leaves them out the same way.
- The restore plan page shows each item's size, and its steps under their groups.

### Fixed

- Saving the restore plan from the page no longer drops the steps it turns off for the Linux
  restore (`LinuxSkipSteps`).
