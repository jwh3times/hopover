### Added

- A Back up checks there's room before it starts: about what the Backup will hold (counting only
  what your plan keeps), a tenth more and at least 1 GB more, where it builds the Backup and where
  it saves it, both together when they're on one drive. Short of room, it stops before asking for
  the password, and says how much each drive needs and has free. Docker volumes aren't counted yet.
- A Backup saved on a FAT32 drive, such as most USB sticks, is written in 4000 MB pieces
  (`.001`, `.002`, ...), since no file there can pass 4 GB. Restore treats the pieces as one Backup.
- Beside each Backup, Hopover now leaves a `Hopover` folder (itself, with the 7-Zip that opens a
  Backup, never your data folder) and `START HERE.txt`, which lists the Backups there and says how
  to put one back. On the new PC, double-click `Hopover.cmd` in that folder, with no network
  needed. Hopover replaces only a `Hopover` folder it left there itself.
