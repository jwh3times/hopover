### Added

- On Linux, `python3 linux/ready.py <copy>...` checks a Backup before you wipe the PC, as **Check I'm
  ready** does on Windows. Give it every copy you made. It tests each one that survives the wipe with
  the password typed again, checks its age, Your files and your repos, and ends with what only you
  can confirm. It exits 0 for go, and 1 for no-go or a check that couldn't finish. It needs no sudo.
  Hopover's page on Linux doesn't have it yet.
- It judges whole drives, since a Linux installer offers to erase the whole drive: a Backup on another
  partition of a drive that holds the system or your home folder doesn't count. A copy survives on a
  drive that isn't wiped, on a network share from another PC, or in your Dropbox folder. Anywhere
  Hopover can't tell counts as wiped, and it says why.
- The Option `linux.wipedDrives` marks the other drives you'll erase, by the ID the check lists for
  each.
