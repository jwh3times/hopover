# Hopover

![Hopover. Fresh install. Familiar PC.](docs/brand/campaign/readme-banner.png)

**Fresh install. Familiar PC.** Hopover backs up your apps, settings and files on Windows or Linux. Restore them on a fresh install of either system, even when you switch from one to the other. On Linux, Hopover finds matching packages for Ubuntu, Debian, Linux Mint, Pop!_OS, Fedora, Arch, CachyOS and other apt, dnf or pacman distros.

Use Hopover's page in your browser to **Back up** on the old PC and **Restore** on the new one. Before you wipe the old PC, run **Check I'm ready** on the old PC's page. See the [reinstall checklist](CHECKLIST.md) for the steps from a Windows PC.

macOS and Windows on ARM aren't supported yet; the layout (`linux\` beside the Windows scripts, per-platform catalogs) leaves room for them.

## Get Hopover

Download `hopover-<version>.zip` from [Hopover's website](https://hopover.dev), or from the latest [release](https://github.com/jwh3times/hopover/releases/latest). It carries the 7-Zip that opens a Backup on Windows (`lib\7zr.exe`, with its licence notice), so a Windows PC with no network yet can open one. (To work on Hopover itself, clone it instead: see [For developers](#for-developers).)

- **On Windows**, unzip it (for example to `C:\dev\hopover`) and double-click **`Hopover.cmd`**. It opens Hopover's page in your browser, and needs nothing installed: Windows PowerShell 5.1, which runs it, is built in.
- **On Linux**, unzip it, open a terminal and paste one line, with the path of the Hopover folder:

  ```bash
  bash "/media/$USER/USB/Hopover/hopover.sh"
  ```

  A file manager can't be counted on to run a script from a USB drive, so this is the one line you type. Run it as your normal user, not with sudo: it asks for your sudo password once, installs what it needs, and opens Hopover's page in your browser (see [hopover.sh](#hopoversh-linux)).
- **On the new PC**, Hopover is already beside your Backup: a Back up leaves a copy of Hopover, with that 7-Zip, in a `Hopover` folder beside the Backup, with `START HERE.txt`, so the new PC can start the restore from that drive, a Windows PC with no network. (A Back up on Linux from a clone usually has no such 7-Zip to leave, and `START HERE.txt` then says the Windows PC needs the network.) Double-click `Hopover.cmd` in that folder on Windows, or paste the line above, with that folder's path, on Linux.

## Back up

On Windows and Linux, choose a name that's free in both the save folder and any folder you pick for a second copy. Hopover checks before it starts backing up. Even one piece of a split Backup takes the name. On a drive that ignores case, changing `Laptop` to `laptop` won't help. Try adding the date instead.

On the old PC, double-click **`Hopover.cmd`** and click **Back up**.

- **What to back up.** The first time Back up opens, it [scans this PC](#measure-backupps1-old-pc) in the background. It lists the groups it found (Apps, Your files, Settings, Games, Developer tools), each with its size and a switch. Amber means a group holds an item over 50 GB. Turn off a group to skip restoring it. Some choices affect only Restore, and Hopover keeps items another system still needs. [See what the plan leaves out of a Backup](#what-the-plan-leaves-out-of-a-backup). Hopover shows the latest scan until you choose **Look again**. It keeps only that scan, including your redacted settings, unencrypted.
- **Customize…** lists every item that look found, with its size, the steps under their groups, to untick one by one, and **Preview restore**, which shows what a restore would do on this PC as though the items found were already in a Backup, and changes nothing. A synced folder (one OneDrive or Dropbox keeps online) starts unticked, since it comes back when you sign in to that service: tick it to put it in the Backup. **Back to Back up** saves the plan and returns to the form as you left it.
- **Name, password and where to save it.** Give the Backup a name and a password (typed twice; **Show** shows it, and **Suggest one** makes one of four random words). Write the password down somewhere other than this PC: a forgotten one can't be recovered. Then say where to save it: type a whole folder such as `E:\Backups`, **Choose…** one, or click one of the places it suggests. A folder that isn't there yet is made, as long as the folder it would go in is there. The suggested places come with their free space: USB drives first, then a `Hopover Backups` folder in each OneDrive and Dropbox folder, in Google Drive's My Drive and in each Proton Drive folder Hopover recognises, then this PC's other drives. The Windows drive isn't offered, a FAT32 drive says the Backup goes in pieces, and a drive you said you'll wipe (in **Check I'm ready**) is shown but can't be picked.
- **Proton Drive on Windows.** Hopover looks for your account's My files folder on a fixed drive when Windows reports Proton Drive is connected and idle. If the folder doesn't appear, use **Choose…**. A suggestion can still appear while sync is paused. Check the upload online before relying on it. Hopover still backs up the folders you select under **Your files** even when Proton Drive syncs them.
- **Also save a copy to**, with its own folder and suggested places, saves a second copy of the Backup there and tests it with the password before the Back up says it's done. If the copy fails, what it copied is removed and the Back up says so, but the Backup itself is kept where you saved it.
- **The setup we recommend:** save the Backup on a USB drive, and **Also save a copy to** the `Hopover Backups` folder Back up suggests in Google Drive's My Drive (or in OneDrive). The USB copy restores at once on the new PC, and the cloud copy covers a lost drive. **Check I'm ready** opens both copies with the password, and any copy that doesn't open fails the check; it says **Ready to wipe** only once you tick that the cloud copy has finished uploading.
- **Include passwords and keys**, ticked to start with, keeps them in the encrypted Backup, so the restore puts them back ([what they are](#new-backupps1-old-pc)); untick it to set them up by hand instead.
- **Room first.** Before anything is backed up, it checks there's room, from the sizes of its latest look, and stops when there isn't, saying how much each drive needs and has free (the copy's drive too). The estimate includes the Docker volumes you keep where Docker reports a size. If Hopover warns that some sizes are unknown, leave extra room for those volumes. Choose **Look again** to retry the scan.
- **If either destination uses FAT32**, Hopover splits the Backup and any second copy into numbered pieces. Keep each set together and open the first piece (`.001`). Beside the Backup, and beside its copy, it leaves a `Hopover` folder and `START HERE.txt`.
- **Administrator rights, once.** Steps that need administrator rights (the drivers) run first: Windows asks for the rights once, as the Back up starts, and everything else runs as you, so the files it writes belong to you. Say No and the Backup is made without the drivers, with a note that says so; if the window with administrator rights stops before it saves them, the note says where its log is (`admin-steps.log`, in the job's folder under `%LOCALAPPDATA%\Hopover\jobs`).

Leave Hopover's window open until it says the Backup is made. Back up runs the same [New-Backup.ps1](#new-backupps1-old-pc) as the command line, so it makes the same Backup.

### Back up on Linux

**Back up** on a Linux PC makes a Backup of it, as on Windows. Give it a name, a folder and a password. **Choose…** opens the desktop's folder dialog, or the page browses the folders itself where there is none.

**What to back up** shows the groups the scan found (Apps, Your files, Settings, Developer tools) with their sizes. Turn off a group to skip restoring it. In **Customize…**, you can turn off individual steps, untick items and **View** config files. [Which choices leave items out of the Backup?](#what-the-plan-leaves-out-of-a-backup) On Linux, **Preview restore** needs an [open Backup](#restore-on-linux) because the scan has no archives.

**Your files** includes Desktop, Documents, Pictures, Music, Videos and Downloads from your Linux desktop’s XDG settings. You can untick a whole folder or any folder directly inside it. Loose files go with the whole folder. Hopover skips disabled folders, symbolic links, private application folders and the dev root. A nested XDG folder has its own choice. When two XDG names point to the same folder, the first in the list above owns it. Names that differ only in case share a checkbox. Review these choices before backing up, especially if you keep cloud copies in those folders.

It also backs up your apps (by their menu launchers), your developer settings, your dev folders and Docker's named volumes, with the Options, restore plan and notes of your data folder, in an encrypted Backup. **Include passwords and keys**, ticked unless you untick it, adds the values of your secret environment variables, the originals of the files it redacted, the repos' gitignored local files, your `~/.ssh` and supported Wi-Fi profiles.

**Docker volumes.** If the `docker` command is missing, Hopover skips volumes without a warning. If Docker is stopped, doesn't answer within 30 seconds or can't list its volumes, the page tells you why the volumes were left out. Start Docker if it's stopped, or restart it if it didn't answer or couldn't list volumes. After a scan, choose **Look again**. If you already made the Backup, back up again to include the volumes.

**Wi-Fi** appears in Customize by saved NetworkManager connection name. The scan requests names without keys. With **Include passwords and keys** on, Hopover saves selected open, Enhanced Open and supported personal networks using keys available to your account. It reports unsupported profiles or unavailable keys as an extras problem. Keep the details for joining those networks by hand, including enterprise and WEP networks.

**Browsers and printers** appear under Settings. In Customize, choose Chrome, Edge and Firefox profiles and CUPS printers individually. Hopover saves bookmarks and extension lists even when passwords and keys are off. Firefox uses its newest dated bookmark backup, so very recent changes may be missing. On Restore, follow the to-do list to import bookmarks, reinstall extensions and set up printers. The printer list keeps queue names and connection types without device addresses.

On Linux, Hopover looks for Firefox profiles in `~/.mozilla/firefox`, in Snap and Flatpak installations and under `mozilla/firefox` in your configuration folder (`$XDG_CONFIG_HOME` if it’s an absolute path, otherwise `~/.config`). Customize lists each profile folder at most once. Two folders with the same profile name get separate choices.

**Room first.** Hopover uses the sizes from its latest look to estimate how much space your choices need before compression. It checks the temporary folder, the folder where you save the Backup and the copy's folder. Those on one drive need room for all of them at once. If space is short, Hopover stops before backing anything up and shows how much space you need and how much is free. Allow extra room for Docker volumes and uncommitted changes in your repos, which the scan lists without sizes.

**Where to save it.** Type a whole folder such as `/media/you/USB`, **Choose…** one, or click a suggested place. Each shows its free space. USB drives and memory cards come first, then a `Hopover Backups` folder in each Dropbox folder, then this PC's other drives. Hopover looks for writable drives mounted under `/media`, `/run/media` or `/mnt`. It doesn't find OneDrive, Google Drive or Proton Drive folders on Linux. A folder that isn't there yet is made if you can write to its parent.

A place is greyed out if the reinstall wipes any disk it uses, if you've marked one in `linux.wipedDrives`, or if Hopover can't tell whether it will survive. For example, `/mnt/data` can be a separate partition on the same disk as Linux. You can still type the path for an extra copy. A Dropbox folder stays available even on a disk you'll wipe. Check that Dropbox finishes uploading before you erase it.

**Also save a copy to** saves a second copy of the Backup in another folder, with the same suggested places, and tests it there with the password before the Back up says it's done. It never overwrites a file already there. If the copy fails, or you stop it, what it copied is removed and the Backup itself is kept.

**On a FAT32 drive**, such as most USB sticks, no file can pass 4 GB, so when the Backup or its copy goes on one, Hopover saves both in pieces (`<name>.hopover.7z.001`, `.002`, ...). Keep the pieces together: a restore takes them as one Backup, by the first piece.

**Hopover beside it.** Beside the Backup, and beside its copy, it leaves a `Hopover` folder and `START HERE.txt`, as on Windows, so the new PC can start the restore from that drive. A `Hopover` folder it didn't make stays as it is. If it can't leave either one, the page says so and the Backup is kept.

Hopover builds the Backup first in a folder only you can read, and removes that folder when it's done; **Stop…** removes the part-written Backup too. Desktop settings aren't backed up on Linux yet. How it works: [hopover.sh](#hopoversh-linux).

## Check I'm ready

Before you wipe, open **Check I'm ready** on the old PC's page. Tick every copy of the Backup you plan to restore. Hopover looks in the same places as Restore. Use **Choose file…** to add a copy it missed.

Hopover ticks the copies from your last completed check. If you've made a Backup since then, it ticks the new Backup and its second copy instead. If the second copy failed or you stopped it, Hopover still offers the original. The result on the page belongs to the last completed check. Run **Check** on the new Backup before you wipe.

- Type the password again and click **Check**. Hopover tests each copy where it's saved and shows how to fix each failure. At least one copy must survive the wipe. Every surviving copy must open with the password and use a format this version of Hopover can read. The Backup must meet the [age limits](#test-wipereadyps1-old-pc), Your files must be in the Backup or a cloud backup service, and every repo's work must be pushed.
- If a saved Windows check asks you to verify `hopover.json`, click **Check** again. The earlier check didn't confirm that Hopover could read that file.
- **The drives.** Turn on the switch for each internal drive you plan to erase. Hopover saves the choice and updates the result without asking for the password again. Run **Check** again after making changes such as pushing a repo or plugging in a USB stick.
  - On Windows, the Windows drive always counts as wiped. Hopover saves the other drive letters in `wipedDrives`.
  - On Linux, the installer can erase every partition on a disk. Hopover always counts disks holding the system or your home folder as wiped. Identify the others by model, size and the volumes they hold. Hopover saves their IDs in `linux.wipedDrives`. If Hopover can't identify a disk, don't rely on a copy there.
- **Confirm yourself.** Tick each item once you've checked it, including whether a synced copy has finished uploading. Hopover remembers these ticks in `ready-confirmed.json` in `%LOCALAPPDATA%\Hopover` on Windows or `~/.local/state/hopover` by default on Linux.
  - On Windows, if the only way to keep the Backup is through Proton Drive, check online that the copy and all its pieces have finished uploading before you tick its box. Hopover remembers that tick for this check only. Run **Check** again and you'll need to confirm the upload again. If another copy survives or you keep the drive holding the local copy, Hopover skips this question.

It says **Ready to wipe** once every rule passes and every box is ticked. Don't wipe until it does. On Linux you can also [run the check in a terminal](#readypy-linux).

## Restore

On the new Windows PC, double-click **`Hopover.cmd`** (in the `Hopover` folder beside the Backup, or from the release zip) and click **Restore**.

- **Pick the Backup.** Restore lists the Backups it finds, newest first, with their dates and sizes: in the root and the `Hopover` folder of every fixed and removable drive, in Desktop, Documents, Downloads and OneDrive (two folders deep), in the `Hopover Backups` folder Back up suggests in Google Drive's My Drive and in each recognised Dropbox or Proton Drive folder (one folder deep), and in the folder Hopover was started from and the one above it. Network drives are left out, since a disconnected one can hold the search up; **Choose file…** opens Windows' file dialog for a Backup kept anywhere else, or renamed, and **Look again** searches once more.
- **Open it.** Type its password (nothing, for a Backup made without one) and click **Open**: Hopover checks the password and unpacks the Backup into its copy (see [the to-do list](#the-to-do-list)), restoring nothing and asking for no administrator rights. A wrong password, or a Backup made by a newer Hopover, stops Open before anything is unpacked; after a wrong or missing password, or a Backup that isn't there any more, **Try again** returns to the form with that Backup still picked.
- **Choose what comes back.** The page then shows the groups the Backup holds, each with a switch, **Customize…** to untick single items (its **Back to Restore** keeps your choices), and **Preview restore**, which shows what a restore would change on this PC, and changes nothing. Your choices are saved in the copy's own `restore-plan.json`, never in the Backup file or your data folder, so opening the same Backup again keeps them; left alone, they are the plan the Backup carries. One Backup is open at a time, until a Restore runs from it: coming back to Restore says which, with **Carry on** to its choices, and opening another deletes the first one's copy.
- **Restore it.** Click **Restore**: it restores from the copy, without the password again, with your choices and the Options the Backup carries. Windows asks for administrator rights once, as it starts; choose Yes. Hopover then runs the steps that need them (drivers, drive letters, Windows settings for the whole PC, Chocolatey, system environment variables, hosts), with your Wi-Fi networks right after the drivers, so the PC gets online before the apps install; your own steps as you (apps, Your files, your settings, repos, ...); and last the app data under Program Files, once the apps it belongs to are installed. Say No and only your own steps run, with a to-do item that says to restore again.
- A Hopover started with administrator rights restores nothing, since your own steps would belong to Administrators.

Hopover restores it in one go, and its start page then shows what's left for you to do. How it works: [Restore-Backup.ps1](#restore-backupps1-new-windows-pc).

### Restore on Linux

Get Hopover onto the Linux install (the `Hopover` folder beside the Backup, the release zip, unzipped, or a clone), mount the drive with your Backup, and paste the one line from [Get Hopover](#get-hopover). Click **Restore**:

- **Pick the Backup.** It lists the Backups it finds, newest first, with their dates and sizes: in the top folder and the `Hopover` folder of every mounted drive (`/media/<user>/<drive>`, `/media/<drive>`, `/run/media/<user>/<drive>`, `/mnt/<drive>`), in the `Hopover Backups` folder Back up suggests in each Dropbox folder (one folder deep), in your Downloads folder (the one `XDG_DOWNLOAD_DIR` names, two folders deep), and in the Hopover folder and the one it is in. **Choose file…** opens the desktop's file dialog (`zenity`, or `kdialog` on KDE) for a Backup kept anywhere else, or renamed; where there is no dialog to show (neither is installed, there's no display, or the dialog fails to open), the page browses the folders itself, showing folders and 7-Zip files, with shortcuts to Home, Downloads and the mounted drives.
- **Open it.** Type its password and click **Open**. Hopover checks the password and unpacks the Backup to `~/.local/share/hopover/restore/<Backup name>` or reuses that copy. Nothing is restored yet. A wrong password or a Backup made by a newer Hopover stops Open before it unpacks anything.
- **Choose what comes back.** Start with the plan the Backup carries. Turn off whole groups or use **Customize…** to untick individual items. **View** shows a config file or lists the files in a saved zip. **Back to Restore** saves your choices in the unpacked copy's `data/restore-plan.json`. The Backup file and your data folder stay unchanged. If you leave the page, choose **Carry on** when you return to Restore. **Preview restore** runs a dry run against the open copy and shows its report without changing your files.
- **Restore it.** Click **Restore** to run the [Linux restore](#linux-restore) from the copy with your choices and the Options the Backup carries. You won't need the Backup password again. Hopover uses the sudo password you gave `hopover.sh`.

Leave the terminal open until the restore is done. Its start page then shows what's left for you to do. Log out and back in afterwards, so PATH, secret environment variables and group changes (docker) apply.

### The to-do list

What a Restore leaves for you (signing in, apps winget can't install, app data waiting on its app, passwords and keys to set from your password manager, bookmarks to import, browser extensions to install again, printers to set up) stays on Hopover's start page, every time it opens, until you tick each item. Restoring again keeps what you ticked.

- **The unpacked copy.** The list also shows the unpacked copy, `%LOCALAPPDATA%\Hopover\restore\<Backup name>`, and its size: it holds the Backup's files unencrypted, so Hopover deletes it when you click **I'm done** or tick the last item, never while a Restore or an Open is running. A Backup opened but not restored yet is on the list too, as its copy alone, so **I'm done** deletes that copy as well. Opening or restoring another Backup deletes the earlier one's copy, and starts its own list: the earlier Backup's items don't carry over. Hopover never deletes a folder there that it didn't unpack. A [Restore.ps1](#restoreps1-new-windows-pc) `-Backup` run records its copy on the same list.
- **Apps winget can't install.** On Windows, the to-do item points to the catalog in the unpacked copy. If you've already clicked **I'm done**, open the original Backup in 7-Zip with your password. Open `data\Installed-Apps-Catalog.md` and look under “Not Available via winget” for the apps to install by hand.
- **Finish it.** An item that waits on an app being opened once (Windows Terminal, Docker Desktop, the app data of Stream Deck, SimHub, games and the like), on dev tools being installed, or on Wi-Fi working (a PC whose Wi-Fi adapter has no driver yet) has **I've opened it, finish it** (or **I've installed them, finish it**, or **Wi-Fi works now, finish it**): open the app, then click it, and Hopover runs just that step again from the unpacked copy, with no password to type, and ticks the item when it's done.
- **On Linux** the list holds apps with no Linux version, apps that didn't install or aren't in the catalog, sign-ins, passwords and keys to set from your password manager, MCP servers to add and Wi-Fi networks to join by hand, Docker volumes to restore again when Docker didn't answer, bookmarks to import, browser extensions to install again, printers to set up, and config files set aside to merge by hand. It is kept in `~/.local/state/hopover/todo.json` (under `$XDG_STATE_HOME` if set), with the jobs, and only you can read that folder. The list also shows the unpacked copy, which holds the Backup's files unencrypted: Hopover deletes it when you click **I'm done** or tick the last item, never while Open or Restore is running. You can also use **I'm done** to delete the copy without restoring. Opening a different Backup replaces the earlier copy and clears its to-do list.

### A restart in the middle

When a step needs Windows to restart before the rest can work (a driver or a Windows feature that finishes installing then, or an installer that exits with 3010), the Restore stops after it and waits, and the page says so with **Restart now…** (confirmed, and only when you click it) and **Stop this restore…**.

- Hopover adds a RunOnce entry, so as you sign in again Windows starts `Hopover.cmd -Resume`, which carries on from the next step by itself, from the unpacked copy, keeping the to-do list so far. Stopping the waiting Restore removes the entry, and so does the Restore that carries on.
- When the entry is gone but the Restore still waits (you restarted without Hopover carrying on), the page offers **Carry on now** in place of **Restart now…**.
- While a Restore waits, Hopover starts no other Restore and no **finish it**, and keeps the copy it carries on from: **I'm done** works again once it has finished or been stopped.

### While Hopover runs

- **It runs in the background.** Closing the browser tab doesn't stop it, and opening Hopover again shows how it's going. Only closing Hopover's window (on Linux, the terminal), or **Stop…** confirmed on the page, ends it; either way its working copy is removed, and so is the Backup unless it had finished packing. Once packing finishes, the page tells you where the Backup is saved. Stopping during the second copy removes its unfinished pieces and keeps the first Backup. A stopped Restore keeps what it restored so far, since every step is safe to run again, and a stopped Restore or Open removes a copy it had only partly unpacked.
- **One Hopover at a time.** Starting it again while it runs just opens the page again.
- **One dialog at a time.** While you choose a folder or a Backup, you can still check progress and use **Stop…** in another tab. Finish choosing or cancel before opening another dialog. If you close the tab that opened it, Hopover closes the dialog after two minutes.
- **Only you can reach it.** The page is served on this PC only, every request to its API needs a token that changes each run, and the page can reach nothing but Hopover itself. Hopover makes no network request of its own except downloading 7-Zip when no copy came with it (and, when it restores, the apps it installs; on Linux, also what it needs to run).

## What's covered and what isn't

A Backup made on Windows holds, and **Restore** puts back:

- **Apps:** every winget and Chocolatey app, installed again (on Linux, the closest Linux packages; what has no Linux version is listed with alternatives). Apps winget can't install go on the to-do list.
- **Your files:** Desktop, Documents, Pictures, Music, Videos and Downloads, into the new account's own folders, never replacing a file already there. A folder OneDrive or Dropbox syncs is left out unless you tick it in **Customize…**, since it comes back when you sign in.
- **Settings:** Windows preferences (Explorer, taskbar, theme, mouse and keyboard, Game Bar, power plan, time zone, optional Windows features), environment variables and PATH, the hosts file, drive letters (by volume label), the data of the apps Hopover knows ([catalog/app-data.json](catalog/app-data.json)), `.exe`, `.iso` and similar files cloud backup services skip, each Chrome, Edge and Firefox profile's bookmarks and extension list, and your printers (on the to-do list, to set up again), the drivers, and your Wi-Fi networks.
- **Games:** the game data in that catalog, such as World of Warcraft's settings and addons, SimHub's dashboards, and Steam's userdata when you include it.
- **Developer tools:** git and npm config, your repos (cloned again), dev folders that aren't git repos, uncommitted changes, global npm, .NET, Go, Cargo, uv and PowerShell packages, VS Code, Windows Terminal, Claude Code and Codex (config, memory and MCP servers), and Docker's named volumes.
- **Passwords and keys**, in an encrypted Backup unless you untick **Include passwords and keys**: your secret environment variables, the tokens in settings files, your local `.env` and secret files, your `.ssh` folder, and your Wi-Fi networks' keys.

The Linux restore puts back the apps, Your files, browser bookmarks, printers (to the to-do list), Wi-Fi networks, secret environment variables and the developer tools; Windows' own settings, drivers and app data stay behind. For a Linux source, the destination distro chooses how to install each app from its catalog key. Unmapped launchers go on the to-do list. Linux Git settings keep their credential helpers. A Backup made on Linux holds its apps, your files, settings, browser bookmarks and extension lists, printers, developer setup and optionally Wi-Fi networks ([Back up on Linux](#back-up-on-linux)).

**Not covered:** sign-in sessions, credential stores (Windows Credential Manager) and browser cookies, which are never in a Backup (sign in again on the new PC); passwords and keys a Backup doesn't hold (set them from your password manager); mail stores; video editor projects; apps whose settings live in the cloud; and apps winget can't install. These are listed under "Not covered by the scripts" in [CHECKLIST.md](CHECKLIST.md), and the restores put what they can't do on the to-do list. Keep notes specific to your own PC in `NOTES.md` in your data folder; the restore plan page shows it.

## For developers

Everything below is for running Hopover's scripts from the command line, working on Hopover, or keeping your exports in a data folder of your own. The page runs these same scripts.

### Requirements

- **Windows:** Windows PowerShell 5.1 (built in) or PowerShell 7. Run scripts from the tool folder:

  ```powershell
  powershell -ExecutionPolicy Bypass -File .\<Script>.ps1 [options]
  ```

  From a PowerShell window, `.\<Script>.ps1` works too. **From bash** (Git Bash, or `!` in Claude Code), `./<Script>.ps1` fails with a syntax error because bash can't run PowerShell; use `powershell -ExecutionPolicy Bypass -File ./<Script>.ps1`. List options take comma-separated values, e.g. `-Steps winget,vscode`.
- **Linux:** bash and an apt, dnf or pacman distro with Python 3.10 or newer (Ubuntu 22.04, Debian 12, Fedora 35 and later all ship it). `hopover.sh` and `restore-linux.sh` install `python3` and `curl` themselves if they're missing, and 7-Zip (the distro's `7zip` package, or `p7zip` where there is none, as on Fedora 41 and 42; `restore-linux.sh` only for a Backup), and stop if `python3` is older than 3.10. Hopover's page also needs a browser, and uses `zenity` or `kdialog` for **Choose file…** and **Choose…** where there is one.
- **A clone** works as the release zip does, but has no `lib\7zr.exe` (the zip leaves out the development files and adds it): it downloads that 7-Zip on first use (see [New-Backup.ps1](#new-backupps1-old-pc)). Set one up, with a data folder, as [The data folder](#the-data-folder) says.

### From the command line

#### On the old PC (before wiping)

What **Back up** and **Check I'm ready** do, step by step:

```powershell
.\Catalog-InstalledApps.ps1         # apps -> data\Installed-Apps-Catalog.md, data\winget-packages.json
.\Export-Settings.ps1               # settings -> data\settings\
.\Backup-Extras.ps1                 # extras -> <migrationRoot>\extras (start Docker Desktop first)
.\Save-Drivers.ps1                  # elevated prompt; drivers -> <migrationRoot>\drivers
.\Show-RestorePlan.ps1              # optional: untick what you don't want -> data\restore-plan.json
cd data; git add -A; git commit -m "Refresh exports"; git push; cd ..
.\New-Backup.ps1 -Destination E:\   # an encrypted Backup of all the above
.\Test-WipeReady.ps1 -Backup "E:\<name>.hopover.7z"   # must print READY
```

Don't wipe until `Test-WipeReady.ps1` prints **READY** (or **Check I'm ready** says **Ready to wipe**) for your Backup and you've worked through its "confirm yourself" list.

#### On a new Windows PC

```powershell
winget install Git.Git GitHub.cli
gh auth login
git clone https://github.com/jwh3times/hopover.git C:\dev\hopover
gh repo clone <you>/hopover-private C:\dev\hopover\data
cd C:\dev\hopover
```

Then, with the drive that holds `<migrationRoot>` plugged in:

1. Optional: `.\Show-RestorePlan.ps1` to check the plan, change it, and **Preview restore**.
2. Elevated PowerShell: `.\Restore.ps1`
3. Normal PowerShell: `.\Restore.ps1`
4. Work through the to-do list it prints, under "Still to do by hand".

Each run does only the steps that suit that kind of prompt and skips anything already in place, so you can rerun it whenever you like. Run with `-DryRun` first to see what it would change. With a Backup, give each run `-Backup "<path>\<name>.hopover.7z"` (see [Restore.ps1](#restoreps1-new-windows-pc)).

#### On Linux

With the drive that holds your Backup mounted:

```bash
git clone https://github.com/jwh3times/hopover.git ~/hopover
cd ~/hopover
linux/restore-linux.sh --backup "/media/$USER/USB/Laptop 2026-11-27.hopover.7z" --dry-run   # see what it would do
linux/restore-linux.sh --backup "/media/$USER/USB/Laptop 2026-11-27.hopover.7z"             # do it; asks for sudo when needed
```

Run it as your normal user, not with sudo. It asks once per run for the password of an encrypted Backup. It ends with a report of what was installed, what has no Linux version (with alternatives), and what's left to do by hand. See [Linux restore](#linux-restore) below.

Without a Backup, it restores from a data folder and the drive that holds `<migrationRoot>`, as before: clone your companion repo to `~/hopover/data` (or pass `--data <folder>` for a data folder elsewhere), and with that drive mounted it finds the extras archive by itself (or pass `--extras <folder>`).

#### Choosing what to restore (either PC)

```powershell
.\Show-RestorePlan.ps1
```

On Windows this opens a page in your browser that shows every exported item, step by step.

- **What's there:** apps, repos, extensions, settings, config files and archives, each with a "View" button for the exported file or the archive's contents.
- **How it compares with this PC:** "already here", "differs here" or "not here yet".
- **How big it is:** each item's size, where the export says it, with items over 50 GB marked in amber, and each step under the group that owns it.

In `Show-RestorePlan.ps1`, untick individual items or turn off a step, then click **Save plan**. That writes `restore-plan.json` in the data folder. If you keep that folder in Git, commit and push the plan. **Preview restore** saves the plan and runs `Restore.ps1 -DryRun`. Both restores share individual item choices. For example, an app you untick on Windows is skipped on Linux too.

On Hopover's page, **Customize…** saves your choices for Back up in the data folder. After you open a Backup, changes apply only to its unpacked copy (see [Restore](#restore)).

#### What the plan leaves out of a Backup

- **Individual items.** On Windows and Linux, Back up omits unticked personal folders, dev folders, SSH keys, Docker volumes, Wi-Fi networks and browser profiles. On Windows this also applies to app data, and on Linux to printers.
- **Steps and groups.** A group switch sets its restore steps for both systems. Turning off a step in **Customize…** affects one system. For a shared item you've left ticked, Back up omits it only if its step is off on both systems. For example, turning off the Windows app data step alone keeps selected SSH keys for Linux's `git-config` step when you include passwords and keys. Drivers are Windows-only, so turning off their step leaves them out.
- **Restore only.** Skipping an app or repo stops Restore from installing or cloning it. The app and repo lists stay in the Backup, as do exported settings such as Git config.

See [Backup-Extras.ps1](#backup-extrasps1-old-pc) for the Windows plan keys and [Back up on Linux](#back-up-on-linux) for what Linux captures.

### Options

Hopover's options live in `%LOCALAPPDATA%\Hopover\options.json` (on Linux, `~/.config/hopover/options.json`, or under `$XDG_CONFIG_HOME`). A `config.json` in the data folder is read as well, so a data folder set up before Options keeps working: each script starts from the defaults, applies `config.json`, then `options.json` over it key by key (one level deep for the sections), and its own parameters win over all of them. [config.example.json](config.example.json) lists every option. Every key is optional except `migrationRoot`. The `HOPOVER_OPTIONS` environment variable names another file to read in place of `options.json`; a Back up hands yours to its window with administrator rights this way, since that window may run as another account.

`options.json` sits on the Windows drive, which the reinstall erases. A Backup carries the Options it was made with (as its `data\config.json`), and a restore from it (`Restore.ps1 -Backup`, or Restore on Hopover's page) reads them from there. To restore without a Backup, keep them in the data folder's `config.json` (as in [The data folder](#the-data-folder)), which survives with the rest of your data folder.

| Key | Used by | Meaning |
| --- | --- | --- |
| `devRoot`, `repoDepth` | Export-Settings, Backup-Extras, Restore, Test-WipeReady; `repoDepth` also the Linux Back up and Ready check | Folder holding your git checkouts, and how deep to look for repos in it |
| `useOnlyRepos` | Export-Settings, Backup-Extras, Test-WipeReady, Linux Back up, Linux Ready check | Repos you only use and never push; their local changes aren't reported or archived |
| `migrationRoot` | New-Backup, Hopover, Backup-Extras, Save-Drivers, Restore | Folder on a drive that won't be wiped; gets `extras\` and `drivers\`, and is where `New-Backup.ps1` saves a Backup unless told `-Destination` (and the folder the page suggests) |
| `wipedDrives` | Test-WipeReady, Hopover | Drive letters the reinstall will erase, on Windows (Linux has `linux.wipedDrives`); the Windows drive always counts, listed or not. **Check I'm ready** on Hopover's page sets it in `options.json` with its drive switches |
| `excludedTypeRoots`, `maxFileMB` | Backup-Extras | Folders to search for `.exe`/`.msi`/`.dll`/`.iso` and similar files that cloud backups usually skip; per-file size limit |
| `portableRoots` | Catalog-InstalledApps | Where to look for portable apps |
| `appData.include` / `exclude` / `custom` | Backup-Extras; `include` and `exclude` also the Linux Back up | Optional app-data items to add, items to drop, and your own folders (see [catalog/app-data.json](catalog/app-data.json)) |
| `backup.provider`, `backup.maxRemainingMB` | Test-WipeReady; `backup.provider` also the Linux Ready check | The cloud backup service that keeps your files while a Backup leaves them out: `auto` (Backblaze if installed), `backblaze` or `none`; how much may still be uploading. On Linux Hopover can read no service's status, so `auto` finds none, and one you name here gives a warning to check it yourself |
| `confirm` | Test-WipeReady, Linux Ready check | Extra lines for its "confirm yourself" list |
| `linux.devRoot` | Linux restore, Linux Back up, Linux Ready check | Where repos are cloned on Linux, and the folder of git checkouts a Linux Back up and the Ready check read (default `~/dev`) |
| `linux.wipedDrives` | Linux Ready check and Back up | The other drives you'll erase, by the ID [ready.py](#readypy-linux) lists for each. The drives that hold the system always count, listed or not. Windows ignores it |
| `linux.prefer` | Linux restore | Order of install sources (default `vendor`, `distro`, `portable`, `flatpak`) |
| `linux.aur` | Linux restore | `auto` (use yay/paru if installed) or `never` |
| `linux.flatpak` | Linux restore | `false` to never use Flathub |
| `linux.nodeMajor` | Linux restore | Node.js major version for the NodeSource repo |
| `linux.extra`, `linux.skip` | Linux restore | Catalog keys or winget ids to add, or to leave out, on Linux only |

### Windows scripts

All of them but `Hopover.ps1`, `Restore-Backup.ps1` and `Invoke-AdminSteps.ps1` take `-DataDir`; settings come from the [Options](#options) and parameters override them. A parameter marked "for tests" swaps in a stand-in or a scratch place, so the tests never touch this PC.

#### Hopover.cmd and Hopover.ps1 (both)

Hopover's home page, in your browser: **Back up**, **Check I'm ready** and **Restore** ([ADR 0003](docs/adr/0003-powershell-and-a-browser-page.md)), as [Back up](#back-up), [Check I'm ready](#check-im-ready) and [Restore](#restore) above describe them. Double-click `Hopover.cmd`: it starts `Hopover.ps1` in Windows PowerShell 5.1 with the script execution policy bypassed for that run, so it works on a fresh install whatever the policy is, in a minimized window titled "Hopover is running — close this to stop".

- **Back up** runs [New-Backup.ps1](#new-backupps1-old-pc) as a job, after its look through this PC, [Measure-Backup.ps1](#measure-backupps1-old-pc), whose latest finished scan it hands over (`-ScanDir`) for the room check. Hopover keeps only that latest scan, in its job's folder under `%LOCALAPPDATA%\Hopover\jobs`; it holds the settings export, redacted as in a Back up, unencrypted. A group switch turned off goes straight into the plan, `restore-plan.json` in the data folder (see [what the plan leaves out](#what-the-plan-leaves-out-of-a-backup)), and its **Customize…** is the restore plan's view (as in [Show-RestorePlan.ps1](#show-restoreplanps1-both)) of what the scan found, in place of the form; its **Preview restore** runs `Restore.ps1 -DryRun` on this PC. Customize keeps your choices as the group switches do, so it has no **Save plan**, **Unsaved changes** or **Undo unsaved changes**: those are the standalone page's. The groups and the restore steps each one owns are in [catalog/groups.json](catalog/groups.json).
- **Check I'm ready** runs the Ready check, [Test-WipeReady.ps1](#test-wipereadyps1-old-pc), as a job.
- **Restore**'s **Open** runs [Restore-Backup.ps1](#restore-backupps1-new-windows-pc) `-OpenOnly` as a job, which checks the password and unpacks the Backup into its copy; its **Preview restore** runs `Restore.ps1 -DryRun` over the copy on this PC; and its **Restore** runs Restore-Backup.ps1 as a job from the copy.
- Like the restore plan page, it's served on `http://localhost` only (from port 8765, or the next free one), every request to its API needs a token that changes each run, and the page can reach nothing but Hopover itself. The token is in the address Hopover opens, not in the page, so another user signed in to the same PC can't use it; a page opened without it says to start Hopover again. Hopover makes no network request of its own except downloading 7-Zip when no copy came with it (the release zip carries one, and so does the `Hopover` folder a Back up on Windows leaves) (and, when it restores, the apps it installs).
- **Options:** `-Port`, `-NoBrowser`, `-Resume` (carry on a Restore that waited for Windows to restart, as the RunOnce entry does) (`Hopover.cmd` passes them on). For tests: `-BackupScript` (the script a Back up runs instead of `New-Backup.ps1`), `-ScanScript` (instead of `Measure-Backup.ps1`), `-AdminHelper` (the script a job runs instead of the administrator helper, without asking for administrator rights), `-SearchFolder` (look for Backups in this folder, two folders deep, instead of this PC's drives and your folders), `-ProbeFile` (a system probe fixture the Ready check and the suggested places to save read instead of this PC), `-RestartAfter <step>` (a Restore acts as though this step needed Windows to restart), `-RunOnceKey` (the registry key for the RunOnce entry) and `-RestartScript` (the script **Restart now…** runs instead of restarting Windows). It takes no `-DataDir`: it uses the data folder from `HOPOVER_DATA`, else `data\`.

#### New-Backup.ps1 (old PC)

Makes a **Backup** as `<name>.hopover.7z` or numbered pieces starting with `<name>.hopover.7z.001`. It runs `Catalog-InstalledApps.ps1`, `Export-Settings.ps1`, `Backup-Extras.ps1` and `Save-Drivers.ps1` into a staging folder, then packs it with 7-Zip ([ADR 0002](docs/adr/0002-one-encrypted-backup-file.md)).

```powershell
.\New-Backup.ps1 -Destination E:\                                  # asks for the password twice
.\New-Backup.ps1 -Destination E:\ -Name "Laptop before reinstall"
```

- **Encrypted by default:** AES-256 with the file names hidden too. It asks for a password (at least 8 characters) twice; a forgotten password can't be recovered. A program can pipe the password in instead: `... | powershell -File .\New-Backup.ps1 ...`. The password reaches 7-Zip only on its standard input, never a command line. `-NoEncryption` makes a Backup anyone can open, so it leaves out the extras that hold passwords and keys (`dev-local-files`, your local `.env` and secret files, `app-ssh`, your `.ssh` folder, and `wifi`, your Wi-Fi networks) and says so.
- **Passwords and keys:** an encrypted Backup includes them, so the restore puts them back and they don't land on its to-do list: the values of your secret environment variables, the tokens the settings export redacts from settings files (an `.npmrc` auth token, a password in a git URL, your MCP servers' header and env values, ...), your local `.env` and secret files, your `.ssh` folder, and your Wi-Fi networks with their keys. They sit in a part of their own (`secrets`, beside `data`, which stays redacted, and the extras `dev-local-files`, `app-ssh` and `wifi`). `-NoPasswordsAndKeys` (on the page, unticking **Include passwords and keys**) leaves them out; an unencrypted Backup never holds them. Sign-in sessions, credential stores (Windows Credential Manager) and browser cookies are never in a Backup: sign in again on the new PC.
- **Administrator rights, asked for once.** Saving the drivers needs them. From a normal prompt, Windows asks for them as the Back up starts, and the drivers are saved first, in a window of their own (`Invoke-AdminSteps.ps1`), which keeps what it printed in `%TEMP%\hopover-admin-steps-<time>.log`; everything else runs as you. Say No and the Backup is made without the drivers. From PowerShell opened as administrator nothing is asked.
- **Room first.** Before it asks for the password or stages anything, it estimates what the Backup will hold, before compression: the extras the plan keeps, sized from Hopover's latest finished look when the page runs it (`-ScanDir`), else measured there and then with `Backup-Extras.ps1 -ListOnly`, and the drivers, sized from Windows' driver store. It counts the named Docker volumes the plan keeps and warns how many it couldn't measure. Those volumes still go into the Backup. The margin covers the catalog and settings export. The estimate excludes uncommitted changes. The staging folder, the save folder and the copy's folder (`-CopyTo`) each need that estimate and a tenth more, at least 1 GB more, and those on one drive need their sum. Short of room, it stops, naming each drive with the space it needs and has free: free some, or choose another `-Destination` or `-StagingDir`. A drive whose free space can't be read, such as a network share, isn't checked.
- **On a FAT32 drive** no file can pass 4 GB, so when the save folder or the copy's is on one it saves the Backup in pieces of 4000 MB (`.hopover.7z.001`, `.002`, ...), unless `-SplitMB` gives another size. On exFAT and NTFS it's one file unless `-SplitMB` says otherwise. A restore takes a split Backup by its first piece.
- **Hopover beside it.** Beside the Backup it leaves a `Hopover` folder and `START HERE.txt`, so a new Windows PC can open the Backup without a network connection. The folder holds what the release zip holds, with the pinned `7zr.exe` as `lib\7zr.exe` and this Hopover's version in `lib\version.txt`: from a clone, what `git archive` gives of its last commit, and from a release copy, its files less its data folder (and the one `-DataDir` names), any save folders inside it, its Backups and its own `Hopover` folders. Your data folder is never copied. `START HERE.txt` lists every Backup in that folder and says how to restore one on Windows (`Hopover.cmd` in the `Hopover` folder) and on Linux (`bash Hopover/hopover.sh`). Each Back up into the folder writes `START HERE.txt` again. If you're running Hopover from that `Hopover` folder, Back up leaves it in place, even if you opened it through a short Windows path (8.3). Otherwise it replaces the folder only if Hopover wrote it (it holds a `.hopover-copy` file) and it holds no `data` folder. It leaves any other folder alone with a note. If it can't save Hopover, `START HERE.txt` points to an earlier copy with the marker and gives the download address in case Restore says it needs a newer version. Beside an unmarked folder it gives only the download instructions. Something going wrong here is a note at the end, not a failed Backup.
- **A second copy.** `-CopyTo <folder>` also saves the Backup there, every piece of a split one, and tests the copy where it landed with the password before it says the Backup is made; the copy gets its own `Hopover` folder and `START HERE.txt`. It needs a folder other than the save folder. If the copy or its test fails, it removes what it copied (and the folder, when it made it) and ends with an error, while the Backup itself stays where it was saved.
- **A save folder that isn't there** (`-Destination` or `-CopyTo`) is made, as long as the folder it would go in is there.
- **Inside it:** the exports as a data folder (`data\`, with the Options it was made with as `data\config.json`, and your `restore-plan.json` and `NOTES.md` if you have them), the extras (`extras\`), the drivers (`drivers\`, with their device list in `drivers\README.md` and, for the restore plan, `data\settings\windows\drivers.md`), with passwords and keys their own part (`secrets\`), and `hopover.json`, which records the format version, when and where the Backup was made, whether it's encrypted and whether it holds passwords and keys, and every app by its catalog key with its winget or Chocolatey id. Any 7-Zip opens it with the password.
- **What the plan leaves out.** With `drivers` in `SkipSteps`, Hopover saves no drivers and says so. [Backup-Extras.ps1](#backup-extrasps1-old-pc) leaves out individual folders, app data, Docker volumes, Wi-Fi networks and browser profiles you untick. Turning off a whole step leaves out its items only when that step is off in every restore that can put them back. Apps, repos and settings stay in the Backup even when you skip restoring them.
- **7-Zip:** 7-Zip's `7zr.exe`, pinned by version and SHA-256 in `lib\7zip.json`. The release zip carries it as `lib\7zr.exe`, with its licence notice (`lib\7zr-license.txt`), and so does the `Hopover` folder beside a Backup (one left from Linux only when that Hopover carried it: see [hopover.sh](#hopoversh-linux)); Hopover runs that copy where it is. A clone has none, so it's downloaded to `%LOCALAPPDATA%\Hopover\bin` on first use. A copy whose hash differs is refused, bundled or downloaded: Hopover says so and uses the downloaded one instead.
- **Your data folder is only read.** The staging folder (under `%TEMP%`, or `-StagingDir`) is removed afterwards, and an existing Backup with the same name is never overwritten.
- **Options:** `-Destination` (default: the `migrationRoot` option), `-Name` (default `<PC name> <yyyy-mm-dd>`), `-NoEncryption`, `-NoPasswordsAndKeys`, `-Steps catalog,settings,extras,drivers` (default: all), `-SplitMB` (write pieces of that size, `.001`, `.002`, ...; on FAT32, 4000 MB unless given), `-CopyTo <folder>` (also save a copy there, tested with the password), `-StagingDir`, `-ScanDir <folder>` (a scan's folder, as `Measure-Backup.ps1 -Destination` writes it: the room check reads its sizes instead of measuring; Hopover's page passes its latest), `-DataDir`, `-EventLog <file>` (also append progress events to that file, one JSON object per line; Hopover's page runs it this way). For tests: `-AdminHelper` (a script run in place of the administrator helper, without asking for administrator rights) and `-DamageCopy` (cut the copy's last byte before its test, as a failing drive might).

To restore on a new Windows PC: **Restore** on Hopover's page (see [Restore](#restore)), or `.\Restore.ps1 -Backup "E:\<name>.hopover.7z"` (see [Restore.ps1](#restoreps1-new-windows-pc)). On Linux: **Restore** on Hopover's page (see [Restore on Linux](#restore-on-linux)), or `linux/restore-linux.sh --backup <file>` (see [Linux restore](#linux-restore)).

#### Measure-Backup.ps1 (old PC)

Looks through this PC for what a Back up would hold, and archives nothing: the scan Hopover's page runs for Back up, so it can show the groups found here and list every item, with its size, in Customize. It runs `Catalog-InstalledApps.ps1` and `Export-Settings.ps1` into `<Destination>\data`, as `New-Backup.ps1` does into its staging folder, and `Backup-Extras.ps1 -ListOnly` into `<Destination>\extras`, with `.ssh` and the Wi-Fi networks among its items, since a Back up from the page includes passwords and keys unless you untick them. It lists the networks by name and exports no key. Only a Back up saves the drivers.

```powershell
.\Measure-Backup.ps1 -Destination "$env:TEMP\scan"
```

- **It holds the settings export,** redacted as in a Back up, unencrypted. Hopover keeps only the latest scan, in its own folder under `%LOCALAPPDATA%\Hopover\jobs`.
- **Options:** `-Destination` (required; made if missing), `-Steps catalog,settings,extras` (default: all), `-DataDir` (whose Options it uses; only read), `-EventLog <file>` (also append progress events to that file, one JSON object per line; Hopover's page runs it this way).

#### Catalog-InstalledApps.ps1 (old PC)

Lists installed programs from the registry, Store apps and portable apps, and runs `winget export`.

- **Writes:** `Installed-Apps-Catalog.md` (including what winget can't reinstall) and `winget-packages.json` in the data folder.
- **Options:** `-SkipWinget`; `-OutFile`, `-WingetFile` to write elsewhere; `-PortableRoots`, `-PortableDepth`; `-DataDir`.

#### Export-Settings.ps1 (old PC)

Writes the settings export to `<data>\settings\`. It rebuilds the folder each run, but only if the folder is its own earlier output.

| Folder | Contents |
| --- | --- |
| `settings\windows\` | PATH and environment variables, hosts file, startup apps, scheduled tasks, system info, printers (`printers.json`: each one's name, driver, port and, for one connected from another PC, its `\\server\name`, leaving out those Windows makes itself, such as Print to PDF, XPS, OneNote and Fax), Windows preferences, drive layout (`drives.md`/`.json`) and hardware inventory |
| `settings\dev\` | `.gitconfig`, `.npmrc`, Chocolatey and global package lists, WSL/Docker listing, and `repos.md` (every repo under the dev root, plus any work that isn't pushed) |
| `settings\vscode\`, `settings\terminal\` | VS Code settings, keybindings, snippets, extension list; Windows Terminal settings |
| `settings\claude\`, `settings\codex\` | Claude Code and Codex config, memory and MCP server definitions |

**Passwords and keys:** values that look like them (by name or token shape) are replaced with `<redacted>`; secret environment variables are listed by name only; a final leak scan checks every output file against the real values and must report clean. For an encrypted Backup that includes passwords and keys, `New-Backup.ps1` also passes `-SecretsDir`, a folder outside the output: the export saves the secret variables' values there, and the original of every file it redacted, which the restores copy in place of the redacted one (`claude\mcp-servers.json` is kept with its servers' header and env values, which the restores add them with).

**Options:** `-OutDir`, `-DevRoot`, `-RepoDepth`, `-UseOnlyRepos`, `-SecretsDir` (above; a folder of its own, outside the output), `-DataDir`, `-EnvFile` (for tests: read the environment variables from a JSON file instead of Windows), `-DockerSeconds` (for tests: how long to wait for each answer from Docker).

#### Set-WindowsPreferences.ps1 (both)

Captures or applies Windows settings: Explorer and taskbar, theme, mouse and keyboard, Game Bar, power plan and time zone, long paths and Developer Mode, optional Windows features.

- `-Export` writes `settings\windows\preferences.json`. `Export-Settings.ps1` calls it for you.
- `-Apply` applies them; `Restore.ps1` calls it for you. User settings apply from a normal prompt, machine settings from an elevated one. Add `-RestartExplorer` so taskbar and Explorer changes show without signing out.
- `-Skip` (with `-Apply`) leaves the listed settings alone: registry settings are `Path|Name`, plus `TimeZone`, `PowerPlan`, `ClassicContextMenu` and `feature:<Name>`. `Restore.ps1` passes the ones unticked in the plan.
- `-Dir` / `-DataDir` choose where `preferences.json` lives.

#### Backup-Extras.ps1 (old PC)

Archives Your files, and what neither git nor a cloud backup service usually keeps, to `<migrationRoot>\extras`, with a `manifest.json`:

- **Your files:** Desktop, Documents, Pictures, Music, Videos and Downloads, wherever this account keeps them, one zip each (`files-documents`, ...), with file names in any language kept. Each folder directly inside one is an item of its own (`Documents/Taxes`), and files loose in the folder go with it. A folder OneDrive or Dropbox syncs is listed but left out, since it comes back when you sign in, unless the plan ticks it; the dev root is left out wherever it sits, since the `repos` and `dev-extras` steps bring it back; junctions aren't followed.
- **App data** of every app in [catalog/app-data.json](catalog/app-data.json) that's installed here (SimHub, MSI Afterburner, Stream Deck, Bambu Studio, OrcaSlicer, World of Warcraft settings and addons, OBS, FileZilla, ...), plus your `appData.custom` entries. Optional items (Thunderbird profiles, `.ssh`, Steam userdata) are only included when listed in `appData.include` or `-Include`; an encrypted Backup that includes passwords and keys adds `.ssh` itself. `-NoPasswordsAndKeys` leaves out `.ssh` and `dev-local-files`.
- **Files cloud backups skip:** `.exe`, `.msi`, `.dll`, `.iso` and similar from `excludedTypeRoots`; files over `maxFileMB` are skipped.
- **Dev extras** include files directly in the dev root, folders under it that aren't git repos, and local files such as `.env` that git ignores in each repo. These files keep their names in any language when restored on Windows or Linux. Hopover also saves uncommitted changes as patches.
- **Docker named volumes** require Docker to be running. On Windows and Linux, if Hopover can't find the `docker` command, it skips the volumes without a warning. If you keep Docker data in WSL or another environment, make sure `docker volume ls` lists the volumes you want from the account and system running Hopover. If Docker is installed but stopped, doesn't answer within 30 seconds, or fails to list its volumes, Hopover carries on without them and the summary says so. Start or restart Docker, then back up again. A restore puts them on the to-do list instead. During a Windows scan, Hopover waits up to five seconds for `docker system df -v` to report sizes. If the query times out, it keeps the names and marks the sizes as unknown. An empty volume counts as zero.
- **Wi-Fi networks.** With `-Include wifi`, Hopover saves the selected profiles and their keys in `wifi.zip` and records each network's name and security in the manifest. A Back up that includes passwords and keys asks for this. A scan (`-ListOnly`) lists names without keys. Hopover skips Wi-Fi quietly if Windows finds no saved networks or the PC has no Wi-Fi adapter and exports no profiles. If Windows reports an incomplete export, Hopover keeps the profiles it could export and warns you. Check Wi-Fi, then choose **Look again** after a scan or back up again if you already made the Backup.
- **Browser bookmarks and extension lists:** for each Chrome, Edge and Firefox profile, its bookmarks and the list of its extensions, in `browsers.zip` (a folder for each profile), and each profile with its counts in the manifest. A Chrome or Edge profile gives its own `Bookmarks` file; every profile gives a `bookmarks.html` any browser imports and an `extensions.html` linking each extension to its store page (leaving out the ones the browser or the PC's maker put there). Firefox's bookmarks come from its newest daily bookmark backup, so ones added since are missed: **Customize…** shows that backup's date beside each Firefox profile, and each profile's counts. Nothing else from a profile is taken: no history, passwords, cookies or sign-ins. Every Backup carries them, encrypted or not.

**The plan.** It leaves out what the data folder's `restore-plan.json` turns off, since no restore would put it back: the items it unticks (Your files' folders, app data, skipped file types and dev items under `extras` in `Skip`, the folders inside them under `your-files`, volumes under `docker-volumes`, networks under `wifi`, browser profiles under `browsers`), and everything of a step it turns off (`your-files`, `app-data`, `dev-extras`, `docker-volumes`, `wifi`, `browsers`). A synced folder goes in only when the plan's `Include` names it. An item the Linux restore puts back too stays in until `LinuxSkipSteps` turns its step there off as well: Your files in its own `your-files`, the dev items, Docker volumes, Wi-Fi networks and browser profiles in its own `dev-extras`, `docker-volumes`, `wifi` and `browsers`, and the SSH keys (`app-ssh`) in `git-config`. The manifest lists each item it leaves out as skipped, "left out by the plan".

**Options:** `-Only` (wildcards, e.g. `-Only docker-volumes,dev-*`), `-Include` (optional items), `-Destination`, `-DevRoot`, `-UseOnlyRepos` (repos whose uncommitted changes you don't care about), `-ExcludedTypeRoots`, `-MaxFileMB`, `-NoPasswordsAndKeys` (leave out `dev-local-files`, `app-ssh` and `wifi`), `-ListOnly` (list each item with its file count and size, as `listed` in the manifest, and archive nothing; it lists what the plan turns off too), `-DataDir`. For tests: `-Docker` (a stand-in for the Docker CLI), `-DockerSeconds` (how long to wait for each answer from it), `-UserFolders` (Your files' folders, name to path), `-SyncedFolders` (the folders a cloud service syncs), `-Netsh` (a stand-in for netsh), `-WifiAdapter` (whether this PC has a Wi-Fi adapter) and `-BrowserRoots` (where each browser keeps its profiles). The summary must list nothing under "Needs attention".

#### Save-Drivers.ps1 (old PC, elevated)

Exports every third-party driver with `pnputil` to `<migrationRoot>\drivers`, including the network drivers so the new install can get online. It renames any earlier export instead of overwriting it, and writes the device list to `README.md` there, with a copy in `settings\windows\drivers.md` when the data folder already has that folder. **Options:** `-Destination` (another folder, such as a USB stick), `-DataDir`.

#### Invoke-AdminSteps.ps1 (both)

The window with administrator rights: it runs the steps of a Back up or a Restore that need those rights, so the job asks for them once, and everything else runs as you. You don't run it yourself: `New-Backup.ps1` and `Restore-Backup.ps1` start it through Windows' administrator prompt. A Back up gives it `drivers`; a Restore gives it `admin-first` (`Restore.ps1`'s elevated steps, before the apps are installed) and `admin-last` (app data under Program Files, after), each held until it's due. It ends, and its steps with it, when the job's process ends. **Options:** `-Steps`, `-DataDir`, `-StagingDir`, `-MigrationRoot` (a Restore's unpacked copy), `-Signals` (a folder the job and the helper signal each other through), `-After` (carry `admin-first` on after this step, as after a restart), `-OptionsFile` (the user's options file, read instead of this account's own), `-EventLog`, `-LogFile` (where to keep what the steps print), `-JobPid` (the job's process), and for tests `-RestartAfter`.

#### Test-WipeReady.ps1 (old PC)

The Ready check: go or no-go before wiping, for one Backup. Give it where the Backup is saved, and every copy you made: `.\Test-WipeReady.ps1 -Backup "E:\<name>.hopover.7z","\\nas\backups\<name>.hopover.7z"`. It asks for the password again (Enter for an unprotected Backup; pipe it in from another program). It fails when:

- **no copy survives the wipe.** The reinstall always wipes the Windows drive, and `wipedDrives` names the others. A copy on a drive you keep, a network share or in a synced folder (OneDrive, Dropbox, Google Drive) survives. A copy in one of those synced folders adds "it finished uploading" to the list you confirm.
- a copy that survives **doesn't open with the password** where it is saved (7-Zip tests every file in it), or the copies aren't of one Backup
- Hopover can't read a surviving copy's `hopover.json` or needs a newer version to open it
- the Backup was **made more than a day ago** (`-MaxAgeHours`), or the creation date in `hopover.json` is missing, unreadable or more than five minutes ahead of this PC's clock
- the Backup leaves out **Your files** and no cloud backup service (`backup.provider`; Backblaze is the one it can read) has them: not found, not running, its status unreadable, or more than `backup.maxRemainingMB` still to upload. A Backup holds Your files when it carries any of their folders (its `hopover.json` `groups` name `your-files`); one made with every folder synced, empty or turned off leaves them out.
- a **repo** under `devRoot` has uncommitted changes, unpushed commits, stashes or no remote (`useOnlyRepos` are left out)

If the Backup depends on a Proton Drive upload and all other rules pass, the command exits 2. Open **Check I'm ready** on the page, run the check there and confirm the upload after checking the copy online. Saving to Proton Drive alone doesn't cover **Your files** if you left them out of the Backup.

It warns when no installer USB is plugged in, when the cloud backup service last reported more than two hours ago, and when `backup.provider` names a service whose status it can't read (you check that one yourself). It notes a removable drive holding the Backup to unplug before setup and any volume on dynamic disks, and ends with a list of things only you can confirm (the `confirm` Option adds lines). It exits 1 if anything fails. An installer USB counts when it holds Windows setup or a Linux live system (Ubuntu, Debian, Fedora, Arch and their kin). A repo git can't read fails too, since it may hold unpushed work. **Options:** `-Backup` (required, or `-BackupList <file>`, one copy a line, so a comma in a name stays in it), `-MaxAgeHours` (default 24), `-MaxRemainingMB`, `-DataDir`, `-EventLog <file>` and `-ResultFile <file>` (progress events, and the probe and the copies it tested as JSON: Hopover's page runs it this way, testing every copy, so it can judge the check again as drives are marked wiped), and for tests `-ProbeFile` (a system probe fixture read instead of this PC).

#### Show-RestorePlan.ps1 (both)

The browser page for choosing what to restore.

- Runs a small web server on `http://localhost:8765` (or the next free port) that only this PC can reach. Every request needs a token that changes each run, so other sites in your browser can't use it. It needs nothing installed, so it works on a fresh Windows install. The page itself is `ui\index.html`.
- It only shows files inside the data folder, the tool's own docs, and the contents of archives under `<migrationRoot>`; never anything under `.git`.
- Leave the PowerShell window open while you use the page; stop it with **Quit** or Ctrl+C. The first load takes about 10 seconds while it compares everything with this PC.

**The page:**

- **Header:** **Save plan**; **Preview restore** (saves, then runs `Restore.ps1 -DryRun` from the prompt the page was started from); **Refresh**; **Quit** (warns about unsaved changes).
- **Left side:** every restore step, under the group that owns it ([catalog/groups.json](catalog/groups.json)), with a tick box for the whole step and a count of ticked items, then the Markdown reports, which open in a viewer.
- **Overview:** where the exports came from, the data folder, whether a plan is saved, and every step with what it will restore; **Tick everything** and **Undo unsaved changes**.
- **A step's page:** its items in groups, with a filter, **All**/**None** per group, and "Hide items already on this PC". Each item shows its size where the export says it, an amber **over 50 GB** mark on a big one, and its group when that isn't its step's (Steam's app data is restored by `app-data`, but belongs to Games). Click a row to tick or untick it; **View** opens the exported file or lists an archive. The address changes to `#step=<name>`, so a reload keeps your place.

| Label | Meaning |
| --- | --- |
| already here | This PC already matches the export |
| differs here | This PC has it, but different from the export (or the archive was only partly made) |
| not here yet | This PC doesn't have it |
| can't yet | Restore can't do it yet, e.g. no drive with that label, or a repo with no remote |

**Options:** `-Port`, `-NoBrowser`, `-DataDir`, `-MigrationRoot`, `-DevRoot`.

**`restore-plan.json`** lists only what to skip, so anything added by a later export is restored by default:

```json
{
  "SkipSteps": ["docker-volumes"],
  "LinuxSkipSteps": ["codex"],
  "Skip": {
    "winget": ["EpicGames.EpicGamesLauncher"],
    "repos": ["some-old-repo"],
    "files": ["vscode/settings.json"]
  }
}
```

`SkipSteps` are Windows restore steps and `LinuxSkipSteps` Linux ones; `Skip` maps a group (`winget`, `choco`, `repos`, `files`, `vscode-extensions`, `npm`, `extras`, `your-files`, ...) to its unticked keys. `Include`, shaped like `Skip`, holds the synced folders you ticked (`"extras": ["files-documents"]`, or `"your-files": ["Documents/Work"]`), which a Back up otherwise leaves out; it appears only once you tick one. Keys for items no longer exported stay in the file and do no harm. Delete the file, or pass `-IgnorePlan` / `--ignore-plan`, to restore everything.

Turning a group off on Hopover's Back up writes the same keys: the steps the group owns go in `SkipSteps` and `LinuxSkipSteps`, and its items in another group's step in `Skip` (Games' app data under `extras`, since `app-data` is Settings'). Turning it on again takes out exactly those, and neither touches `Include`. A Back up made with the plan leaves out the folders of Your files, app data, dev folders, Docker volumes, Wi-Fi networks, browser profiles and drivers it turns off ([Backup-Extras.ps1](#backup-extrasps1-old-pc), [New-Backup.ps1](#new-backupps1-old-pc)), so change it before the Back up, not only on the new PC. On Linux, Back up's groups and Customize list the Linux restore's steps instead, so turning a group off there puts its Linux steps in `LinuxSkipSteps` and its Windows ones in `SkipSteps`, and a Linux Back up leaves out the personal folders, Wi-Fi networks, browser profiles, printers, dev folders, SSH keys and Docker volumes the plan turns off (`linux/plan.py`, `linux/extras.py`, `linux/export_settings.py`). What a step off in one restore puts back stays in a Backup, Windows' or Linux', while the other restore still has its step on. The SSH keys (`app-ssh`) are Developer tools' on Linux (its `git-config` step puts them back) and Settings' on Windows (`app-data`), so turning Developer tools off on Linux also unticks them in `Skip`, as turning Settings off on Windows does.

#### Restore.ps1 (new Windows PC)

Rebuilds the PC from a Backup, or from the data folder and `<migrationRoot>`.

```powershell
.\Restore.ps1 -Backup "E:\Laptop 2026-11-27.hopover.7z"     # asks for the Backup's password
.\Restore.ps1 -Backup "E:\Laptop 2026-11-27.hopover.7z" -DryRun
```

With `-Backup` each run asks once for the password of an encrypted Backup (or reads it from a pipe) and stops before unpacking anything if the password is wrong or a newer Hopover made the Backup ("This Backup was made by a newer Hopover; download the latest"). Then it unpacks the Backup to `%LOCALAPPDATA%\Hopover\restore\<Backup name>` and restores from there, with the plan the Backup carries and its Options (under this PC's own `options.json`, if it has one).

- **The unpacked copy** is reused by every later run of the same account, the elevated and normal passes included, instead of being unpacked again; a different Backup with the same name, or a copy an earlier run left half-done, is unpacked afresh. It holds the Backup's files unencrypted, passwords and keys included, so each run ends by saying where it is and puts it on the to-do list Hopover's page shows: once the restore is finished, click **I'm done** there (see [The to-do list](#the-to-do-list)), or delete it yourself. Hopover never replaces a folder there that it didn't unpack.
- **`-DryRun`** changes nothing: with no copy to reuse it unpacks into a temporary folder and removes it at the end.
- **A split Backup** is given by its first piece (`.hopover.7z.001`).

List the steps with `-List`, which also names the group each one belongs to ([catalog/groups.json](catalog/groups.json)):

| Step | Prompt | Does |
| --- | --- | --- |
| `drivers` | elevated | Install exported drivers |
| `wifi` | both | Wi-Fi networks with their keys (only a Backup that includes passwords and keys carries them), for every user of the PC; keeps a network already there, so the normal run adds only what the elevated one didn't. With no working Wi-Fi adapter yet, it adds a to-do item to finish once Wi-Fi works; a network Windows refuses goes on the to-do list |
| `drive-letters` | elevated | Reassign drive letters by volume label |
| `prefs` | both | Windows preferences |
| `winget` | normal | Install apps from `winget-packages.json`. For a Linux Backup, Customize and Restore use each app's catalog key to find a Windows package. Apps without a match go on the to-do list with alternatives where known. |
| `choco` | elevated | Install Chocolatey packages |
| `your-files` | normal | Your files, into this account's own Desktop, Documents, Pictures, Music, Videos and Downloads, wherever it keeps them; never replaces a file already there, and says how many it kept |
| `browsers` | normal | Browser bookmarks and extension lists: the old PC's main Chrome or Edge profile (`Default`) goes into that browser's main profile here when the browser is installed and closed and that profile has no bookmarks yet (a running browser is never closed, and Firefox is never imported into). Every profile's `bookmarks.html` and `extensions.html` are saved in `Documents\Bookmarks from your old PC\<Browser> - <profile>`, keeping a file already there. To-do items: bookmarks to import from that file, each profile's extensions to install again, and each browser's sync to turn on (for passwords, history and open tabs) |
| `printers` | normal | Never installs a printer: each one from the settings export goes on the to-do list to set up again, with its driver and port, or the `\\server\name` of one connected from another PC |
| `env-machine` / `env-user` | elevated / normal | Environment variables and PATH (the secret ones only from a Backup that holds their values; it prints their names, never the values) |
| `hosts` | elevated | Custom hosts file lines |
| `git-config` | normal | Git and npm config (`.npmrc` only from a Backup that holds its token). For Linux sources, Git Credential Manager replaces Linux helpers. The original Git config stays beside it as `.gitconfig.linux`. Shell scripts and settings files with Linux paths are saved with a `.linux` suffix for review. |
| `repos` | normal | Clone selected repos into the dev root. Hopover skips repos with no remote and those already checked out. This step needs Git only if there's a repo left to clone. |
| `dev-extras` | normal | Untracked dev folders, `.env` files, uncommitted patches |
| `dev-packages` | normal | npm, .NET, Go, Cargo, uv and PowerShell packages |
| `vscode` | normal | VS Code extensions and settings |
| `terminal` | normal | Windows Terminal settings |
| `claude` / `codex` | normal | Claude Code and Codex config, memory, user MCP servers, each added with `claude mcp add-json` and its settings on standard input (one with header or env values is added with them only from a Backup that holds them, and it prints how many, never the values; one whose name isn't letters, digits, `-`, `_` or `.`, one whose values the Backup doesn't hold, or one Claude Code refuses goes on the to-do list) |
| `app-data` | both | App data and the files from the extras archive |
| `docker-volumes` | normal | Docker named volumes |

**Options:** `-Backup <file>` (instead of `-DataDir` and `-MigrationRoot`), `-Steps a,b` (runs them even if the plan turns them off; unticked items stay skipped), `-DryRun`, `-IgnorePlan`, `-Plan <file>`, `-NoOverwrite`, `-DataDir`, `-MigrationRoot`, `-DevRoot`, `-List` (with `-AsJson`, as JSON, for `lib\Plan.ps1`). `-Pass first|user|last`, `-EventLog <file>` and `-TodoFile <file>` are how [Restore-Backup.ps1](#restore-backupps1-new-windows-pc) runs it: one pass of the three, its progress as job events, and what's left for you to do as the to-do list's items. When a step needs Windows to restart, the run stops after it and says so: restart, then run it again (every step is safe to run again). `-RestartFile <file>` records which step that was, and `-After <step>` carries on after it, as the page does. For tests: `-RestartAfter <step>` (act as though this step needed Windows to restart), `-UserFolders` (Your files' folders on this PC), `-Netsh` (a stand-in for netsh), `-WifiAdapter` (whether this PC has a Wi-Fi adapter), `-BrowserState` (how Chrome and Edge look here) and `-DockerSeconds` (how long to wait for each answer from Docker).

**Plan and safety:** it prints which plan it's using and how many items each step skipped. Before replacing a file it saves `<name>.pre-restore-<timestamp>`; extracting archives never overwrites files; each real run writes its own `restore-<timestamp>-<id>.log` in `%USERPROFILE%` (or `-LogDir`), with `-admin` before `.log` for the elevated pass. Some steps need the app launched once first (Windows Terminal, Stream Deck, SimHub, WoW, Docker Desktop); then click **I've opened it, finish it** on that to-do item on Hopover's page, or run the restore again.

#### Restore-Backup.ps1 (new Windows PC)

Restores a Backup in one go, with one administrator prompt: what **Restore** on Hopover's page runs.

```powershell
.\Restore-Backup.ps1 -Backup "E:\Laptop 2026-11-27.hopover.7z"     # asks for the Backup's password
```

- **The password first.** It asks for the password of an encrypted Backup (or reads it from a pipe), and stops before anything else if the password is wrong or a newer Hopover made the Backup.
- **Administrator rights, asked for once.** Windows asks as it starts, and the window with the rights (`Invoke-AdminSteps.ps1`) holds its two passes until each is due. It unpacks the Backup to `%LOCALAPPDATA%\Hopover\restore\<Backup name>` (or reuses that copy, as `Restore.ps1 -Backup` does), then runs `Restore.ps1` three times: `-Pass first` with administrator rights (the elevated steps but `app-data`), `-Pass user` as you (the normal steps), then `-Pass last` with administrator rights (`app-data` only: the app data under Program Files, now its apps are installed). Say No and only your own steps run.
- **What's left for you to do** goes on the to-do list on Hopover's page, with the administrator steps when they didn't run, and the unpacked copy stays until you click **I'm done** there or tick the last item (see [The to-do list](#the-to-do-list)). It prints the list too.
- **Run it from a normal PowerShell.** From one opened as administrator it restores nothing, since your own steps would belong to Administrators.
- **A step that needs Windows to restart** stops the Restore after it: it records where it stopped in its job's folder (`restart.json`), with the to-do list so far, and adds the RunOnce entry that starts `Hopover.cmd -Resume` as you sign in ([A restart in the middle](#a-restart-in-the-middle)).
- **Options:** `-Backup <file>` (required: a `.hopover.7z`, a split one's `.001`, or a renamed one), `-Steps a,b` (only these steps in the pass that runs as you), `-EventLog <file>` (also append progress events to that file, one JSON object per line; Hopover's page runs it this way). It takes no `-DataDir`: everything comes from the Backup. Hopover's page also runs it with `-OpenOnly` (its **Open**: the password checked and the Backup unpacked into its copy, then nothing restored and no administrator rights asked for), with `-FromCopy` (from the copy unpacked before, with no password: its **Restore** of the open Backup), and with `-FromCopy` and either `-After <pass>:<step>` with `-Carried <restart.json>` (carry on after a restart) or `-Only <step>` (finish a to-do item; `-Elevated` when its step ran with administrator rights). For tests: `-AdminHelper` (a script run in place of the administrator helper, without asking for administrator rights), `-RunOnceKey` (the registry key for the RunOnce entry) and `-RestartAfter <step>` (act as though this step needed Windows to restart).

### hopover.sh (Linux)

Hopover's page on Linux, in your browser: the same page as `Hopover.cmd` on Windows, served by `linux/hopover_server.py` (Python 3.10+, standard library only). You can [back up](#back-up-on-linux), [check you're ready](#check-im-ready) and [restore](#restore-on-linux). **Customize…** works on a scan for Back up and on the unpacked copy for Restore. Linux has no standalone restore plan view yet.

```bash
bash "/media/$USER/USB/Hopover/hopover.sh"
```

- **Run it as your normal user,** not with sudo: it refuses to run under sudo, since what Hopover writes must belong to you.
- **The sudo password, once.** It asks for it as it starts, and keeps it fresh while Hopover runs, so a long Restore never stops to ask again. Without it (you don't give it, or there's no sudo), Hopover carries on and never asks again: the steps that install apps fail, the restore says which, and your settings and files are still restored.
- **What it needs.** It installs `python3`, `curl` and 7-Zip where they're missing, with the distro's package manager, and stops if `python3` is older than 3.10. `linux/bootstrap.sh` does this for both `hopover.sh` and `restore-linux.sh`.
- **Back up** runs `linux/backup_job.py` as a job. That lists your apps by their menu launchers (`linux/apps.py`), lists CUPS printers and exports your developer settings (`linux/export_settings.py`), archives selected browser bookmarks and extension lists, your XDG folders, dev folders and Docker's named volumes (`linux/extras.py`), adds the data folder's Options, restore plan and notes, then packs it all into an encrypted Backup, built first in a folder of the job's that only you can read. With passwords and keys included, it also saves the repos' gitignored local files and selected Wi-Fi profiles through NetworkManager’s `nmcli`. Its look through this PC is `linux/scan.py`, and its **Customize…** lists the items of the Linux restore's steps from `linux/plan.py`.
- **Room first.** The page passes the finished scan to `linux/backup_job.py` with `--scan-dir`. Without a scan, the job measures the extras with `linux/extras.py` in list-only mode. For each of the staging folder (`--staging-dir`), the destination and the copy's folder, it adds 10% or 1 GiB to the estimate, whichever is larger, and those on one drive need their sum (btrfs subvolumes of one drive count as one).
- **Places to save.** `linux/probe.py` finds the places the page suggests: the mounted drives from `lsblk`, and the Dropbox folders from Dropbox's own `~/.dropbox/info.json`.
- **A second copy.** `linux/backup_job.py --copy-to <folder>` also saves the Backup there and tests it with the password, by the rules of [New-Backup.ps1](#new-backupps1-old-pc). A copy that fails ends the job with an error and keeps the Backup.
- **On a FAT32 drive**, the destination's or the copy's, `linux/backup_job.py` saves the Backup in pieces of 4000 MB, as on Windows. `--split-mb <n>` gives another size, on any drive.
- **Hopover beside it.** `linux/backup_job.py` leaves the `Hopover` folder and `START HERE.txt` beside the Backup, and beside its copy, by the rules of [New-Backup.ps1](#new-backupps1-old-pc), except that the folder holds `lib/7zr.exe`, the 7-Zip a Windows PC needs, only when the Hopover you run carries the pinned one. The release zip does; a clone usually doesn't, and nothing is downloaded for it: `START HERE.txt` then says the Windows PC needs the network. From a release copy it also leaves out file links and `__pycache__`, and a folder it can't read means no copy, never one with a gap.
- **Check I'm ready** runs [ready.py](#readypy-linux) as a job. It tests every selected copy and saves the results in the job's `ready.json` so you can change which disks you'll erase without reopening the copies.
- **Open** runs `linux/restore_job.py --open-only` as a job to unpack the Backup. **Restore** runs `linux/restore_job.py --from-copy` as a second job to run the [Linux restore](#linux-restore) with the copy's plan.
- **The to-do list** is kept in `~/.local/state/hopover/todo.json` (under `$XDG_STATE_HOME` if set), with the jobs ([The to-do list](#the-to-do-list)).
- **It runs in the background.** Closing the browser tab doesn't stop it, and opening the page again shows how it's going. Closing the terminal, or **Stop…** confirmed on the page, ends it, with everything it started.
- **One Hopover at a time.** Starting it again while it runs opens the running one's page.
- It's served on `http://127.0.0.1` only (from port 8765, or one of the next ten), and every request to its API needs a token that changes each run, in the address Hopover opens with `xdg-open`, not in the page. Hopover makes no network request of its own, except installing what it needs and, when it restores, your apps.
- **Options:** `--port <n>`, `--no-browser` (`hopover.sh` passes them on to `linux/hopover_server.py`).

### ready.py (Linux)

The Ready check on Linux: go or no-go before wiping, for one Backup, from a terminal. Give it where the Backup is saved, and every copy you made:

```bash
python3 linux/ready.py "/media/$USER/USB/<name>.hopover.7z" "/mnt/nas/<name>.hopover.7z"
```

It asks for the password again (Enter for an unprotected Backup; pipe it in from another program), and exits 0 for go, and 1 for no-go or a check that couldn't finish. Run it as your normal user: it needs no sudo, and refuses to run under it. It needs 7-Zip and `python3`, which `hopover.sh` installs where they're missing.

- **It judges whole drives,** since a Linux installer offers to erase the whole drive, with every partition on it ([ADR 0005](docs/adr/0005-linux-wipes-whole-disks.md)). The drives that hold `/`, `/usr`, `/var`, `/home` or your home folder are always wiped, so a Backup on another partition of one doesn't count. A volume over several drives (LVM, RAID, btrfs) is wiped when any of them is.
- **Mark any other drive you'll erase.** It lists the drives in this PC, each with its ID and whether it counts as wiped. Add the ID of any other one you'll erase to `linux.wipedDrives` in `~/.config/hopover/options.json` (as `{ "linux": { "wipedDrives": ["<ID>"] } }`), then check again. It warns when an ID there is no drive's.
- **Where a copy survives:** on a drive that isn't wiped, on an NFS, SMB or SSHFS share from another PC, or in your Dropbox folder, which adds "it finished uploading" to the list you confirm. Anywhere it can't tell counts as wiped, and it says why: memory (`/tmp` on many distros), ZFS, a drive with no ID, a share this PC serves itself, an SSHFS share mounted by a name that can't be looked up (mount it by the other PC's name on your network or its address, not an SSH `Host` alias), or a mount it doesn't know, such as a share opened in your file manager or a bcachefs or f2fs volume. When it can't tell which drive holds the system, no drive inside the PC counts as safe.
- **The other rules** follow [Test-WipeReady.ps1](#test-wipereadyps1-old-pc). Each surviving copy must open with its password and have a readable `hopover.json`. The copies must belong to one Backup with a valid creation date within the same time limits (`--max-age-hours` sets the maximum age). Your files must be in it or the `backup.provider` Option must name the service that keeps them, which Hopover warns you to check. Every repo under `linux.devRoot` must be committed and pushed.
- **Before you wipe**, it warns if it can't find an installer USB or if a copy is in Dropbox and Dropbox doesn't appear to be running. It recognises installer files on mounted drives and can spot a written installer image or the `ESD-USB` label even without a mount. Check that the stick boots. Unplug any USB drive holding your Backup before you start the installer.
- **Moving to Windows?** It tells you if every surviving copy is on a drive Windows can't read, including one encrypted with LUKS. A synced folder or network share counts as accessible. If a drive the reinstall always wipes shows signs of Windows, it tells you that erasing that drive removes Windows too.
- These warnings and notes don't change the verdict. The check ends with things only you can confirm, including the passphrase of an encrypted drive. It asks about BitLocker and your Microsoft account only when it finds signs of Windows (BitLocker, an NTFS volume labelled Windows, or a mounted NTFS volume with `Windows/System32`).
- **Options:** `--max-age-hours <n>` (default 24), `--data <folder>` (the data folder whose Options apply), and for tests `--probe-file` (a system probe read instead of this PC).

### Linux restore

`linux/restore-linux.sh` (a small bash bootstrap) runs `linux/restore_linux.py` (Python 3.10+, standard library only). **Restore** on Hopover's page runs the same `restore_linux.py` (see [hopover.sh](#hopoversh-linux)).

**From a Backup** (`--backup <file>`, a `.hopover.7z` or a split one's `.001`): each run asks once for the password of an encrypted Backup, or reads it from standard input when a program pipes it in (`... | linux/restore-linux.sh --backup <file>`). The password reaches 7-Zip only on its standard input, never a command line. A wrong password, or a Backup made by a newer Hopover, stops the restore before anything is unpacked. Then it unpacks the Backup to `~/.local/share/hopover/restore/<Backup name>` (under `$XDG_DATA_HOME` if set; only you can read it) and restores from there, with the plan and the Options the Backup carries. A rerun reuses that copy; `--dry-run` unpacks to a temporary folder and removes it at the end. The copy holds the Backup's files unencrypted, passwords and keys included: delete it once the restore is finished (the restore prints the command). `linux/backup.py` is the Backup module that does this (find, test and unpack; it makes Backups too), with the distro's 7-Zip (`7z`, `7zz` on Ubuntu 22.04 and Debian 12, or p7zip's `7za`); run `python3 linux/backup.py --help` to use it on its own.

| Step | Does |
| --- | --- |
| `wifi` | From a Windows or Linux Backup that includes passwords and keys, its Wi-Fi networks with their keys, as NetworkManager connections for every user (files only root can read, in `/etc/NetworkManager/system-connections`); keeps a network already there by name. Open, WPA, WPA2 and WPA3 Personal, and Enhanced Open networks; work or school (802.1X) and WEP ones, or every one when there's no NetworkManager, go on the to-do list to join by hand |
| `packages` | Uses each app's `catalogKey` in a Linux Backup's `hopover.json` or winget and Chocolatey IDs from Windows to find packages in [catalog/linux-packages.json](catalog/linux-packages.json). Lists unmapped apps in the report. Adds vendor repos and installs packages, vendor `.deb`/`.rpm` files, installer scripts, AppImages, tarballs and Flatpaks. Installs Claude Code if its config was exported. |
| `your-files` | Restores Your files from a Windows or Linux Backup into this account's own folders, such as `Dokumente`. Hopover reads `user-dirs.dirs` in `$XDG_CONFIG_HOME` (normally `~/.config`). For missing or disabled entries it uses the usual paths, such as `~/Documents`. It keeps existing files and reports how many it kept. |
| `browsers` | From a Windows or Linux Backup, its browser bookmarks and extension lists, as on Windows: the old PC's main Chrome or Edge profile goes into the Linux build's main profile (`~/.config/google-chrome` or `~/.config/microsoft-edge`, or the Flatpak's folder) when it's installed and closed and has no bookmarks yet; every profile's files are saved in your Documents folder's `Bookmarks from your old PC`, keeping a file already there, with the same to-do items. Firefox's go to files only |
| `printers` | From a Windows or Linux Backup, each printer on the to-do list to set up again in your desktop's Printers settings; none is installed |
| `env-user` | From a Backup that includes passwords and keys, the secret user environment variables it holds, in `~/.config/hopover/secret-env.sh` (readable by you alone), which a block in `~/.profile` reads; it prints their names, never the values. The secret ones the Backup doesn't hold go on the to-do list. The other Windows variables stay behind |
| `dev-packages` | npm, .NET, Go, Cargo, uv and PowerShell packages from the saved package lists |
| `git-config` | Keeps a Linux source's `~/.gitconfig` settings. For Windows sources, drops Windows-only settings (credential manager, `.exe` editors, Windows paths) and changes an existing `autocrlf` to `input`. With passwords and keys included, also restores `~/.npmrc` with its token and adds missing files from `~/.ssh`. Only you can read the private keys it adds. |
| `repos` | Clones every repo into `linux.devRoot` |
| `dev-extras` | Untracked dev folders, `.env` files and patches from the extras archive |
| `vscode` | VS Code settings and extensions |
| `claude` | Claude Code config and memory (memory folders are renamed from the Windows dev root to the Linux one) and user MCP servers, with their header and env values from a Backup that includes passwords and keys (each added with `claude mcp add-json` and its settings on standard input; one started through `cmd /c` runs its command directly; one whose command is written for Windows, whose name isn't letters, digits, `-`, `_` or `.`, or whose values the Backup doesn't hold goes on the to-do list, and so does one Claude Code refuses) |
| `codex` | Codex config |
| `docker-volumes` | Docker named volumes from the extras archive. If Docker is unavailable, the selected volumes go on your to-do list. Start Docker, or log out and in after joining the `docker` group, then restore again. |

On Windows and Linux, archiving or restoring a Docker volume can take as long as it needs while Docker still answers. Hopover checks Docker every 30 seconds and gives it 30 seconds to create a volume. It names any volume it couldn't archive or restore. Only a completed archive gets the `.tgz` extension that Restore looks for.

If Docker stops responding during a restore, restart Docker and restore again. Hopover removes a volume it couldn't fill and retries it on the next Restore. If Docker was unavailable for cleanup, Hopover checks the volume's label against a pending record beside your Options before removing it. It leaves other volumes alone.

**How apps are chosen.** Each catalog entry lists install methods. The first one that works on the running distro wins, after ranking them by `linux.prefer`:

1. **vendor**: the vendor's own apt/dnf repo (VS Code, Docker, GitHub CLI, 1Password, Edge, Chrome, NodeSource, Microsoft .NET/PowerShell, ...), the vendor's `.deb`/`.rpm` download (Steam, Zoom, minikube, Proton, ...), the vendor's installer script (uv, rustup, Go, Deno, Claude Code, ...), or on Arch/CachyOS the AUR package of the vendor's build (with yay or paru)
2. **distro**: apt, dnf or pacman packages, with the right name for each distro
3. **portable**: AppImages and tarballs from the vendor (Bambu Studio, OrcaSlicer, WowUp, ...)
4. **flatpak**: Flathub, as a last resort

Package names are checked against the distro's repos before they're chosen, so a package your release doesn't have falls through to the next method. Vendor repos that don't publish for a brand-new release yet fall back to the newest one they do. Apps with no Linux version are listed with alternatives; launchers that run through something else are mapped to it (Battle.net and the EA app to Lutris, Epic and GOG to Heroic). Windows-only runtimes (Visual C++, .NET Desktop, DirectX, ...) are skipped.

**Options:** `--backup <file>` (instead of `--data` and `--extras`), `--dry-run`, `--refresh` (with `--dry-run`: refresh package metadata so names are checked; needs sudo), `--steps`, `--only <ids>`, `--data`, `--extras`, `--dev-root`, `--prefer`, `--no-flatpak`, `--aur auto|never`, `--no-overwrite`, `--ignore-plan`, `--report <file>`, `--list` (each step with its group). Every run writes a Markdown report (default `~/hopover-linux-<timestamp>.md`). `--event-log <file>` and `--todo-file <file>` are how Hopover's page runs it: its progress as job events (and sudo that never asks for a password, using the one `hopover.sh` asked for), and what's left for you to do as the to-do list's items.

**Config files written for Windows.** Copied settings that refer to Windows paths or programs (`.ps1` hooks, `C:\` paths) are saved beside the target as `*.windows.*` for you to merge, rather than copied over a working Linux config. Instruction files (`CLAUDE.md`, `AGENTS.md`) are copied, with a note to review them.

### Catalogs (contributions welcome)

| File | Holds |
| --- | --- |
| [catalog/app-data.json](catalog/app-data.json) | App-data folders Backup-Extras looks for, and the group of any that isn't its step's (game data is in Games) |
| [catalog/groups.json](catalog/groups.json) | The groups of a Backup, in the page's order, and the restore steps each one owns on Windows and on Linux |
| [catalog/linux-packages.json](catalog/linux-packages.json) | Windows app (winget id, or `choco:<id>`) to Linux install methods; Windows-only patterns, aliases and Windows package overrides and alternatives for Linux sources |
| [catalog/linux-repos.json](catalog/linux-repos.json) | Vendor apt/dnf repos, installer scripts and prerequisites (i386, RPM Fusion, multilib) |

The Linux report lists apps that aren't in the catalog yet. To add one, give it an entry in `linux-packages.json` (the comment at the top describes every field), then check it:

```powershell
powershell -File linux\tests\Test-LinuxCatalog.ps1                 # structure, vendor URLs, GitHub asset patterns
powershell -File linux\tests\Test-LinuxRestore.ps1                 # dry run in Docker on eight images of six distros
powershell -File linux\tests\Test-LinuxRestore.ps1 -Install -Only <id>   # really install it in each container
```

For the Linux-to-Linux test, run `bash linux/tests/check-linux-source.sh` with Docker and network access. It makes an encrypted fixture Backup on Ubuntu, checks package choices in dry runs on Fedora and Arch, and restores files, Git settings, SSH keys and a Wi-Fi profile inside the containers. A stand-in replaces the network manager.

`Test-LinuxRestore.ps1` needs Docker Desktop and the network. It restores a small fixture Backup it makes with the Backup module, so each container also shows the bootstrap installing a 7-Zip that opens it; `-Backup <file>` restores one of yours instead, and `-DataDir <folder>` a data folder. Its containers run as root, so AUR installs are skipped there (AUR helpers refuse root), and Flatpak and systemd steps only print what they'd do.

### The data folder

Nothing in the tool is specific to one person. Everything about *you* lives in a separate **data folder**, usually your own private companion repo checked out at `data\`. A Backup carries its own data folder, so you need one of your own only to run the scripts without a Backup, or to keep your settings exports in git.

| | What | Where |
| --- | --- | --- |
| **The tool** | Scripts, the restore page, catalogs of apps and their Linux equivalents | this repo (safe to share) |
| **Your data** | `config.json`, the settings export, app list, restore plan, your notes | `data\` inside the tool: a standalone **private** companion repo (this repo ignores the whole folder), or any folder you point to |
| **Your extras** | Your files (Desktop, Documents, Pictures, Music, Videos, Downloads), app data, browser bookmarks and extension lists, `.exe`/`.iso` files, `.env` and other local secret files, uncommitted work, Docker volumes, the Wi-Fi networks (`wifi.zip`, only in a Backup with passwords and keys), drivers | `<migrationRoot>` on a drive you won't wipe (an external drive is best) |
| **Everything else** | Mail, folders a cloud service syncs (OneDrive, Dropbox, Google Drive)... | your cloud backup service |

Passwords and keys are never written to the data folder: they're redacted, and a leak scan checks the output. The extras do hold some (your local `.env` and secret files, and, when you include them, your `.ssh` folder and the Wi-Fi networks' keys), which is why they go on a drive you keep private, not into git. An encrypted Backup is the one place your passwords and keys go whole, so the restore can put them back (see [New-Backup.ps1](#new-backupps1-old-pc)).

To set one up:

1. Clone this repo, e.g. to `C:\dev\hopover`, or unzip the release zip there (see [Get Hopover](#get-hopover)).
2. Create your data folder and config:

   ```powershell
   mkdir data
   copy config.example.json data\config.json
   notepad data\config.json      # at least: migrationRoot (and wipedDrives, if you'll wipe more than the Windows drive)
   ```

3. Optional but recommended: make the data folder its own private repo, so your exports survive the wipe without depending on a drive. Run its git commands from inside `data\`; the outer repo never sees it.

   ```powershell
   cd data; git init -b main; git add -A; git commit -m "Hopover data"
   gh repo create hopover-private --private --source . --push
   ```

   On a new machine, clone it back into place: `gh repo clone hopover-private C:\dev\hopover\data`.

To keep the data somewhere else, pass `-DataDir <folder>` to any script, or set the `HOPOVER_DATA` environment variable.

### What's in the repo

| Path | What |
| --- | --- |
| `Hopover.cmd`, `*.ps1` | Hopover's launcher, and the Windows scripts above |
| `hopover.sh` | Hopover's launcher on Linux (see [hopover.sh](#hopoversh-linux)) |
| `lib\Common.ps1` | Shared helpers: the data folder and Options, the groups, the repo helpers the settings export and the probe share (`Find-Repos`, `Get-RepoState`), Your files' folders (`Get-UserFolders`), the Wi-Fi networks (`Export-WifiNetworks`, `Add-WifiNetworks`), the printers list, user MCP servers, asking Docker with a time limit (`Invoke-Docker`, `Get-DockerVolumes`), and the `Hopover Backups` folder Back up suggests in a synced folder, which Restore searches too (`Get-SyncedBackupFolder`, `Get-DropboxFolders`, `Get-ProtonDriveFolders`) |
| `lib\Server.ps1`, `lib\Jobs.ps1` | The localhost page server, and the jobs it runs in the background with their progress events: Back up and the scan before it, Check I'm ready, Open and Restore; a job's steps that need administrator rights run in `Invoke-AdminSteps.ps1`, behind one prompt |
| `lib\Ready.ps1` | The Ready check's rules, which `Test-WipeReady.ps1` and **Check I'm ready** share, and the view the page judges again as drives are marked wiped |
| `lib\Probe.ps1` | The Windows system probe, the only way the Ready check reads this PC (drives, synced folders, the cloud backup service, repos, installer USBs), and Back up's suggested places to save (`Get-SavePlaces`) |
| `lib\Picker.ps1` | Windows' own dialogs behind **Choose…** and **Choose file…** on Hopover's page, opened in front of the browser |
| `lib\Todo.ps1` | The to-do list a Restore leaves on Hopover's page, with the unpacked copy it deletes on **I'm done** |
| `lib\Backup.ps1`, `lib\7zip.json`, `lib\7zr-license.txt` | The Backup module (make, test, find and unpack Backups, check there's room for one, copy one to a second place and test it there, and leave Hopover and `START HERE.txt` beside it), the pinned 7-Zip it uses, and the licence notice for the `7zr.exe` the release zip carries beside them |
| `lib\Browsers.ps1` | Browser bookmarks and extension lists: reads each Chrome, Edge and Firefox profile for a Back up, and puts them back for `Restore.ps1`'s `browsers` step |
| `lib\Plan.ps1` | The restore plan: every item a restore would put back, with its size and group, the groups found and turning them off, what a Back up leaves out and how big the rest is, and the plan's part of the page API that both page servers share |
| `lib\version.txt` | A placeholder that `git archive` fills with the tag, so a release zip records its version in each Backup's `hopover.json` (a clone asks `git describe` instead; the `Hopover` folder beside a Backup has the version written in) |
| `ui\index.html` | The page `Hopover.ps1`, `Show-RestorePlan.ps1` and, on Linux, `linux/hopover_server.py` serve |
| `ui\favicon.svg`, `ui\icons\` | The Hopover mark (the hare), which the page carries inline as its favicon and in its header, and the PNG set and `favicon.ico` rendered from it |
| `docs\brand\` | The brand: its guide, the mark's lockups, the line icons, the colour tokens and the campaign images and copy ([docs/brand/README.md](docs/brand/README.md)) |
| `catalog\` | App-data locations, the groups of a Backup, and the Linux translation tables |
| `linux\` | `restore-linux.sh`, `restore_linux.py`, `backup.py` (the Backup module on Linux: find, test, unpack and make Backups, copy one to a second place and test it there, and leave Hopover and `START HERE.txt` beside it), `apps.py` (finds the apps on a Linux PC by their menu launchers, each with its catalog key; `python3 linux/apps.py` prints them), `export_settings.py` (CUPS printer names and connection types from `lpstat -v`, the developer settings on a Linux PC, redacted as `Export-Settings.ps1` redacts them, and the secret environment variables your shell's startup files and `environment.d` files export, listed by name only: `python3 linux/export_settings.py --out <folder>`; `--secrets-dir <folder>` also keeps their values and the originals of the redacted files there), `browsers.py` (Chrome, Edge and Firefox bookmarks and extension lists), `extras.py` (browser exports, a Linux PC's XDG folders, dev folders, the repos' local files and uncommitted changes, and Docker's named volumes, archived as `Backup-Extras.ps1` archives them, and your `.ssh` with `--include app-ssh`; `--list-only` lists them with their sizes; `--data <folder>` applies that data folder's [capture rules](#what-the-plan-leaves-out-of-a-backup)), `hopover_server.py` (the page's server on Linux), `scan.py` (the look through this PC before a Back up: `python3 linux/scan.py --destination <folder>`), `probe.py` (this PC's drives, where a copy is on them, its Dropbox folders and repos, for the Ready check, and Back up's suggested places to save), `ready.py` (the Ready check: [ready.py](#readypy-linux)), `plan.py` (the restore plan on Linux: the items of a scan or an open Backup in the Linux restore's steps, the groups, and what a Back up leaves out), `backup_job.py` (a Back up from the page, including selected Wi-Fi profiles when passwords and keys are included: `python3 linux/backup_job.py --destination <folder>` asks for its password twice, and `--copy-to <folder>` saves a second copy), `restore_job.py` (Open and Restore from the page), `jobs.py` and `todo.py` (its jobs and to-do list), `bootstrap.sh` (what `hopover.sh` and `restore-linux.sh` share), and `tests\` |
| `config.example.json` | Every option with its default; the starting point for `data\config.json` |
| `CHECKLIST.md` | The step-by-step wipe and reinstall checklist |
| `GLOSSARY.md` | The words Hopover uses, each with its meaning and the words to avoid |
| `site\` | The website that offers the latest release's zip, rendered by `site/build.mjs` for each release, packaged with Vite and deployed with the pinned `cf` CLI to [hopover.dev](https://hopover.dev) as a Cloudflare Worker (static assets only, `site/cloudflare.config.ts`) by `.github/workflows/site.yml` |
| `tests\` | Pester tests for the Windows scripts, `api-cases.json` (the page API's request and response cases, which every Hopover server must pass; `linux/tests/test_api.py` runs them on Linux), `ready-cases.json` (the Ready check's rules that Windows and Linux share, which both must pass), `Invoke-PowerShellChecks.ps1` (parse, lint, test), and `page\` (`node --test tests/page/` clicks through the Windows page in headless Microsoft Edge, against a scratch Hopover and a fixture Backup) |
| `.github\` | CI, the release workflow and the website's (`site.yml`, which the release workflow runs after each release), `build-release-zip.sh`, which builds and checks the release zip (the tool as `git archive` gives it, with the pinned `7zr.exe` added), and `release-app-key.mjs`, which stores the release App's key in 1Password and checks it |
| `pyproject.toml`, `uv.lock`, `PSScriptAnalyzerSettings.psd1` | Pinned lint and format tools for development (the tool itself needs none) |
| `CHANGELOG.md`, `changelog.d\`, `VERSION` | Release notes, stamped when each change merges, and the release line |
| `AGENTS.md`, `CLAUDE.md`, `docs\`, `scripts\`, `.agents\`, `.claude\` | Guidance, settings, decisions and scripts for coding agents working on this repo |
| `LICENSE` | AGPL-3.0 |
| `data\` | Your data folder, usually its own private repo (not part of this repo) |

### Keeping it current

Rerun `Catalog-InstalledApps.ps1` and `Export-Settings.ps1` after installing apps or changing settings, then commit the data folder. `git diff` there shows what changed since you last ran them. New apps and settings are restored by default; open `Show-RestorePlan.ps1` to untick any.

## License

Copyright (C) 2026 Jerry Holland

Hopover is free software under the [GNU Affero General Public License v3.0](LICENSE) (AGPL-3.0-only). You may use, change and share it, including commercially, as long as you keep this copyright notice and the license, and release anything you build from it, with its source, under the same license. That includes a modified version you let others use over a network.
