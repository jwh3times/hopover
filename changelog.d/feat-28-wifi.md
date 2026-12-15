### Added

- A Back up on Windows that includes passwords and keys now carries your **Wi-Fi networks**,
  each with its key, and **Customize…** lists each network under Settings so you can untick one.
  A scan lists their names only, and a Backup without passwords and keys never carries them.
- A new **wifi** restore step adds them back for every user before the apps install, so the new
  PC is online early. On Windows it adds each network as Windows had it; on Linux it adds open,
  WPA, WPA2 and WPA3 Personal and Enhanced Open networks to NetworkManager. A network the new PC
  already has is kept, never replaced. Work or school and WEP networks on Linux, a network Windows
  refuses, or every network when there's no Wi-Fi adapter or NetworkManager yet, go on the to-do
  list; once the adapter works, **Wi-Fi works now, finish it** adds them.

### Fixed

- Windows PowerShell 5.1 read a Backup's list of items and the restore plan in the wrong
  character set, so a name with a curly apostrophe or an accent, such as a network called
  "Sam’s Phone", didn't match. They're read as UTF-8 now.
