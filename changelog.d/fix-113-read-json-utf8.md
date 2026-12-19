### Fixed

- On a fresh Windows, which has only Windows PowerShell 5.1, Hopover now reads back names such as
  `Café’s Backups` as it saved them. Before, every character outside plain English letters came
  back as two or three wrong ones in:
  - your Options, such as a dev folder or a save place
  - the record of each Back up, Open and Restore, so Restore can find an open Backup saved in such
    a folder
  - the PATH entries a restore adds back, and the ones Customize lists
  - the apps and Windows preferences a restore reads from the Backup
