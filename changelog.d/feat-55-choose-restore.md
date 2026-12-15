### Added

- Restore on Windows opens the Backup first: type its password and press **Open**, and Hopover
  unpacks it without asking for administrator rights. The page then shows the groups the Backup
  holds, each of which you can turn off, with **Customize…** to untick single items and
  **Preview restore** to see what restoring onto this PC would change. **Restore** then runs from
  the unpacked copy, with your choices and without the password again. Your choices are kept with
  the copy, never in the Backup file.
- One Backup is open at a time. Opening another deletes the first one's unpacked copy, and **I'm
  done** deletes the open one's. The Linux page still restores everything a Backup holds (#121).

### Fixed

- Opening or restoring another Backup no longer files the last Restore's to-do items under it.
