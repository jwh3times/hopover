### Added

- **Check I'm ready** on Hopover's page on Windows says go or no-go before you wipe. Tick the
  copies of the Backup you'll restore from: it offers the last one Back up made, the ones it finds
  where Restore looks, or one you pick with **Choose file…**. Type its password again and click
  **Check**. It runs `Test-WipeReady.ps1` in the background, tests each copy where it is saved, and
  shows every rule's result in plain words, with what to do about each one that fails.
- The page lists the drives inside the PC: Windows' own is always wiped, and each other one has a
  "This drive will be wiped" switch, off until you turn it on. A switch saves the `wipedDrives`
  Option and changes the result straight away, without testing the Backup again.
- The "confirm yourself" items (your password manager, 2FA recovery codes, the BitLocker key,
  licences, and that a copy in a synced folder has finished uploading) are tick boxes Hopover
  remembers between visits, so you can work through them over a few days. The page says **Ready to
  wipe** once every rule passes and every box is ticked. When your newest check didn't finish, it
  says the result shown is from the check before it.
- `Test-WipeReady.ps1` takes `-BackupList <file>`, one copy a line, so a comma in a Backup's name
  stays in it, and `-EventLog` and `-ResultFile`, which the page uses.
