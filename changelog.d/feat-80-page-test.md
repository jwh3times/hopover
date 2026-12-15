### Fixed

- Back up's **Also save a copy to** no longer shows its folder field and suggested places before
  the box is ticked.
- After **Open**, Restore no longer says no Backup is open on a PC whose user folder is written
  with short 8.3 names (`C:\Users\RUNNER~1\...`): Hopover now knows its own unpacked copy there.
- A `restore-plan.json` written by hand with no `Skip` list no longer stops Customize and the
  Windows restore with "the array index evaluated to null".
