### Added

- Hopover's page runs on Linux. Paste one line into a terminal, `bash <folder>/Hopover/hopover.sh`,
  as your normal user: it installs `python3`, `curl` and 7-Zip if they're missing, asks for your
  `sudo` password once and keeps it fresh while Hopover runs, and opens the page in your browser
  with `xdg-open`. It refuses to run under `sudo`. Closing the terminal stops Hopover and anything
  it is doing.
- On Linux the page restores a Backup made on Windows, as `linux/restore-linux.sh --backup` does
  from the command line. It runs in the background with its progress on the page, and a confirmed
  **Stop** ends it. Closing the tab doesn't stop it, and opening the page again reconnects to it.
  Back up and Check I'm ready aren't on the Linux page yet.
- The Linux page finds Backups without browsing: on each mounted drive (its top folder and its
  `Hopover` folder, under `/media`, `/run/media` and `/mnt`), in your Downloads folder (by its
  localised name too), and beside Hopover's folder. **Choose file…** opens the desktop's file
  dialog (`zenity`, or `kdialog` on KDE). Where there's none, or no display, the page shows its own
  folder browser, with shortcuts to Home, Downloads and the drives, renamed Backups included.
- What a restore onto Linux leaves for you to do is the page's to-do list, kept until each item is
  ticked, through a restart too. That covers apps with no Linux version (with what to try
  instead), apps that didn't install or that Hopover doesn't know, and Windows app data to copy
  over by hand. **I'm done**, or ticking the last item, deletes the Backup's unpacked copy.
- `linux/restore_linux.py` takes `--event-log` and `--todo-file`, which the page uses. With
  `--event-log` it never stops to ask for the `sudo` password: it uses the one `hopover.sh` asked
  for.
- For contributors, the page API's cases in `tests/api-cases.json` run against both servers:
  `linux/tests/test_api.py` runs them against the Linux server, on Linux. A case's `os` names the
  servers it's for: Back up, its scan, Customize and the administrator prompt are Windows-only
  for now, and the folder browser is Linux-only. `linux/tests/Test-HopoverSh.ps1` pastes the one
  line in Docker on Ubuntu, Fedora and Arch, as a desktop user whose `sudo` asks for a password.

### Changed

- `/api/state` says which OS its server runs on, and **Choose file…**'s answer says whether a file
  dialog was shown.
- `linux/restore-linux.sh` shares its install steps with `hopover.sh`, in `linux/bootstrap.sh`; it
  installs and refuses the same as before.
