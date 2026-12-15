# Reinstall checklist

The order to do things in when you're about to wipe a Windows PC and set it up again, as Windows or as Linux (or both, dual-booting). It assumes every drive you format is gone for good (the Windows drive, and any you list in `wipedDrives`), and that a cloud backup holds a second copy of your files. Keep anything specific to your own PC in `NOTES.md` in your data folder.

## Scripts

| Script | Run | What it does |
| --- | --- | --- |
| `Hopover.cmd` | both | Double-click it: Hopover's page in your browser. **Back up** there shows the groups it found on this PC to turn off, and **Customize…** every item, then runs `New-Backup.ps1` in the background. **Restore** there opens a Backup it finds on this PC (or one you choose), shows the groups it holds to turn off, and **Customize…** every item, then restores it with `Restore-Backup.ps1` and keeps the to-do list it leaves. **Check I'm ready** there runs `Test-WipeReady.ps1` on the Backup you tick, with a switch for each drive the reinstall wipes and the "confirm yourself" items as tick boxes it remembers. |
| `New-Backup.ps1` | old PC | Runs the four capture scripts below and packs everything into one encrypted file, `<name>.hopover.7z`, leaving out what the plan turns off. It checks there's room first, leaves a `Hopover` folder and `START HERE.txt` beside the Backup, and with `-CopyTo` saves a second copy, tested with the password. On the new Windows PC, **Restore** on Hopover's page (`Hopover.cmd`) or `Restore.ps1 -Backup <file>` restores from it; the steps below still work without one. |
| `Catalog-InstalledApps.ps1` | old PC | Lists installed, Store and portable apps and runs `winget export`. |
| `Export-Settings.ps1` | old PC | Writes `settings\`: PATH, env vars (secrets withheld), Windows preferences, printers, drive layout, hardware, dev config and package lists, VS Code, Terminal, Claude Code, Codex, startup apps, and `settings\dev\repos.md` (work not in git). |
| `Set-WindowsPreferences.ps1` | both | Captures and applies Explorer, taskbar, theme, input, Game Bar, power plan, time zone, long paths, Developer Mode and optional features. |
| `Backup-Extras.ps1` | old PC | Archives Your files (Desktop, Documents, Pictures, Music, Videos, Downloads), app data, each Chrome, Edge and Firefox profile's bookmarks and extension list, files cloud backups skip, dev extras and Docker volumes to `<migrationRoot>\extras`, and the Wi-Fi networks with their keys when asked (a Back up that includes passwords and keys asks), leaving out what the plan turns off. |
| `Save-Drivers.ps1` | old PC, elevated | Exports every third-party driver to `<migrationRoot>\drivers`, including network drivers. |
| `Measure-Backup.ps1` | old PC | Looks through this PC for what a Back up would hold, with sizes, and archives nothing. Hopover's **Back up** runs it for you. |
| `Show-RestorePlan.ps1` | both | A page in your browser to look through the exports and untick anything you don't want restored. Saves `restore-plan.json`. |
| `Test-WipeReady.ps1` | old PC | The Ready check for a Backup: exits 0 only when a copy survives the wipe and opens with its password, it was made in the last day, your files are backed up somewhere, and every repo is pushed. |
| `Restore.ps1` | new Windows | Does the scriptable setup. Run it once elevated and once normally; every step is safe to rerun. |
| `Restore-Backup.ps1` | new Windows | Restores a Backup in one go, with one administrator prompt: runs `Restore.ps1` elevated, then normally, then elevated again for app data under Program Files. Hopover's **Restore** runs it for you. |
| `hopover.sh` | Linux | Paste `bash "<Hopover folder>/hopover.sh"` into a terminal: Hopover's page in your browser, with **Back up** and **Restore** on Linux. It asks for your sudo password once, restores a Backup it finds (or one you choose) with `restore_linux.py`, and keeps the to-do list it leaves. **Back up** there shows the groups it found on this Linux PC to turn off, and **Customize…** every item, then makes a Backup with `linux/backup_job.py`, leaving out the dev folders, SSH keys and Docker volumes the plan turns off. |
| `linux/restore-linux.sh` | Linux | Adds your Wi-Fi networks, installs Linux equivalents of your apps and restores dev config, repos and extras. |

## Days before

- [ ] **Set up the data folder and config.** `config.json` needs at least `migrationRoot` (on a drive you'll keep), and `wipedDrives` if you'll wipe drives besides the Windows one (or switch them on in **Check I'm ready** in `Hopover.cmd`, which saves them to your Options). See the README.
- [ ] **Let your cloud backup finish.** Exclude folders that simply redownload (game libraries) so it finishes sooner.
- [ ] **Check the backup's version history** is long enough that files deleted by the wipe aren't purged before you've restored them (Backblaze defaults to 30 days; 1 year is safer).
- [ ] **Make an installer USB** (Windows Media Creation Tool, or your Linux distro's ISO), on a stick that doesn't hold the Backup.
- [ ] **Check you can reach your password manager** from another device, and keep its recovery kit somewhere other than this PC. Everything else depends on it.
- [ ] **Copy 2FA recovery codes** somewhere other than this PC (`Test-WipeReady.ps1` has you confirm it).
- [ ] **Decide about RAID or dynamic volumes.** `Test-WipeReady.ps1` lists them; to keep one, leave its disks alone in setup and import it afterwards.
- [ ] **Clear `settings\dev\repos.md`:** push or discard anything listed under "Repos needing attention".
- [ ] **Optional:** `Backup-Extras.ps1 -Include app-thunderbird-*` (or other optional items) for a fast local restore of big profiles.

## The day of the wipe

1. Start Docker Desktop, if you use it.
2. `Catalog-InstalledApps.ps1`
3. `Export-Settings.ps1`
4. `Backup-Extras.ps1`. It must end without "Needs attention".
5. From an elevated prompt, `Save-Drivers.ps1`.
6. Optional: `Show-RestorePlan.ps1` to untick apps, repos, settings or anything else you don't want back. Save the plan. The Backup leaves out the folders of Your files, app data, dev folders, Docker volumes, Wi-Fi networks, browser profiles and drivers it turns off, so the new PC can't have them back.
7. Commit and push the data folder (and the tool, if you changed it).
8. Wait for the cloud backup to upload the new archives on the migration drive.
9. Make a Backup (`New-Backup.ps1 -Destination <a drive you keep>`, or **Back up** in `Hopover.cmd`, where you can also turn groups off or **Customize…** the plan), and put a copy anywhere else you want one: **Also save a copy to** in Back up (or `New-Backup.ps1 -CopyTo <folder>`) saves a second one and tests it with the password, or copy the Backup there yourself.
   There's no need to export your bookmarks by hand: check that **Customize…** lists each Chrome, Edge and Firefox profile under Settings, with its bookmark and extension counts. A Firefox profile's bookmarks come from Firefox's newest daily bookmark backup, whose date it shows there: bookmarks added after that date are missed.
10. Check the `Hopover` folder and `START HERE.txt` are beside the Backup: Back up leaves them there, the folder with the 7-Zip that opens the Backup on Windows, so the new PC needs no network to open it. Back up leaves them beside the copy it saves too; copy them with each copy you make yourself. Where there's no `Hopover` folder (Back up said it couldn't leave one), keep the release zip (`hopover-<version>.zip`, from the latest release) on the drive beside the Backup instead.
11. **Check I'm ready** in `Hopover.cmd` (tick every copy, and switch on each drive the reinstall wipes) must say **Ready to wipe**, which it does once its "confirm yourself" boxes are ticked too. From the command line, `Test-WipeReady.ps1 -Backup <file>[,<copy>]` must print **READY**; then tick off its "confirm yourself" list.
12. Shut down. **Unplug the drives you're keeping.**

## Installing

- **Identical disks look the same in setup.** Tell them apart by size, model and partitions (`settings\windows\drives.md` lists them). Unplugging disks you're keeping takes the guesswork out.
- **Dual boot:** install Windows first, then Linux into free space, so the Linux bootloader manages both. Leave a shared data partition (or the migration drive) readable from both.
- **Windows:** sign in with the same Microsoft account. Windows names the profile folder after the account; the exported PATH and some app paths assume the old one, so check `$env:USERPROFILE` before restoring. After the install, recreate other partitions with the same labels; `Restore.ps1` puts the drive letters back by label.

## On a new Windows PC

With a Backup, Hopover's page does steps 2 to 4 in one go, after step 1: get Hopover (the `Hopover` folder beside the Backup, the release zip, or `git clone` it), double-click `Hopover.cmd`, click **Restore**, pick the Backup (or **Choose file…**), type its password and click **Open**, turn off any group you don't want back (or **Customize…** item by item; **Preview restore** shows what it would change), click **Restore**, and choose Yes when Windows asks for administrator rights. When a step needs Windows to restart, the page says so, and once you sign in again Hopover opens and carries on by itself. Its start page then keeps the to-do list for step 5; tick each item as you go. Carry on from step 6, rerunning on the page: an item's **I've opened it, finish it**, or **Restore** again (from the command line, steps 3 and 4 with `-Backup`, as step 2 says). Click **I'm done** once the restore is finished, which deletes the unpacked copy. The steps below are the same by hand.

1. Run Windows Update. Plug the migration drive back in.
2. Get the tool and your data:
   ```powershell
   winget install Git.Git GitHub.cli
   gh auth login
   git clone https://github.com/jwh3times/hopover.git C:\dev\hopover
   gh repo clone <you>/hopover-private C:\dev\hopover\data
   ```
   Optional: `.\Show-RestorePlan.ps1` to check or change the plan. **Preview restore** shows what will happen.
   With a Backup, give every `.\Restore.ps1` below `-Backup "<path>\<name>.hopover.7z"`: each run asks for its password (if it has one), and they all share one unpacked copy, which you delete once the restore is finished (the run tells you where it is, and **I'm done** on Hopover's page deletes it for you).
3. **Elevated** PowerShell in the tool folder: `.\Restore.ps1`. This runs drivers, Wi-Fi networks, drive letters, machine preferences and Windows features, Chocolatey, machine env vars and hosts. When a step needs Windows to restart (a driver, a Windows feature or an installer), the run stops after it and says so: restart, then run it again.
4. **Normal** PowerShell: `.\Restore.ps1`. This runs Wi-Fi networks (any the elevated run didn't add), winget apps, Your files, browser bookmarks and extension lists, printers (to the to-do list), preferences, env vars and PATH, git config, cloning repos, dev extras, dev packages, VS Code, Terminal, Claude Code, Codex, app data and Docker volumes. An installer that needs a restart stops it the same way.
5. Work through the "Still to do by hand" list it prints: sign-ins, skills, the apps winget can't install, Wi-Fi networks Windows didn't take, bookmarks to import and extensions to install again (from `Documents\Bookmarks from your old PC`), each browser's sync to turn on, printers to set up again, and, from a Backup without passwords and keys, secrets from your password manager and `npm login`. With no working Wi-Fi adapter yet, install its driver: on Hopover's page, the Wi-Fi item then has **Wi-Fi works now, finish it**, which adds your networks.
6. Launch apps whose data needs their folder to exist (Windows Terminal, Stream Deck, SimHub, games, Docker Desktop). On Hopover's page, each one's to-do item then has **I've opened it, finish it**, which runs just that step again. From the command line, run steps 3 and 4 again instead: every step is safe to run again, and what's already there is left alone.
7. Sign in to your dev services (`az login`, `gh auth login`, cloud CLIs, Claude Code, Codex, Docker Hub).
8. Compare startup apps against `settings\windows\startup-apps.md`.

## On Linux

With a Backup, Hopover's page does steps 3 and 4 in one go, after steps 1 and 2: get Hopover (the `Hopover` folder beside the Backup, the release zip, or `git clone` it), mount the drive with your Backup, and paste `bash "<Hopover folder>/hopover.sh"` into a terminal as your normal user. Type your sudo password once when it asks, then on the page click **Restore**, pick the Backup (or **Choose file…**), type its password, and leave the terminal open until it's done. Its start page then keeps the to-do list for step 5; tick each item as you go. Click **I'm done** once the restore is finished, which deletes the unpacked copy, and log out and back in so PATH, secret environment variables and group changes (docker) apply. The steps below are the same by hand.

1. Install updates, then get the tool and your data:
   ```bash
   sudo apt install git     # or: sudo dnf install git / sudo pacman -S git
   git clone https://github.com/jwh3times/hopover.git ~/hopover
   git clone <you>/hopover-private ~/hopover/data   # only without a Backup
   cd ~/hopover
   ```
2. On Arch or CachyOS, install `paru` or `yay` first if you want AUR packages (CachyOS ships paru). On Arch, enable `[multilib]` in `/etc/pacman.conf` if you'll use Steam.
3. Mount the drive with your Backup, then `linux/restore-linux.sh --backup "<path>/<name>.hopover.7z" --dry-run` and read the plan. It asks for the Backup's password (if it has one). Without a Backup, clone your companion repo to `~/hopover/data`, mount the migration drive, and leave out `--backup`.
4. The same without `--dry-run` (as your user; it asks for sudo). Once the restore is finished, delete the unpacked copy it names: it holds your files unencrypted. Log out and back in afterwards so PATH, secret environment variables and group changes (docker) apply.
5. Work through the report's "Still to do by hand" and "No Linux version" lists. Merge any `*.windows.*` config files it set aside.
6. Games: launch Steam once and enable Proton; install Battle.net, the EA app and others through Lutris, and Epic/GOG games through Heroic. Copy game settings and addons from the extras archive into the Wine prefix if you want them.

## Cloud backup on the new install

- [ ] **Restore first.** Restore what you need before reinstalling the backup client, by download or by ordering a restore drive for multi-TB amounts. Anything already on a drive you didn't wipe can come from there instead.
- [ ] **Inherit, don't start over.** Most clients (Backblaze: **Inherit Backup State**) can take over the old backup instead of re-uploading everything.
- [ ] **Re-add your exclusions.**
- [ ] **Keep external drives connected regularly.** Backups of drives left disconnected past the retention period can be dropped.

## Not covered by the scripts

- **Mail stores** (Thunderbird, Outlook PST): from the backup, or `Backup-Extras.ps1 -Include app-thunderbird-*`.
- **Video and photo editor projects:** export project archives from the app before the wipe.
- **Cloud-synced apps** (Adobe, game launchers, peripherals software): sign in again.
- **Synced folders** (OneDrive, Dropbox, Google Drive): check they're fully uploaded. A Backup leaves OneDrive and Dropbox folders out unless you tick them in **Customize…**, since they come back when you sign in.
- **Python packages:** reinstall per project.
