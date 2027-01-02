# Reinstall checklist

The order to do things in when you're about to wipe a Windows PC and set it up again, as Windows or as Linux (or both, dual-booting): **Back up**, **Check I'm ready** until it passes, wipe and install, then **Restore** and work through the to-do list. It assumes every drive you format is gone for good (the Windows drive, and any you mark "This drive will be wiped" in **Check I'm ready**), and that a cloud backup service holds a second copy of your files. Keep anything specific to your own PC in `NOTES.md` in your data folder.

Everything here happens on Hopover's page: on Windows, double-click **`Hopover.cmd`** (from the release zip, or the `Hopover` folder beside your Backup); on Linux, paste `bash "<Hopover folder>/hopover.sh"` into a terminal as your normal user. See [README.md](README.md#get-hopover). The same steps from the command line are at the end, under [From the command line](#from-the-command-line).

## Days before

Only you can do these: no check can see them.

- [ ] **Let your cloud backup service finish.** Exclude folders that simply redownload (game libraries) so it finishes sooner.
- [ ] **Check its version history** is long enough that files deleted by the wipe aren't purged before you've restored them (Backblaze defaults to 30 days; 1 year is safer). Know its account password and 2FA.
- [ ] **Make an installer USB** (Windows Media Creation Tool, or your Linux distro's ISO), on a stick that doesn't hold the Backup.
- [ ] **Check you can reach your password manager** from another device, and keep its recovery kit somewhere other than this PC. Everything else depends on it.
- [ ] **Copy 2FA recovery codes** somewhere other than this PC.
- [ ] **Save your BitLocker recovery key** (at https://account.microsoft.com/devices/recoverykey, if BitLocker is on), and check your Microsoft account's password and 2FA work, for Windows activation and OneDrive.
- [ ] **Save your licences** for anything not tied to an account sign-in.
- [ ] **Decide about RAID or dynamic volumes.** **Check I'm ready** lists them; to keep one, leave its disks alone in setup and import it afterwards.
- [ ] **Push or discard unpushed work** in your repos. **Check I'm ready** lists every repo with work that isn't pushed (so does `settings\dev\repos.md`, under "Repos needing attention").
- [ ] **Optional:** add `app-thunderbird-*` (or other optional items) to the `appData.include` Option (or run `Backup-Extras.ps1 -Include app-thunderbird-*`) for a fast local restore of big profiles.

## 1. Back up

1. Start Docker Desktop, if you use it: a Back up needs it running to keep your Docker volumes.
2. In Hopover, click **Back up**. Turn off any group you don't want back, or **Customize…** item by item. [Check which choices leave items out of the Backup](README.md#what-the-plan-leaves-out-of-a-backup). Anything left out can't be restored from that Backup.
   If the scan says Docker volumes were left out, start or restart Docker and choose **Look again**. If the Back up says so, start or restart Docker and back up again.
   If Hopover warns that it couldn't measure some Docker volumes, choose **Look again** to retry or allow extra space for those volumes on each drive.
   There's no need to export your bookmarks by hand: check that **Customize…** lists each Chrome, Edge and Firefox profile under Settings, with its bookmark and extension counts. A Firefox profile's bookmarks come from Firefox's newest daily bookmark backup, whose date it shows there: bookmarks added after that date are missed. A folder OneDrive or Dropbox syncs starts unticked, since it comes back when you sign in: tick it if you want it in the Backup.
3. Give the Backup a name and a password. **Write the password down** somewhere other than this PC, such as your password manager: a forgotten one can't be recovered. Keep **Include passwords and keys** ticked, so the restore puts them back.
4. **Save it on a USB drive,** and **Also save a copy to** the `My Drive\Hopover Backups` folder Back up suggests in Google Drive (or the `Hopover Backups` folder in OneDrive). The USB copy restores at once on the new PC, and the cloud copy covers a lost drive. Back up tests the copy with the password before it says it's done.
5. Choose Yes when Windows asks for administrator rights (for the drivers), and leave Hopover's window open until it says the Backup is made.
6. Check the `Hopover` folder and `START HERE.txt` are beside the Backup, and beside its copy: Back up leaves them there, the folder with the 7-Zip that opens the Backup on Windows, so the new PC needs no network to open it. Copy them with each copy you make yourself. Where there's no `Hopover` folder (Back up said it couldn't leave one), keep the release zip (`hopover-<version>.zip`, from the latest release) on the drive beside the Backup instead.
7. Check online that your cloud service has finished uploading the copy, including every piece of a split Backup.

## 2. Check I'm ready until it passes

1. Click **Check I'm ready**. Tick every copy of the Backup, type its password again and click **Check**.
2. Turn on "This drive will be wiped" for every drive the reinstall formats. Windows' own drive always is.
3. Fix each failure, then click **Check** again. At least one copy must survive the wipe. Hopover must be able to open each surviving copy with its password and read the Backup's creation date. If the date is more than five minutes ahead, check both PCs' clocks. If it's missing, unreadable or more than a day old, make a new Backup. Make sure Your files are kept somewhere and every repo is pushed.
4. Tick each "confirm yourself" item once you've made sure of it (your password manager, recovery codes, licences, the BitLocker key, and that the cloud copy has finished uploading). Hopover remembers your ticks. If the Backup depends on a Proton Drive upload, verify it and tick its box again for each new check.
5. Don't wipe until it says **Ready to wipe**.
6. Shut down. **Unplug the drives you're keeping,** the USB drive with the Backup too, so setup can't erase them.

## 3. Wipe and install

- **Identical disks look the same in setup.** Tell them apart by size, model and partitions: `settings\windows\drives.md` lists them (in the Backup's `data\` folder, which any 7-Zip opens with its password, so note them down before you wipe). Unplugging disks you're keeping takes the guesswork out.
- **Dual boot:** install Windows first, then Linux into free space, so the Linux bootloader manages both. Leave a shared data partition (or the drive with your Backup) readable from both.
- **Windows:** sign in with the same Microsoft account. Windows names the profile folder after the account; the exported PATH and some app paths assume the old one, so check `$env:USERPROFILE` before restoring. After the install, recreate other partitions with the same labels; Restore puts the drive letters back by label.

## 4. Restore and work through the to-do list

### On a new Windows PC

1. Run Windows Update. Plug the USB drive with your Backup back in.
2. Open the `Hopover` folder beside the Backup (or the release zip, unzipped) and double-click **`Hopover.cmd`**.
3. Click **Restore** and pick the Backup (or **Choose file…**). For a split Backup, keep all pieces together and choose the first (`.001`). Type the password and click **Open**.
4. Turn off any group you don't want back, or **Customize…** item by item; **Preview restore** shows what it would change.
5. Click **Restore**, and choose Yes when Windows asks for administrator rights. Hopover restores it in one go: drivers, Wi-Fi networks, drive letters, Windows settings, apps, Your files, browser bookmarks, your settings, repos and the rest. When a step needs Windows to restart (a driver, a Windows feature or an installer), the page says so: click **Restart now…**, and once you sign in again Hopover opens and carries on by itself.
6. Work through the to-do list on Hopover's start page, ticking each item as you go: sign-ins, skills, the apps winget can't install, Wi-Fi networks Windows didn't take, bookmarks to import and extensions to install again (from `Documents\Bookmarks from your old PC`), each browser's sync to turn on, printers to set up again, and, from a Backup without passwords and keys, those to set from your password manager and `npm login`. With no working Wi-Fi adapter yet, install its driver: the Wi-Fi item then has **Wi-Fi works now, finish it**, which adds your networks.
7. Launch apps whose data needs their folder to exist (Windows Terminal, Stream Deck, SimHub, games, Docker Desktop). Each one's to-do item then has **I've opened it, finish it**, which runs just that step again.
8. Sign in to your dev services (`az login`, `gh auth login`, cloud CLIs, Claude Code, Codex, Docker Hub).
9. Compare startup apps against `data\settings\windows\startup-apps.md` in the Backup's unpacked copy (the to-do list shows where it is).
10. Click **I'm done** once the restore is finished. This deletes the unpacked copy, which holds your files unencrypted. If you still need the list of apps winget couldn't install, [find it in the original Backup](README.md#the-to-do-list).

### On Linux

1. Install updates. On Arch or CachyOS, install `paru` or `yay` first if you want AUR packages (CachyOS ships paru). On Arch, enable `[multilib]` in `/etc/pacman.conf` if you'll use Steam.
2. Mount the drive with your Backup, and paste `bash "<Hopover folder>/hopover.sh"` into a terminal as your normal user (the `Hopover` folder beside the Backup, or the release zip, unzipped). Type your sudo password once when it asks.
3. Click **Restore** and pick your Windows or Linux Backup. If you use **Choose file…** for a split Backup, keep all pieces together and pick the first (`.001`). Type the password and click **Open**.
4. Turn off any group you don't want back or use **Customize…** to untick individual items. **Back to Restore** saves your choices. Choose **Preview restore** to see what would change. On Linux this report is available only after you open a Backup.
5. Click **Restore** and leave the terminal open until it's done.
6. Work through the to-do list on Hopover's start page, ticking each item as you go: what has no Linux version (with alternatives), sign-ins, Wi-Fi networks to join by hand, Docker volumes to restore again if Docker was unavailable, bookmarks to import, extensions to install again, printers to set up again, and config files set aside as `*.windows.*` to merge.
7. Click **I'm done** once the restore is finished, which deletes the unpacked copy, then log out and back in so PATH, secret environment variables and group changes (docker) apply.
8. Games: launch Steam once and enable Proton; install Battle.net, the EA app and others through Lutris, and Epic/GOG games through Heroic. Copy game settings and addons from the Backup's extras into the Wine prefix if you want them.

## Cloud backup on the new install

- [ ] **Restore first.** Restore what you need before reinstalling the cloud backup service's client, by download or by ordering a restore drive for multi-TB amounts. Anything already on a drive you didn't wipe can come from there instead.
- [ ] **Inherit, don't start over.** Most clients (Backblaze: **Inherit Backup State**) can take over the old backup instead of re-uploading everything.
- [ ] **Re-add your exclusions.**
- [ ] **Keep external drives connected regularly.** Backups of drives left disconnected past the retention period can be dropped.

## Not covered by the scripts

- **Mail stores** (Thunderbird, Outlook PST): from the cloud backup service, or add `app-thunderbird-*` to the `appData.include` Option before you back up.
- **Video and photo editor projects:** export project archives from the app before the wipe.
- **Cloud-synced apps** (Adobe, game launchers, peripherals software): sign in again.
- **Synced folders** (OneDrive, Dropbox, Google Drive, Proton Drive): check they're fully uploaded. A Backup leaves OneDrive and Dropbox folders out unless you tick them in **Customize…**, since they come back when you sign in. Hopover keeps the folders you select under **Your files** even when Proton Drive syncs them.
- **Python packages:** reinstall per project.

## From the command line

The same order, with the scripts (see the [README](README.md#for-developers) for each one's options):

- **Get the tool:** the release zip, or a clone. On Windows: `winget install Git.Git GitHub.cli`, `gh auth login`, then `git clone https://github.com/jwh3times/hopover.git C:\dev\hopover`. On Linux: `sudo apt install git` (or `sudo dnf install git` / `sudo pacman -S git`), then `git clone https://github.com/jwh3times/hopover.git ~/hopover`.
- **Back up:** `New-Backup.ps1 -Destination <USB drive> -CopyTo "<Google Drive>:\My Drive\Hopover Backups"`. It runs the four capture scripts, saves the copy and tests it with the password.
- **Check I'm ready:** `Test-WipeReady.ps1 -Backup <file>,<copy>` must print **READY**; then tick off its "confirm yourself" list. Without the page, list the drives the reinstall wipes in the `wipedDrives` Option. If it exits 2, run **Check I'm ready** on the page and confirm the Proton Drive upload after checking it online.
- **Restore on Windows:** run `.\Restore.ps1 -Backup "<path>\<name>.hopover.7z"` twice, from the tool folder. Each run asks for the Backup's password, and they share one unpacked copy, which you delete once the restore is finished (the run says where it is, and **I'm done** on Hopover's page deletes it for you). Optional first: `.\Show-RestorePlan.ps1` to check or change the plan; **Preview restore** shows what will happen.
  1. **Elevated** PowerShell: drivers, Wi-Fi networks, drive letters, machine preferences and Windows features, Chocolatey, machine env vars, hosts and app data (`app-data` runs at both prompts). When a step needs Windows to restart (a driver, a Windows feature or an installer), the run stops after it and says so: restart, then run it again.
  2. **Normal** PowerShell: Wi-Fi networks (any the elevated run didn't add), winget apps, Your files, browser bookmarks and extension lists, printers (to the to-do list), preferences, env vars and PATH, git config, cloning repos, dev extras, dev packages, VS Code, Terminal, Claude Code, Codex, app data and Docker volumes. An installer that needs a restart stops it the same way.
  3. Work through the to-do list it prints, under "Still to do by hand". To finish an item that waits on an app opened once, run both again: every step is safe to run again, and what's already there is left alone.
- **Restore on Linux:** `linux/restore-linux.sh --backup "<path>/<name>.hopover.7z" --dry-run`, read the plan, then the same without `--dry-run` (as your user; it asks for sudo). Work through the report's "Still to do by hand" and "No Linux version" lists, and delete the unpacked copy it names once the restore is finished.
- **Without a Backup:** set up a data folder (`config.json` needs at least `migrationRoot`, on a drive you'll keep; see the README's [The data folder](README.md#the-data-folder)), run the capture scripts one by one as the README's [From the command line](README.md#from-the-command-line) shows, commit and push the data folder (and the tool, if you changed it), let the cloud backup service upload the new archives on the drive with `<migrationRoot>`, and on the new PC clone it back to `data\` (`~/hopover/data` on Linux) before you restore without `-Backup`.

| Script | Run | What it does |
| --- | --- | --- |
| `Hopover.cmd` | both | Double-click it: Hopover's page in your browser. **Back up** there shows the groups it found on this PC to turn off, and **Customize…** every item, then runs `New-Backup.ps1` in the background. **Restore** there opens a Backup it finds on this PC (or one you choose), shows the groups it holds to turn off, and **Customize…** every item, then restores it with `Restore-Backup.ps1` and keeps the to-do list it leaves. **Check I'm ready** there runs `Test-WipeReady.ps1` on the Backup you tick, with a switch for each drive the reinstall wipes and the "confirm yourself" items as tick boxes it remembers. |
| `New-Backup.ps1` | old PC | Checks there's room, runs the four capture scripts below and makes an encrypted Backup by default. [Some plan choices only affect Restore](README.md#what-the-plan-leaves-out-of-a-backup). Keep `<name>.hopover.7z` or all its numbered pieces together with the `Hopover` folder and `START HERE.txt`. With `-CopyTo` it saves a second copy and tests it with the password. On Windows, open the file or the first piece (`.001`) with **Restore** or `Restore.ps1 -Backup <file>`. |
| `Catalog-InstalledApps.ps1` | old PC | Lists installed, Store and portable apps and runs `winget export`. |
| `Export-Settings.ps1` | old PC | Writes `settings\`: PATH, env vars (passwords and keys withheld), Windows preferences, printers, drive layout, hardware, dev config and package lists, VS Code, Terminal, Claude Code, Codex, startup apps, and `settings\dev\repos.md` (work not in git). |
| `Set-WindowsPreferences.ps1` | both | Captures and applies Explorer, taskbar, theme, input, Game Bar, power plan, time zone, long paths, Developer Mode and optional features. |
| `Backup-Extras.ps1` | old PC | Archives Your files (Desktop, Documents, Pictures, Music, Videos, Downloads), app data, each Chrome, Edge and Firefox profile's bookmarks and extension list, files cloud backups skip, dev extras and Docker volumes to `<migrationRoot>\extras`, and the Wi-Fi networks with their keys when asked (a Back up that includes passwords and keys asks). See [which items the plan leaves out](README.md#backup-extrasps1-old-pc). |
| `Save-Drivers.ps1` | old PC, elevated | Exports every third-party driver to `<migrationRoot>\drivers`, including network drivers. |
| `Measure-Backup.ps1` | old PC | Looks through this PC for what a Back up would hold, with sizes, and archives nothing. Hopover's **Back up** runs it for you. |
| `Show-RestorePlan.ps1` | both | A page in your browser to look through the exports and untick anything you don't want restored. Saves `restore-plan.json`. |
| `Test-WipeReady.ps1` | old PC | The Ready check for a Backup: exits 0 only when a copy survives the wipe and every copy that survives opens with its password, it was made in the last day, your files are backed up somewhere, and every repo is pushed. |
| `Restore.ps1` | new Windows | Does the scriptable setup. Run it once elevated and once normally; every step is safe to rerun. |
| `Restore-Backup.ps1` | new Windows | Restores a Backup in one go, with one administrator prompt: runs `Restore.ps1` elevated, then normally, then elevated again for app data under Program Files. Hopover's **Restore** runs it for you. |
| `hopover.sh` | Linux | Run `bash "<Hopover folder>/hopover.sh"` as your normal user. It asks for your sudo password once and opens Hopover's page. **Back up** runs `linux/backup_job.py` with your [plan choices](README.md#what-the-plan-leaves-out-of-a-backup) and leaves a `Hopover` folder and `START HERE.txt` beside the Backup. **Also save a copy to** saves and tests a second copy. Before wiping a Linux PC, use [Check I'm ready](README.md#check-im-ready) to test the copies and mark the whole disks you'll erase. **Restore** lets you open a Backup, choose and preview what comes back, then restore with `restore_linux.py` and work through the to-do list. |
| `linux/ready.py` | old Linux PC | The Ready check for a Backup, on a Linux PC you're about to wipe: `python3 linux/ready.py <file> <copy>` exits 0 only when a copy survives the wipe of every whole drive the reinstall erases, every copy that survives opens with its password, it was made in the last day, your files are backed up somewhere, and every repo is pushed. |
| `linux/restore-linux.sh` | Linux | Adds your Wi-Fi networks, installs Linux equivalents of your apps, puts back Your files and browser bookmarks, puts your printers on the to-do list, and restores dev config, repos and extras. |
