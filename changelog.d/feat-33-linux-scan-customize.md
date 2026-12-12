### Added

- **What to back up** and **Customize…** on Back up on Linux (`hopover.sh`), as on Windows. The
  first time Back up opens, Hopover looks through the PC in the background, archiving nothing,
  then lists the groups it found (Apps, Settings, Developer tools) with their sizes, each one on or
  off. **Customize…** lists every item of the Linux restore's steps, to untick one by one or turn a
  whole step off. The Back up leaves out the dev folders, SSH keys and Docker volumes you turn off,
  and the restore skips everything you turn off. Turning **Developer tools** off also unticks your
  SSH keys, which the Windows restore puts back with **Settings**. There is no **Preview restore**
  on Linux yet.
- A Linux Back up reads the Options' `appData.include` and `appData.exclude`, as a Windows one
  does: `appData.exclude` can leave your `~/.ssh` out of a Backup with passwords and keys.
