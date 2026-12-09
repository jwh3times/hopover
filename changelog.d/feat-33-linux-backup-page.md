### Added

- **Back up** on Hopover's page on Linux (`hopover.sh`). It saves a Linux PC's apps (found by
  their menu launchers), their settings and your developer setup into one encrypted
  `.hopover.7z`, which the Linux restore puts back on a fresh install. Back up on Windows works
  the same way. **Include passwords and keys** adds the values of your secret environment
  variables, the originals of the files the settings export redacted, and your `~/.ssh`. Unticked,
  they aren't even read. The Backup is built first in a folder only you can read, which is removed
  when it's done, and **Stop…** removes a Backup it was still writing. Your files, Wi-Fi and
  desktop settings aren't backed up on Linux yet, and there's no **What to back up** there yet:
  a Linux Back up holds everything Hopover finds.
- **Choose…** on Back up opens the desktop's folder dialog on Linux (`zenity`, or `kdialog` on
  KDE). Where there is none, the page lets you browse the folders yourself, then **Save it here**.
