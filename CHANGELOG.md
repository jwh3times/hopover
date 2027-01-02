# Changelog

All notable changes to this project are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project
adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html) via the
`v<major>.<minor>.<build>` tags minted by `.github/workflows/release.yml`. Branches never edit this
file: each writes its entries to `changelog.d/`, and the workflow stamps them into the section for
the version its merge mints.

_`v0.0.0` marks the last commit before this changelog and has no section._

## [Unreleased]

No unreleased changes.

## [0.37.16] - 2027-01-01

### Changed

- Take the latest shared skills and scripts from `jwh3times/skills` (#240)

## [0.37.15] - 2027-01-01

### Fixed

- On Linux, Hopover closes an abandoned file or folder dialog when it checks at the two-minute
  deadline. A rounding error could leave the dialog open until the next check.

## [0.37.14] - 2027-01-01

### Fixed

- On Linux, Back up now finds Firefox profiles in the current configuration folder as well as
  the older location. If both point to the same profile, Customize lists it once (#236).

## [0.37.13] - 2027-01-01

### Fixed

- On Windows and Linux, you can see progress and stop a running job from another tab while a
  folder or file dialog is open (#71).

## [0.37.12] - 2027-01-01

### Changed

- Take the latest shared skills and scripts from `jwh3times/skills` (#234)

## [0.37.11] - 2027-01-01

### Changed

- The website build tools now use `ws` 8.23.4. This dependency stays out of the
  published website and the Hopover download.

## [0.37.10] - 2026-12-31

### Changed

- The Windows test guide now explains how to rerun checks from PowerShell when a child
  job cannot find `Get-FileHash` and how to recognize a genuine SHA-256 mismatch.

## [0.37.9] - 2026-12-31

### Changed

- Hopover now builds its download page with Vite and checks the finished site with
  Cloudflare’s `cf` CLI before publishing those same files. A failed check stops deployment.

## [0.37.8] - 2026-12-31

### Changed

- Take the latest shared skills and scripts from `jwh3times/skills` (#230)

## [0.37.7] - 2026-12-31

### Fixed

- On Windows, **Check I'm ready** now stops if it can't read a surviving copy's `hopover.json` or the copy needs a newer Hopover, even when 7-Zip can open the archive.
- On Windows and Linux, **Check I'm ready** now stops if the Backup's creation date is missing, unreadable or more than five minutes ahead of this PC's clock.

## [0.37.6] - 2026-12-31

### Changed

- Take the latest shared skills and scripts from `jwh3times/skills` (#225)

## [0.37.5] - 2026-12-31

### Fixed

- On Windows, after you delete the unpacked copy, the manual app installation task now
  tells you how to find the list in the original Backup with 7-Zip.

## [0.37.4] - 2026-12-31

### Fixed

- On Windows, Restore now reports missing Git only when it needs to clone a repo. The step
  succeeds without Git if no repos are selected or all selected repos are already on the PC
  or have no remote.

## [0.37.3] - 2026-12-30

### Changed

- Take the latest shared skills and scripts from `jwh3times/skills` (#220)

## [0.37.2] - 2026-12-30

### Fixed

- On Windows, Back up no longer warns that files may be missing just because the PC has no
  Wi-Fi adapter. If Windows fails to export saved Wi-Fi networks, the scan and Back up now
  warn you about Wi-Fi specifically.

## [0.37.1] - 2026-12-30

### Changed

- Take the latest shared skills and scripts from `jwh3times/skills` (#217)

## [0.37.0] - 2026-12-29

### Added

- On Linux, **Check I'm ready** tests your Backup and its copies before you reinstall. Mark the disks you'll erase to see at once whether a copy will survive. Hopover remembers your choices and the items you've confirmed.

### Fixed

- If you stop a second copy, **Check I'm ready** still offers the Backup that finished saving. Reopening the page during a check shows the copies being tested.
- **Check I'm ready** no longer shows `null` around the result when an optional section is absent.

## [0.36.16] - 2026-12-29

### Fixed

- The README and reinstall checklist explain which choices leave items out of a Backup and how to open a split Backup.
- The Linux guide explains how Restore matches apps and handles Git settings, when you can preview a restore and how to retry if Docker volumes were left out.

## [0.36.15] - 2026-12-29

### Changed

- Take the latest shared skills and scripts from `jwh3times/skills` (#215)

## [0.36.14] - 2026-12-28

### Fixed

- A Back up or Restore stops waiting if Docker stops answering during a volume transfer. Hopover names the affected volumes and lets a later Restore retry a volume it couldn't fill.

## [0.36.13] - 2026-12-28

### Fixed

- The checklist, glossary and saved plan explain that some skipped items stay in the Backup for another restore.

## [0.36.12] - 2026-12-28

### Fixed

- Linux lets a Docker volume take longer than five minutes to archive while Docker still answers. On both systems, Restore sees only completed volume archives.

## [0.36.11] - 2026-12-28

### Added

- Back up on Linux greys out suggested places on disks the reinstall wipes and explains why. You can still type a path for an extra copy. USB drives and memory cards come first, ahead of internal drives even when they support hot plugging.

## [0.36.10] - 2026-12-28

### Fixed

- Stopping a second copy removes its unfinished pieces. The Stop question and the result tell you where the completed Backup was saved.

## [0.36.9] - 2026-12-28

### Fixed

- On Windows and Linux, Back up now explains when Docker is stopped, does not answer or cannot list its volumes, and how to try again after a scan or Back up.

## [0.36.8] - 2026-12-28

### Added

- Restore on Linux uses the new distro’s install methods for apps saved on Linux, reports unmapped launchers and keeps Linux Git credential helpers. Preview restore now shows a dry run of an open Backup.

## [0.36.7] - 2026-12-28

### Added

- Windows Restore can use Linux app selections to install matching winget packages and list alternatives. It translates Git settings, keeps Linux-specific files for reference and puts SSH keys in the Windows profile.

## [0.36.6] - 2026-12-28

### Fixed

- On Windows, saving a Backup inside Hopover’s own folder no longer puts files from either save folder in the copy of Hopover beside the Backup.

## [0.36.5] - 2026-12-28

### Fixed

- A scan or Back up on Windows or Linux skips Docker volumes without a warning when the Docker command is missing. A stopped Docker still needs attention.

## [0.36.4] - 2026-12-28

### Fixed

- If Hopover can’t save a fresh copy of itself beside your Backup, `START HERE.txt` now points to the earlier copy when it’s still there. Beside an unrelated folder it tells you where to download Hopover.

## [0.36.3] - 2026-12-28

### Fixed

- A Linux Restore now puts the selected Docker volumes on your to-do list when Docker is missing, stopped or refuses access.

## [0.36.2] - 2026-12-28

### Changed

- The Google Drive research now includes shared test cases for ambiguous ownership, upload state, stale roots and per-account failures. Automatic exclusions remain disabled.

## [0.36.1] - 2026-12-28

### Fixed

- Restore logs have unique names even when two runs start in the same second. Tests keep logs in their scratch folders and clean up read-only Git objects on Windows.

## [0.36.0] - 2026-12-28

### Added

- The Linux Ready check warns about a missing installer USB and a stopped Dropbox. It flags Windows on a drive the reinstall wipes, asks about BitLocker and your Microsoft account when it detects Windows, and tells you if Windows can't read any surviving copy.

## [0.35.9] - 2026-12-28

### Fixed

- The contributor guide explains why native command stand-ins accept repeated flags and how to avoid competing for the same restore log.

## [0.35.8] - 2026-12-28

### Fixed

- The website now explains that Windows can start a restore offline and Linux may need a connection to install missing tools.

## [0.35.7] - 2026-12-27

### Changed

- Take the latest shared skills and scripts from `jwh3times/skills` (#197)

## [0.35.6] - 2026-12-27

### Changed

- Take the latest shared skills and scripts from `jwh3times/skills` (#196)

## [0.35.5] - 2026-12-27

### Fixed

- On drives where `Laptop` and `laptop` are the same name, Back up now spots a split Backup
  with that name in either the save folder or the second copy's folder before it starts.
  You can choose another name without waiting for 7-Zip to fail.
- On Windows, a failed or stopped Back up now leaves other Backups alone even when their
  names start with the same text.

## [0.35.4] - 2026-12-27

### Fixed

- The merging guide now explains when to retry a release after a temporary 1Password server
  error and when to stop. It also shows how to check whether a release went out if the
  website deploy fails.

## [0.35.3] - 2026-12-27

### Changed

- Take the latest shared skills and scripts from `jwh3times/skills` (#183)

## [0.35.2] - 2026-12-27

### Fixed

- A scan, a Back up and a Restore no longer wait forever when Docker is open but not answering. Each
  question to Docker now gets 30 seconds. After that, a Back up carries on without Docker's volumes
  and reports a problem, with the reason in Hopover's window (the terminal on Linux). A Restore puts
  the volumes on the to-do list.
- When Docker is running but fails to list its volumes, Hopover no longer takes that as having none.
  A Back up could finish without them and report no problem, and a Restore could write over volumes
  already on the PC.
- With an older Docker client, a stopped Docker is now reported as stopped. A Back up could take it
  as having no volumes.

## [0.35.1] - 2026-12-26

### Fixed

- Customize's help on Linux now names Wi-Fi networks, browser profiles and printers among the items a
  Back up leaves out when you untick them. On Windows it now names Wi-Fi networks and browser
  profiles too.
- Customize's help now says that turning a whole step off, on its own, keeps items such as Wi-Fi
  networks and browser profiles in the Backup, for a restore on the other system. To leave them out,
  untick them, or turn their group off on **Back up**. The message after saving no longer says that
  everything you turned off is left out.

## [0.35.0] - 2026-12-24

### Added

- On Linux, `python3 linux/ready.py <copy>...` checks a Backup before you wipe the PC, as **Check I'm
  ready** does on Windows. Give it every copy you made. It tests each one that survives the wipe with
  the password typed again, checks its age, Your files and your repos, and ends with what only you
  can confirm. It exits 0 for go, and 1 for no-go or a check that couldn't finish. It needs no sudo.
  Hopover's page on Linux doesn't have it yet.
- It judges whole drives, since a Linux installer offers to erase the whole drive: a Backup on another
  partition of a drive that holds the system or your home folder doesn't count. A copy survives on a
  drive that isn't wiped, on a network share from another PC, or in your Dropbox folder. Anywhere
  Hopover can't tell counts as wiped, and it says why.
- The Option `linux.wipedDrives` marks the other drives you'll erase, by the ID the check lists for
  each.

## [0.34.1] - 2026-12-23

### Changed

- Take the latest shared skills and scripts from `jwh3times/skills` (#174)

## [0.34.0] - 2026-12-23

### Added

- On Linux, **Also save a copy to** saves a second copy of the Backup in another folder and tests it
  there with the password before the Back up says it's done, as on Windows. The copy gets its own
  `Hopover` folder and `START HERE.txt`. If it fails, or you stop it, what was copied is removed and
  the Backup itself is kept. It never overwrites a file already there.
- On Linux, Back up suggests places to save, with their free space: USB drives first, then a
  `Hopover Backups` folder in Dropbox, then this PC's other mounted drives.
- `linux/backup_job.py --copy-to <folder>` saves that second copy from the command line, as
  `New-Backup.ps1 -CopyTo` does on Windows.

### Changed

- On Linux, a save folder that isn't there yet is made, as long as the folder it goes in is there
  and you can write to it.
- On Linux, Restore also looks for Backups in the `Hopover Backups` folder in Dropbox.
- On Linux, a Back up checks there is room for the copy too, and counts btrfs subvolumes of one drive
  as one drive. If either place is FAT32, the Backup and its copy are both saved in pieces.

## [0.33.0] - 2026-12-22

### Added

- On Linux, Back up now leaves a `Hopover` folder and `START HERE.txt` beside the Backup, as on
  Windows, so the drive can start the restore on the new PC. `START HERE.txt` lists every Backup in
  that folder and says how to put one back on Windows or Linux. A `Hopover` folder that Hopover
  didn't make is left as it is, and if either one can't be saved, the page says so and the Backup is
  kept.
- That folder has the 7-Zip a Windows PC needs to open the Backup with no network when the Hopover
  you back up with came from the release zip. When it has none, as from most clones,
  `START HERE.txt` says the Windows PC needs the network.

## [0.32.0] - 2026-12-22

### Added

- On Linux, a Backup saved on a FAT32 drive, such as most USB sticks, is written in 4000 MB pieces
  (`.hopover.7z.001`, `.002`, ...), since no file there can pass 4 GB. Keep the pieces together: a
  restore takes them as one Backup.
- `linux/backup_job.py --split-mb <n>` writes a Backup in pieces of that size on any drive, as
  `New-Backup.ps1 -SplitMB` does on Windows.

## [0.31.2] - 2026-12-22

### Added

- For contributors, `docs/agents/merging.md` says how to tell a CodeQL run that never started from a
  pending scan, a failed one and an alert, and how to start it: catch the branch up when it's
  behind `main`, or else ask before pushing an empty commit. It says when to stop, too (#162).

### Fixed

- For contributors, `docs/agents/merging.md` no longer says that re-running a failed `tag` job always
  helps: once the job has pushed its tags, a re-run doesn't create a missing GitHub Release.

## [0.31.1] - 2026-12-22

### Changed

- ci(deps): bump `actions/create-github-app-token` from `3.4.0` to `3.5.0` in the actions-minor-and-patch group (#161)

## [0.31.0] - 2026-12-22

### Added

- On Linux, Back up checks for space before it starts copying files. If the temporary files and
  the Backup share a drive, it checks for room for both. If space is short, it tells you how much
  you need and how much is free.

### Fixed

- On Linux, turning off **Include passwords and keys** now keeps local files ignored by Git,
  such as `.env`, out of the temporary copy as well as the finished Backup.

## [0.30.3] - 2026-12-21

### Changed

- Take the latest shared skills and scripts from `jwh3times/skills` (#157)

## [0.30.2] - 2026-12-21

### Changed

- build(deps): bump the `python-minor-and-patch` group with 2 updates (#154)

## [0.30.1] - 2026-12-21

### Fixed

- On Windows, starting Restore immediately after opening a Backup no longer leaves the page showing that Backup as open during Restore.

## [0.30.0] - 2026-12-21

### Added

- Linux Backups now save bookmarks and extension lists from Chrome, Edge and Firefox. Choose profiles in Customize. Firefox uses its newest dated bookmark backup.
- Choose CUPS printers to put on the Restore to-do list. Hopover saves queue names and connection types without device addresses.

### Fixed

- Back up on Linux keeps recognised browser profiles out of personal and developer file archives, even when you untick a profile.

## [0.29.0] - 2026-12-21

### Added

- On Linux, choose saved NetworkManager Wi-Fi networks in Customize. Turn on **Include passwords and keys** to keep supported profiles and their keys in your encrypted Backup. Hopover reports profiles it couldn't save.

### Fixed

- Linux Restore preserves spaces at the start and end of Wi-Fi names so it joins the intended network.

## [0.28.0] - 2026-12-20

### Added

- On Linux, Back up now finds Your files in the folders your desktop uses. Customize shows folder sizes and lets you leave out whole folders or individual subfolders. Restore puts the files in the new account's folders and keeps files already there.

## [0.27.1] - 2026-12-20

### Changed

- Take the latest shared skills and scripts from `jwh3times/skills` (#151)

## [0.27.0] - 2026-12-20

### Added

- On Linux, open a Backup and choose what comes back. Turn off whole groups or use **Customize…** to check individual items, read settings files and see what's inside an archive. Hopover keeps your choices in the unpacked copy, so you can close Hopover and come back to restore without reconnecting the drive or entering the password again. The original Backup stays unchanged.

## [0.26.15] - 2026-12-20

### Fixed

- On Windows, Customize can now show files when the path to the data folder uses a short
  (8.3) name.
- When you start Hopover through a short Windows path and save a Backup beside it, Back up
  now leaves the copy of Hopover you're running in place.

## [0.26.14] - 2026-12-20

### Fixed

- The Windows API tests now retry when they read `server.json` while Hopover is still writing it.
  This prevents an intermittent failure during server startup.

## [0.26.13] - 2026-12-20

### Fixed

- The docs now say what **Check I'm ready** really checks. Every copy of the Backup that survives
  the wipe must open with the password, the cloud copy in Google Drive or OneDrive included; before,
  `README.md`, `CHECKLIST.md` and `GLOSSARY.md` read as though one copy that opens was enough, and
  as though the cloud copy wasn't tested until you confirmed its upload. Ticking that the cloud
  copy has finished uploading is what lets the check say **Ready to wipe**.

## [0.26.12] - 2026-12-19

### Fixed

- On a fresh Windows, which has only Windows PowerShell 5.1, Hopover now reads back names such as
  `Café’s Backups` as it saved them. Before, every character outside plain English letters came
  back as two or three wrong ones in:
  - your Options, such as a dev folder or a save place
  - the record of each Back up, Open and Restore, so Restore can find an open Backup saved in such
    a folder
  - the PATH entries a restore adds back, and the ones Customize lists
  - the apps and Windows preferences a restore reads from the Backup

## [0.26.11] - 2026-12-18

### Changed

- `GLOSSARY.md` now describes the companion repo as a private git repository a developer keeps their data folder in and commits to by hand. Hopover never commits or pushes to it: the plan for a Back up to do so is dropped.

## [0.26.10] - 2026-12-18

### Changed

- The release workflow reads the release App's private key from 1Password's Hopover vault,
  through a service account, instead of keeping it as a GitHub secret.
  `node .github/release-app-key.mjs` stores a new key in the vault and checks the stored one
  signs in as the App.

## [0.26.9] - 2026-12-18

### Changed

- Hopover's website is at `https://hopover.dev`, served by a Cloudflare Worker with static assets (`site/wrangler.jsonc`) instead of Cloudflare Pages, which Cloudflare now keeps for existing projects. The README's Get Hopover links to it. The deploy reads its token from 1Password's `Cloudflare deploy` item, which needs Workers Scripts edit permission, and Workers Routes edit on the `hopover.dev` zone.
- Building the website needs the site's address (`--site-url`, the `site` environment's `SITE_URL`): it no longer falls back to `hopover.pages.dev`, which is another product's site.

## [0.26.8] - 2026-12-18

### Changed

- The website's deploy reads its Cloudflare token and account ID from 1Password's Hopover vault,
  through a service account, instead of keeping them as GitHub secrets.

## [0.26.7] - 2026-12-18

### Added

- Hopover has a website: one page that says what Hopover does and doesn't do, and whose Download
  button fetches the latest release's zip, with its version, size and date. It is rebuilt and
  deployed to Cloudflare Pages after every release, runs no script, and loads nothing from elsewhere.

## [0.26.6] - 2026-12-18

### Changed

- Hopover has a new look: its mark is a hare leaping right on a blue tile, in the browser tab, the
  page's header and every icon size, and the page takes the brand's colours in light and dark.
- The home page's Back up, Check I'm ready and Restore each show their icon. Buttons, cards and text
  boxes have clearer outlines, and keyboard focus shows a ring around the control.
- Error messages are shown in pale red with red text, readable in the dark theme too.
- The README opens with the banner and the line "Fresh install. Familiar PC.", and `docs/brand/`
  holds the brand guide, the logos, the icons, the colour tokens and the campaign images.

## [0.26.5] - 2026-12-16

### Fixed

- On Windows, Back up now counts the named Docker volumes you select when it checks for
  enough space. If Docker can't report a volume's size in time, the page and command line
  warn you before the Backup starts that you may need more space.

## [0.26.4] - 2026-12-16

### Fixed

- Windows Backups now keep files with names such as `Café.txt` and `日本.txt` in dev folders,
  directly in the dev root and among a repo's local files. They restore with their original names
  on Windows and Linux. Local files such as `.env` still require an encrypted Backup that includes
  passwords and keys.

## [0.26.3] - 2026-12-16

### Changed

- README and CHECKLIST are written for anyone, not just developers. README starts with what Hopover
  does, how to get it, and its three buttons (**Back up**, **Check I'm ready** and **Restore**), with
  what's covered and what isn't; the scripts, their parameters and the Options are under **For
  developers**. CHECKLIST follows the page: Back up (to a USB drive, with a copy in Google Drive or
  OneDrive), Check I'm ready until it passes, wipe and install, then Restore and the to-do list.

## [0.26.2] - 2026-12-15

### Fixed

- Back up suggests a Google Drive place that Google Drive accepts: `My Drive\Hopover Backups` on
  its drive, instead of a folder at the drive's top level, beside My Drive, which Google Drive
  refuses.
- Restore finds a Backup saved where Back up suggested in Google Drive or Dropbox: it also looks in
  the `Hopover Backups` folder in My Drive on a Google Drive drive and in each Dropbox account, so
  such a Backup is listed without **Choose file…**.

## [0.26.1] - 2026-12-15

### Fixed

- Back up's **Also save a copy to** no longer shows its folder field and suggested places before
  the box is ticked.
- After **Open**, Restore no longer says no Backup is open on a PC whose user folder is written
  with short 8.3 names (`C:\Users\RUNNER~1\...`): Hopover now knows its own unpacked copy there.
- A `restore-plan.json` written by hand with no `Skip` list no longer stops Customize and the
  Windows restore with "the array index evaluated to null".

## [0.26.0] - 2026-12-15

### Changed

- Both restores add each Claude Code MCP server with `claude mcp add-json`, its settings on
  standard input, so a server whose header or env values, command or arguments hold `"`, `%`, `^`,
  `&`, `|`, `<`, `>` or `!` is added unchanged instead of being left on the to-do list. What the
  restore prints still counts the values and never shows them.

### Fixed

- A server Claude Code refuses to add now goes on the to-do list, by name, instead of only not
  being counted. So does a server whose name isn't letters, digits, `-`, `_` or `.`.

## [0.25.0] - 2026-12-15

### Added

- Restore on Windows opens the Backup first: type its password and press **Open**, and Hopover
  unpacks it without asking for administrator rights. The page then shows the groups the Backup
  holds, each of which you can turn off, with **Customize…** to untick single items and
  **Preview restore** to see what restoring onto this PC would change. **Restore** then runs from
  the unpacked copy, with your choices and without the password again. Your choices are kept with
  the copy, never in the Backup file.
- One Backup is open at a time. Opening another deletes the first one's unpacked copy, and **I'm
  done** deletes the open one's. The Linux page still restores everything a Backup holds (#121).

### Fixed

- Opening or restoring another Backup no longer files the last Restore's to-do items under it.

## [0.24.1] - 2026-12-15

### Changed

- Take the latest shared skills and scripts from `jwh3times/skills` (#120)

## [0.24.0] - 2026-12-15

### Added

- Every Backup carries each Chrome, Edge and Firefox profile's bookmarks and the list of its
  extensions, never its history, passwords, cookies or sign-ins. Customize lists each profile under
  Settings, with its counts, and for Firefox the date of the bookmark backup it takes (Firefox
  backs its bookmarks up once a day).
- A restore puts the old PC's main Chrome or Edge bookmarks into a browser that has none yet. Every
  profile's bookmarks and extension list are also saved in `Documents\Bookmarks from your old PC`,
  as a bookmarks file any browser imports and a page linking each extension to its store. A file
  already there is kept.
- The to-do list gains the bookmarks to import, the extensions to install again, turning on each
  browser's sync, and each printer to set up again (with its driver and port). The settings export
  writes the printers as `windows\printers.json`, leaving out the ones Windows makes itself, and
  Customize lists them so you can untick any. Printers are never installed for you.
- The Linux restore does the same for the Linux builds of Chrome and Edge, and puts Firefox's
  files and the printers on the to-do list.

## [0.23.0] - 2026-12-15

### Added

- A Back up can save a second copy in another folder: tick **Also save a copy to** on the page, or
  give `New-Backup.ps1 -CopyTo <folder>`. The copy gets its own `Hopover` folder and
  `START HERE.txt`, and it's tested where it lands, with the password, before the Back up says it's
  done. If the copy fails, it's removed and the Back up ends saying so, while the Backup itself
  stays where it was saved. The room check counts the copy's drive too, and if either place is
  FAT32 the Backup is saved in 4000 MB pieces.
- Back up's page suggests places to save, each with its free space: USB drives first, then
  OneDrive, Dropbox and Google Drive folders (a `Hopover Backups` folder in each), then your other
  drives. A drive you marked to be wiped is shown but can't be picked, and the Windows drive isn't
  offered. Windows only for now.
- **Check I'm ready** starts with every copy of the Backup you just made ticked, the second copy
  too.

### Changed

- A Back up makes the folder you save to, or copy to, when the folder it would go in is there, so
  `E:\Backups` works on a drive that has no such folder yet. It makes it only once it knows
  there's room, and a folder whose own folder is missing is still refused.

## [0.22.1] - 2026-12-15

### Changed

- Take the latest shared skills and scripts from `jwh3times/skills` (#109)

## [0.22.0] - 2026-12-15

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

## [0.21.0] - 2026-12-15

### Added

- The release zip now carries the 7-Zip Hopover uses (`lib\7zr.exe`), with its licence notice
  beside it, so a fresh PC with no network yet can still open a Backup. Hopover runs it only when
  it matches the pinned version and checksum; a copy that doesn't is refused, and Hopover
  downloads its own instead, as a copy cloned from git always has.

### Changed

- Each release's zip is built and checked before its version is tagged: a 7-Zip download that
  doesn't match the pin, or a zip missing it, stops the release with nothing published.

## [0.20.0] - 2026-12-15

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

## [0.19.0] - 2026-12-14

### Added

- A Back up on Windows now carries **Your files**: Desktop, Documents, Pictures, Music, Videos
  and Downloads, each folder an item of its own, and each folder directly inside one an item
  **Customize…** can untick. A folder OneDrive or Dropbox syncs is listed but left out, since it
  comes back when you sign in, unless you tick it in **Customize…**, and the plan remembers that
  tick. Your dev folder is left out wherever it sits, since the repos and dev folders steps bring
  it back. File names in any language are kept.
- A new **your-files** restore step puts them into the new account's own folders, whatever its
  user name: its Known Folders on Windows, its XDG folders (`Documents`, or `Dokumente` and the
  like) on Linux. It never replaces a file already there, and says how many it kept. Turning
  **Your files** off leaves them out of the Back up and the restore.
- A Backup that holds any of these folders passes the **Check I'm ready** line for Your files.

## [0.18.6] - 2026-12-14

### Changed

- build(deps): Bump `ruff` from `0.17.6` to `0.17.7` in the python-minor-and-patch group (#107)

## [0.18.5] - 2026-12-14

### Fixed

- A Back up on Windows keeps your SSH keys while a restore onto Linux would still put them back:
  turning the app-data step off in **Customize…** no longer drops them while **Developer tools**
  is on. Turning **Settings** off on Windows unticks the keys, so that switch still leaves them
  out, as turning **Developer tools** off does on Linux.

## [0.18.4] - 2026-12-14

### Fixed

- For contributors, `AGENTS.md` names every stand-in the Linux API tests give the page server,
  the scan's `tests\fixtures\stub_scan.py` included, and says that `test_backup_job.py`'s
  `MakesTheBackup` needs a 7-Zip as `test_backup.py` does. `docs/agents/docs.md` now follows the
  shared ADR format for an ADR the code has moved on from: a new ADR names the old approach, and
  the old one is deleted rather than marked superseded.

## [0.18.3] - 2026-12-13

### Fixed

- For contributors, `docs/agents/releases.md` lists `v0.0.0`, the tag the first release counted
  from, under its `Skipped tags` setting's **Ignore** list. It has no changelog section, so the
  records audit no longer reports it as a tag without one.

## [0.18.2] - 2026-12-13

### Fixed

- For contributors, `docs/agents/test-proof.md` says what the newer Linux unit tests need to
  prove anything in a container: `test_backup_job.py` a 7-Zip with `CI=1`; `test_extras.py`,
  `test_export_settings.py` and `test_capture_restore.py` `git`, which `python:3.10-slim` lacks;
  and their not-root tests a container run as a normal user, where root skips them. It also says
  that two file-mode checks run only on Linux, inside their tests, so a green run on Windows
  proves nothing about them.

## [0.18.1] - 2026-12-13

### Changed

- Take the latest shared skills and scripts from `jwh3times/skills` (#102)

## [0.18.0] - 2026-12-13

### Added

- **View** on Back up's **Customize…** on Linux (`hopover.sh`), as on Windows: each config file
  the scan found (Git, VS Code, Claude Code, Codex) opens in the page's viewer, as the Backup
  would carry it, with any secret already redacted. The viewer shows only the scan's own files,
  and none over 4 MB. There is still no **Preview restore** on Linux.

## [0.17.2] - 2026-12-13

### Changed

- Take the latest shared skills and scripts from `jwh3times/skills` (#101)

## [0.17.1] - 2026-12-11

### Changed

- Take the latest shared skills and scripts from `jwh3times/skills` (#96)

## [0.17.0] - 2026-12-11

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

## [0.16.1] - 2026-12-11

### Changed

- Take the latest shared skills and scripts from `jwh3times/skills` (#95)

## [0.16.0] - 2026-12-08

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

## [0.15.15] - 2026-12-08

### Changed

- Take the latest shared skills and scripts from `jwh3times/skills` (#91)

## [0.15.14] - 2026-12-08

### Added

- For contributors, `linux/export_settings.py` now captures the secret environment variables a
  Linux PC sets for the user: the ones its environment.d files, shell startup files (`~/.profile`,
  `~/.bashrc`, `~/.zshrc` and the like) and a Hopover restore's own `secret-env.sh` export. It reads
  each line as the shell does, so a variable a function only sets locally, or one set for a single
  command, is left out. It names them where the Windows export names the user's secret variables,
  and keeps their values only in the passwords and keys part of an encrypted Backup, where the
  Linux restore sets them again. A copied file that still holds one of the values is taken out of
  the export, as on Windows.
- For contributors, `linux/extras.py` can add the `~/.ssh` folder as the `app-ssh` item
  (`--include app-ssh`), for an encrypted Backup that includes passwords and keys only, as a
  Windows Back up does. Any other Backup leaves it out, and the Linux restore puts the keys back
  readable by the user alone.

## [0.15.13] - 2026-12-08

### Added

- For contributors, `linux/export_settings.py` exports a Linux PC's developer settings for a Linux
  Back up:
  - the git config, the global gitignore and `.npmrc`
  - the npm, .NET, Go, Cargo, uv and PowerShell package lists
  - Docker's volumes, containers and images
  - VS Code's settings, snippets and extensions, from any build the Linux restore puts back or from
    Flathub
  - Claude Code's config, memory and MCP servers, with the servers' env and header values hidden
  - Codex's config and rules
  - the report of the repos under the dev root and what a fresh clone would lose

  It writes each file where the Windows export writes it, so the restore plan and both restores
  read a Linux Backup's settings as they read a Windows one's. It redacts and leak-scans the same
  way as on Windows. With `--secrets-dir` it keeps the original of every file it redacted, for an
  encrypted Backup that includes passwords and keys. Sign-in sessions are never captured.
- For contributors, `linux/extras.py` archives a Linux PC's developer extras for a Linux Back up:
  - each folder in the dev root that isn't a repo
  - the files directly in the dev root
  - the repos' gitignored local files, which only an encrypted Backup that includes passwords and
    keys keeps
  - each repo's uncommitted changes, as a patch and its new files
  - Docker's named volumes

  They are zips listed in a `manifest.json` with the fields the Windows extras write. `--list-only`
  lists each item and its size without archiving anything. Nothing on the page uses either module
  yet: the Linux page still offers Restore only.

## [0.15.12] - 2026-12-08

### Changed

- Take the latest shared skills and scripts from `jwh3times/skills` (#85)

## [0.15.11] - 2026-12-08

### Added

- For contributors, `linux/apps.py` finds the apps on a Linux PC by the launchers its menu shows,
  for a Linux Back up to list: Flatpaks, snaps, AppImages, and the distro package that owns each
  launcher (asked of dpkg, rpm or pacman), so a library or a runtime is never listed as an app.
  Each app gets its catalog key from `catalog/linux-packages.json` when the catalog knows it,
  found by how the catalog installs it or by its name, so an app from a vendor's `.deb`, a snap or
  a renamed AppImage is known too; one the catalog doesn't know is listed by its package, Flathub
  id, snap, AppImage or launcher. `python3 linux/apps.py` prints the list. Nothing on the page uses
  it yet: the Linux page still offers Restore only.

## [0.15.10] - 2026-12-08

### Added

- For contributors, the Linux Backup module (`linux/backup.py`) makes Backups as well as finding,
  testing and unpacking them: `python3 linux/backup.py make <staging folder> --destination <folder>
  --name <name>`, with the password on standard input. It makes the same Backup Windows makes:
  AES-256 with hidden file names, a `hopover.json` with Windows' fields in their order that says the
  Backup comes from Linux, pieces when it is split, and no passwords or keys in an unprotected Backup
  or one made without them. It gives the password twice, because p7zip 16.02 asks again to verify
  it. Nothing on Linux fills a staging folder yet, so the Linux page still offers Restore only; this
  is the first part of backing up a Linux PC.

## [0.15.9] - 2026-12-08

### Fixed

- For contributors, `AGENTS.md` says `node scripts/stamp-changelog.mjs --dry-run` shows the
  sections the release workflow would stamp only on `main`, and `docs/agents/merging.md` says how
  a branch's dry run differs from the merge and how to preview a branch's release exactly. It used
  to say the dry run shows those sections anywhere, but on a branch its versions run ahead of the
  one the merge mints.

## [0.15.8] - 2026-12-08

### Fixed

- The settings export no longer prints a red `Cannot bind argument to parameter 'LiteralPath'`
  error when your user account has no Startup folder, as on a fresh or trimmed profile. The export
  already carried on and its startup apps list was right; now it skips the missing folder quietly,
  in Windows PowerShell 5.1 and PowerShell 7.
- For contributors, `AGENTS.md`'s note on `[Environment]::GetFolderPath` says that 5.1 also returns
  an empty string for some missing known folders, such as `Startup`. It used to say only
  PowerShell 7 does.

## [0.15.7] - 2026-12-07

### Changed

- Take the latest shared skills and scripts from `jwh3times/skills` (#83)

## [0.15.6] - 2026-12-07

### Changed

- ci(deps): Bump the `actions-minor-and-patch` group with 2 updates (#84)

## [0.15.5] - 2026-12-02

### Changed

- `README.md`'s **hopover.sh** section says Hopover's page on Linux has **Restore** only, with no
  restore plan view, so a Restore follows the plan the Backup carries. Before, it named work
  planned for a later version. Its **Check I'm ready** bullet says what a drive switch judges
  again: the Options and how long ago the Backup was made. Anything the check saw on the PC, such
  as a repo you've just pushed or an installer USB you've just plugged in, needs **Check** again.
- For contributors:
  - `docs/agents/open-pr.md`'s fast checks run Pester when a branch changes `catalog/`,
    `tests/api-cases.json` or `ui/`, and the Linux unit tests when it changes `catalog/`. A
    branch that changed only those used to skip the tests that read them.
  - `AGENTS.md` names `tests\api-cases.json` and `tests\fixtures\`, and says only `test_api.py`'s
    server tests skip off Linux.
  - `docs/agents/test-proof.md` says to set `USER` when proving the Linux tests in a container run
    as a user with no passwd entry. Without it the restore cases fail as if the code were wrong.
  - `docs/agents/docs.md` says to update `CHECKLIST.md` when what a restore asks of the user
    changes.

## [0.15.4] - 2026-12-02

### Fixed

- **Customize…** on Hopover's Back up no longer says your choices could be lost. It keeps them when
  you go back to Back up, as the group switches do, but it showed the restore plan page's **Save
  plan** button, an **Unsaved changes** label and **Undo unsaved changes**, and its "How this
  works" said **Save plan** keeps your choices. Those are gone from Customize, and "How this works"
  says **Back to Back up** keeps your choices. The restore plan page (`Show-RestorePlan.ps1`) is
  unchanged.

## [0.15.3] - 2026-12-01

### Fixed

- For contributors, `docs/agents/test-proof.md`'s example of a Pester test's full name names a test
  that exists, `Split-List.drops the empty string an unset list parameter passes`. The old example
  had been renamed away, so copying it into the command ran no test.

## [0.15.2] - 2026-12-01

### Changed

- `CHECKLIST.md` says how to carry on after a Restore from Hopover's page: rerun a step with its
  to-do item's **I've opened it, finish it**, or **Restore** again, or from the command line give
  `Restore.ps1` the Backup with `-Backup`. Its `New-Backup.ps1` row names **Restore** on the page
  beside `Restore.ps1 -Backup <file>`.
- For contributors, `docs/agents/dependabot.md` says every Windows script that makes, checks or
  restores a Backup downloads `7zr.exe`, and `AGENTS.md` lists two more PowerShell traps: a
  function finding a variable through its callers' scopes, and PowerShell 7's
  `[Environment]::GetFolderPath` returning an empty string for a known folder that doesn't exist.

## [0.15.1] - 2026-12-01

### Changed

- For contributors, `docs/agents/merging.md` warns that CodeQL judges test data by its key's name.
  A test fixture that reads a value out of a `Secret*`, `password` or `token` key and writes it to
  a file raises a clear-text storage alert that blocks the merge, so build fixture JSON from
  literals instead.
- For contributors, `docs/agents/test-proof.md` says how to run the Linux restore's Linux-only unit
  tests (file modes, a bash read-back) on Windows, in a Docker container.

## [0.15.0] - 2026-12-01

### Added

- The Linux restore sets the secret user environment variables an encrypted Backup with passwords
  and keys holds. It puts them in `~/.config/hopover/secret-env.sh`, which only you can read, and
  `~/.profile` reads that file. It prints their names, never their values. The secret variables the
  Backup doesn't hold go on the to-do list, as on Windows. The new `env-user` step is in the
  Settings group.
- An encrypted Backup with passwords and keys keeps your Claude Code MCP servers' env and header
  values. Both restores add each server with them, and print how many values a server has, never
  what they are.
- Both restores also add MCP servers that run a command, not just those with a URL. On Linux, a
  server Windows started through `cmd /c` runs its command directly.
- An MCP server a restore can't add goes on the to-do list by name. That covers a Backup without
  its values, a command written for Windows on Linux, and a value Windows' command prompt would
  change.

### Changed

- The restore plan lists an MCP server with passwords and keys as one to restore when the Backup
  keeps them, rather than as one to add by hand.

## [0.14.1] - 2026-11-30

### Fixed

- Back up's **Choose…** and Restore's **Choose file…** open Windows' dialog in front of the
  browser. Before, it opened behind the browser, so the page looked as if nothing happened until
  the dialog was found with Alt+Tab.
- The folder dialog behind **Choose…** is titled "Where to save the Backup" rather than "Browse For
  Folder", and it's Windows' current folder dialog, with the address bar and a search box, in place
  of the old folder tree.

## [0.14.0] - 2026-11-30

### Added

- An encrypted Backup carries your passwords and keys, so the restore can put them back: the values
  of secret environment variables, the original of every settings file the export hides a token or
  password in (an `.npmrc` login, a password in a git URL), local `.env` files and the `.ssh`
  folder. The Back up form's **Include passwords and keys** box is ticked by default; untick it, or
  run `New-Backup.ps1 -NoPasswordsAndKeys`, to leave them out.
- The Windows restore puts those settings files back whole, restores `.npmrc` and sets the secret
  environment variables, printing their names but never their values. The npm login and secrets
  to-do items then list only what is still missing, and the restore plan lists the variables the
  Backup keeps, without their values.
- The Linux restore uses the same originals for the files it copies, restores `.npmrc`, and puts
  `~/.ssh` back, readable only by you, without overwriting a key that is already there.

### Security

- An unencrypted Backup, or one made with **Include passwords and keys** unticked, holds none of
  them, whatever was captured. Sign-in sessions, credential stores and browser cookies are never
  captured in any Backup, so a stolen Backup can't sign anyone in. The settings the export writes
  to a data folder, the companion repository or a Backup's `data` folder stay redacted as before.

## [0.13.0] - 2026-11-30

### Added

- A Restore on Hopover's page carries on after a restart. When a step needs Windows to restart
  before the rest can work (a driver or a Windows feature that finishes installing then, or an
  installer that exits with 3010), the Restore stops after it and waits. The page says so, with
  **Restart now…** (it restarts only once you confirm) and **Stop this restore…**. As you sign in
  again, Hopover opens by itself and carries on from the next step, from the unpacked copy, with no
  password to type, keeping the to-do list so far. If it doesn't, **Carry on now** on the start
  page does.
- To-do items that wait on an app being opened once (Windows Terminal, Docker Desktop, and the app
  data of Stream Deck, SimHub, games and the like), or on dev tools being installed, have
  **I've opened it, finish it**. It runs just that step again, in the same pass, and ticks the item
  only when the step finished well.
- `Restore.ps1` stops after a step that needs Windows to restart and says so. `-After <step>`
  carries on after that step.

### Changed

- No message asks you to type `-Steps` (or `--steps` on Linux) any more. A step that waits on
  something says to restore again, or has a button on the page that runs it again.
- While a Restore waits for a restart, starting another Restore, **I'm done** and finishing a to-do
  item are refused, so the copy it carries on from stays.

## [0.12.1] - 2026-11-30

### Changed

- Take the latest shared skills and scripts from `jwh3times/skills` (#64)

## [0.12.0] - 2026-11-30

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

## [0.11.0] - 2026-11-30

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

## [0.10.3] - 2026-11-29

### Changed

- For contributors, `AGENTS.md`'s Windows PowerShell 5.1 "Watch for" list names the BOM-less `.ps1`
  trap: 5.1 reads such a file in the ANSI code page, so a literal non-ASCII character is garbled in
  5.1 only. Keep `*.ps1` files ASCII and build such a character from its code point
  (`[char]0x00E9`); PSScriptAnalyzer's `PSUseBOMForUnicodeEncodedFile` warning flags the slip.

## [0.10.2] - 2026-11-29

### Changed

- For contributors, `docs/agents/test-proof.md` says how to run a data-driven Pester test on its
  own: an `It` with `-ForEach` data is selected by the `It` line as written, with its `<…>`
  placeholders, such as `The icon set.has <name> at <size> px`. A case's filled-in name selects no
  test, so a run meant to go red runs nothing.

## [0.10.1] - 2026-11-28

### Added

- The Hopover page has a favicon: a blue tile with an arc hopping from a faint dot to a solid one,
  which switches to a lighter blue with a dark mark when the browser is in dark mode.
- The mark's source is `ui/favicon.svg`, with a PNG set rendered from it in `ui/icons/`
  (16, 32 and 48 px, a 180 px Apple touch icon, 192 and 512 px app icons, and a maskable 512 px
  one) and a `favicon.ico` holding the 16, 32 and 48 px sizes.

## [0.10.0] - 2026-11-28

### Added

- **Restore** on the page works. It lists the Backups it finds on this PC's drives (their root
  and `Hopover` folder), in Desktop, Documents, Downloads and OneDrive, and beside the folder
  Hopover started from, newest first, with each one's date and size. **Choose file…** opens
  Windows' file dialog for a Backup kept anywhere else, or renamed.
- You type the Backup's password once, and Windows asks for administrator rights once, as the
  restore starts. Hopover restores the steps that need the rights first (drivers, drive letters,
  Windows settings), then your own steps as you, then the app data under Program Files once the
  apps it belongs to are installed. Say No when Windows asks, and your own steps still run.
- What only you can do after a restore (sign in, install what no installer covers, set secrets)
  is a to-do list on Hopover's start page, shown every time Hopover opens until each item is
  ticked. It survives closing Hopover.
- The start page shows the size of the Backup's unpacked copy, which holds its files unencrypted.
  **I'm done**, or ticking the last to-do item, deletes it. Hopover deletes only a copy it
  unpacked, and never while a restore is running from it.
- `Restore-Backup.ps1` restores a Backup in one go from PowerShell, with the same single
  administrator prompt; the page runs it. `Restore.ps1 -Pass first|user|last` runs one of its
  three passes.

### Changed

- `Restore.ps1 -Backup` puts its unpacked copy on the same to-do list, so **I'm done** on the
  page deletes it too.
- A restore puts the Claude Code, Codex and repos reminders on its list only when the Backup holds
  those settings or repos.

### Fixed

- A renamed Backup (one whose name no longer ends in `.hopover.7z`) no longer stops a restore with
  "Cannot find an overload for GetFileNameWithoutExtension".

## [0.9.2] - 2026-11-28

### Changed

- Take the latest shared skills and scripts from `jwh3times/skills` (#53)

## [0.9.1] - 2026-11-28

### Changed

- Take the latest shared skills and scripts from `jwh3times/skills` (#51)

## [0.9.0] - 2026-11-28

### Added

- Back up on the page shows what it would hold in plain groups: Apps, Settings, Games and
  Developer tools (Your files comes later), and only the groups found on this PC, each with its
  size. A switch turns a whole group off; a group holding something over 50 GB is marked in amber.
- Back up looks through this PC first, in the background (`Measure-Backup.ps1`): your apps,
  settings, app data and dev folders, with their sizes, archiving nothing. It shows the latest
  look until you choose "Look again".
- **Customize** lists every item of every group, with its size and an amber mark over 50 GB, as
  the restore plan page does, and holds **Preview restore**, which shows what a restore onto this
  PC would change and changes nothing.
- `catalog/groups.json` says which group each restore step belongs to, for the page and both
  restores; `Restore.ps1 -List` and `restore-linux.sh --list` show it. Game app data (Steam,
  SimHub, World of Warcraft) is in Games.
- `Backup-Extras.ps1 -ListOnly` lists what it would archive, with its size, and archives nothing.

### Changed

- A Back up leaves out what the plan (`restore-plan.json`) turns off: the app data, dev folders
  and Docker volumes you untick or whose step is off, and the drivers when their step is off. A
  step the Linux restore has too stays in until the plan turns it off for Linux as well.
  `Backup-Extras.ps1` run on its own leaves them out the same way.
- The restore plan page shows each item's size, and its steps under their groups.

### Fixed

- Saving the restore plan from the page no longer drops the steps it turns off for the Linux
  restore (`LinuxSkipSteps`).

## [0.8.1] - 2026-11-28

### Changed

- Take the latest shared skills and scripts from `jwh3times/skills` (#49)

## [0.8.0] - 2026-11-28

### Added

- A Back up from the page now includes the drivers: Windows asks once, as the Back up starts, for
  administrator rights, and only the drivers export runs with them, in a separate helper
  (`Invoke-AdminSteps.ps1`). Every other step still runs as you, so the files it writes belong to
  you. The helper's steps show on the page like the others, and it stops when the job does. The
  restore plan's Drivers view lists the devices of a Backup's drivers however they were saved.
- Choosing No at that prompt still makes the Backup, without the drivers, and the page says what
  was left out and how to include it. When the helper stops before it saves the drivers, the page
  says so and names the log, `admin-steps.log` in the job's folder, that holds what it printed.
- The `HOPOVER_OPTIONS` environment variable names the options file to read instead of the
  account's own, on Windows and on Linux. The helper uses it to read your Options rather than
  those of the account that approved the prompt.

### Changed

- `New-Backup.ps1` run from a prompt without administrator rights now asks for them for the
  drivers, instead of leaving the drivers out. From an elevated prompt it asks nothing.

## [0.7.0] - 2026-11-27

### Added

- The Ready check judges a Backup: `Test-WipeReady.ps1 -Backup <file>[,<copy>]` asks for its
  password again and says go or no-go for wiping. It fails when every copy is on a drive that will
  be wiped (the Windows drive always is, and the `wipedDrives` Option names the others), when a
  copy that survives doesn't open with the password where it is saved (7-Zip tests every file),
  when the copies aren't of one Backup, when the Backup was made more than 24 hours ago (by the
  time in its `hopover.json`, not the file's date), when it leaves out Your files and no cloud
  backup service (Backblaze) has caught up, and when a repo under the dev root has uncommitted
  changes, unpushed commits, stashes or no remote, or git can't read it.
- A copy on a network share, or in a folder OneDrive, Dropbox or Google Drive syncs, survives the
  wipe; one in a synced folder adds "it finished uploading" to the list you confirm.
- The check warns when no installer USB is plugged in, and now recognises a Linux live USB
  (Ubuntu, Debian, Fedora, Arch) as well as Windows setup. It notes a removable drive holding the
  Backup to unplug before setup, and a volume on dynamic disks.

### Changed

- `Test-WipeReady.ps1` needs `-Backup`, and no longer takes `-KeepDrives`, `-MigrationRoot` or
  `-SkipDocker`. It no longer checks the data folder's exports, their leak scan, the extras and
  driver exports, or the data folder and tool folder being pushed: the Backup carries all of it.
- 2FA recovery codes are something you confirm on the list, instead of files the check looks for
  on a drive you keep.
- `Export-Settings.ps1` judges a repo's unsaved work with the same code as the Ready check.

### Removed

- The `keepDrives` and `recoveryFiles` Options. Hopover ignores them where a `config.json` or
  `options.json` still has them.

## [0.6.1] - 2026-11-27

### Changed

- Take the latest shared skills and scripts from `jwh3times/skills` (#45)

## [0.6.0] - 2026-11-27

### Added

- Restore a Windows Backup on Linux: `linux/restore-linux.sh --backup <file>.hopover.7z` (or a
  split one's `.001`). Each run asks once for the password of an encrypted Backup, or reads it
  from standard input when a program pipes it in, and the password reaches 7-Zip only on its
  standard input. A wrong password, or a Backup made by a newer Hopover, stops the restore before
  anything is unpacked. The Backup is unpacked to `~/.local/share/hopover/restore/<Backup name>`,
  readable only by you, and the restore runs from there with the plan and Options the Backup
  carries. A rerun reuses that copy, and the restore says how to delete it once you're done.
  `--dry-run` unpacks to a temporary folder and removes it at the end.
- `restore-linux.sh --backup` installs 7-Zip when it's missing: the distro's `7zip` package, or
  `p7zip` where there is none (Fedora 41 and 42). It uses whichever of `7z`, `7zz` (Ubuntu 22.04,
  Debian 12) and `7za` is installed, including when a password has accented or non-Latin letters.
- `linux/backup.py`, the Backup module on Linux, finds, tests and unpacks Backups, and runs on its
  own too (`python3 linux/backup.py find|test|unpack`).

### Changed

- For contributors, `linux/tests/Test-LinuxRestore.ps1` restores a fixture Backup it makes with
  the Backup module, on Ubuntu 22.04 and Debian 12 as well as the newest of each distro; `-Backup`
  restores one of yours, and `-DataDir` a data folder. A new test opens a Backup made by the
  PowerShell module with the Python one, so `tests/Invoke-PowerShellChecks.ps1` now needs `uv`, and
  CI's Linux runner installs `7zip` for the Python module's tests.

## [0.5.3] - 2026-11-27

### Changed

- Take the latest shared skills and scripts from `jwh3times/skills` (#11)

## [0.5.2] - 2026-11-27

### Changed

- For contributors, `AGENTS.md` lists two more Windows PowerShell 5.1 traps. A file from
  `Get-ChildItem` turns into its bare name, not its full path, where a string is expected. A
  process started with its input redirected gets a BOM before what's written to it, so start one
  with `Start-InputProcess` in `lib/Backup.ps1`.

## [0.5.1] - 2026-11-27

### Fixed

- For contributors, the page API's job tests no longer fail at random. The stand-in Back up they
  use leaves its staging copy and half-written Backup before it says its step has started, so a
  test that waits for that event always finds them.

## [0.5.0] - 2026-11-27

### Added

- Double-click `Hopover.cmd` to open Hopover's page in your browser, with **Back up**, **Check
  I'm ready** and **Restore**. It starts Windows PowerShell 5.1 with the script execution policy
  bypassed for that run, so a downloaded copy works on a fresh install, in a minimized window
  titled "Hopover is running — close this to stop". **Check I'm ready** and **Restore** say which
  script to run until they arrive on the page.
- **Back up** on the page makes a Backup: give it a name, a password typed twice (**Show** shows
  it, **Suggest one** makes one of four random words) and where to save it, typed or chosen in
  Windows' folder dialog. It runs the same `New-Backup.ps1` as the command line, so it makes the
  same Backup, and the page shows each step as it goes. A password under 8 characters, two that
  differ, a name Windows keeps for a device (such as `CON`), a folder that isn't a whole path or
  isn't there, and a name already used there are refused in plain words. Drivers, which need
  administrator rights, are left out with a note for now.
- A Back up runs in the background. Closing the browser tab doesn't stop it, and opening Hopover
  again shows how it's going. Only closing Hopover's window, or **Stop…** confirmed on the page,
  ends it; either way its unencrypted working copy is removed, and so is the half-made Backup
  unless it had finished packing.
- Only one Hopover runs at a time: starting it again opens the page of the one already running,
  even while that one is busy.
- `New-Backup.ps1 -EventLog <file>` also writes its progress as JSON events, one per line, which is
  how the page follows it.

### Changed

- The page is served the way the restore plan page was (on `http://localhost` only, with a
  per-run token and a policy that lets the page reach nothing but Hopover), and Hopover's page
  takes the token from the address Hopover opens rather than carrying it, so another user signed
  in to the same PC can't use it. `Show-RestorePlan.ps1` now shares that server code.

## [0.4.1] - 2026-11-27

### Changed

- The README now says `Restore.ps1 -Backup` restores with the Options the Backup carries. Keeping
  them in the data folder's `config.json` is needed only to restore without a Backup.

## [0.4.0] - 2026-11-27

### Added

- `Restore.ps1 -Backup "<file>.hopover.7z"` restores straight from a Backup on Windows. It checks
  the Backup before unpacking anything, and asks for the password only when the Backup is
  encrypted (or reads it from a pipe). A wrong password, or a Backup made by a newer Hopover, stops
  it in plain words before any step runs and with nothing unpacked.
- The Backup is unpacked to `%LOCALAPPDATA%\Hopover\restore\<name>`, and the restore runs from
  that copy. Later runs of the same account reuse it, the elevated and normal passes included. A
  different Backup with the same name, or a copy an earlier run left half-done, is unpacked
  afresh. Hopover only ever replaces a folder there that it unpacked itself.
- The unpacked copy holds the Backup's files unencrypted, passwords and keys included, so a real
  run ends by saying where it is and to delete it once the restore is finished. `-DryRun` with no
  copy to reuse unpacks to a temporary folder and removes it at the end, so a dry run leaves
  nothing behind.
- `-Backup` can't be combined with `-DataDir` or `-MigrationRoot`, since the Backup holds the data
  folder.

### Fixed

- A password piped into `New-Backup.ps1` running in PowerShell 7 no longer starts with the
  invisible byte-order mark Windows PowerShell 5.1 puts in front of text it pipes on a UTF-8
  console, so the Backup opens with the password you piped rather than one with a hidden character
  in front.

## [0.3.0] - 2026-11-27

### Added

- `New-Backup.ps1` makes a Backup: one file, `<name>.hopover.7z`, that holds what the capture
  scripts collect (the app catalog and winget export, the settings export, the extras, and the
  drivers when run elevated), the options it was made with, and your `restore-plan.json` and
  `NOTES.md`. It's encrypted by default (AES-256, with the file names hidden too), with a password
  you type twice or pipe in; a forgotten password can't be recovered. `-NoEncryption` makes one
  anyone can open, which leaves out the extras that hold passwords and keys (`.env` files and
  `.ssh`). Your data folder is only read, and the staging copy is removed afterwards. Restoring
  straight from a Backup comes in a later release.
- Each Backup carries a `hopover.json` recording its format version, the Hopover version that made
  it, when and on which PC, whether it's encrypted and holds passwords and keys, and every app by
  its catalog key with its winget or Chocolatey id.
- Backups are made with 7-Zip's `7zr.exe`, pinned by version and SHA-256 in `lib\7zip.json`. It's
  downloaded to `%LOCALAPPDATA%\Hopover\bin` on first use, and a file whose hash differs is
  refused. The password reaches 7-Zip only on its standard input, never a command line, and any
  7-Zip opens a Backup given its password.
- The release zip records its own version (`lib\version.txt`), so a Backup made from it says which
  Hopover made it.

## [0.2.6] - 2026-11-26

### Added

- Hopover reads its options from a per-user `options.json` as well:
  `%LOCALAPPDATA%\Hopover\options.json` on Windows, and `~/.config/hopover/options.json` (or under
  `$XDG_CONFIG_HOME`) on Linux. Each script starts from the defaults, applies the data folder's
  `config.json`, then `options.json` over it key by key, and its own parameters still win. Until a
  Backup carries your options, keep them in the data folder's `config.json`, which survives the
  reinstall with it.
- A `wipedDrives` option lists the drives the reinstall will erase; the Windows drive always
  counts. Nothing reads it yet: the coming Ready check will.
- `GLOSSARY.md` holds Hopover's terms, and ADRs 0002 and 0003 record the decisions behind the
  coming one-click Backup: a single encrypted `.7z` made with a bundled 7-Zip, and PowerShell with
  a browser page instead of a packaged app.

### Changed

- Messages that asked you to set an option in `config.json` now name the file to edit:
  `options.json` when it exists, else the data folder's `config.json`. `Test-WipeReady.ps1`'s
  check for a missing file is now called "Options".
- Keys starting with `$` or `_` are now skipped inside sections such as `linux` on Windows too, as
  the Linux restore already did.

## [0.2.5] - 2026-11-26

### Changed

- The Dependabot review notes in `docs/agents/dependabot.md` record that `uv` updates run on
  Python 3.15: the first run after the pin moved from 3.9 succeeded on 2026-11-25. They also say
  that a successful run that opens no PR means no update was due.

## [0.2.4] - 2026-11-25

### Changed

- Take the latest shared skills and scripts from `jwh3times/skills` (#8)

## [0.2.3] - 2026-11-25

### Changed

- CI and the release workflow run on Node 26, the newest release, instead of 22. The agent and
  release scripts in `scripts/` still run on Node 22 and later.

## [0.2.2] - 2026-11-25

### Changed

- Take the latest shared skills and scripts from `jwh3times/skills` (#6)

## [0.2.1] - 2026-11-24

### Changed

- Take the latest shared skills and scripts from `jwh3times/skills` (#5)

## [0.2.0] - 2026-11-24

### Changed

- The Linux restore needs Python 3.10 or newer, up from 3.8. Ubuntu 22.04, Debian 12, Fedora 35 and
  later releases ship it; on an older `python3`, `restore-linux.sh` now stops with a message naming
  the version it found, before anything runs.
- CI runs the `restore_linux.py` unit tests on Python 3.10 as well as 3.15, so the floor is tested,
  not only checked for syntax.

## [0.1.1] - 2026-11-24

### Changed

- CI runs the `restore_linux.py` unit tests on Python 3.15, the newest release, instead of 3.9,
  which Dependabot no longer supports: its `uv` updates for ruff and shellcheck failed on 3.9. The
  script itself still runs on Python 3.8 and up, which ruff's `py38` target checks.

## [0.1.0] - 2026-11-24

### Added

- Every merge to `main` is now a numbered release with a GitHub Release, release notes from this
  changelog, and `hopover-<version>.zip`: the scripts, catalogs and docs without the development
  files, for running Hopover without cloning the repository.
- CI checks every pull request: the Windows scripts parse, pass PSScriptAnalyzer and Pester in both
  Windows PowerShell 5.1 and PowerShell 7, and `restore_linux.py` and `restore-linux.sh` pass
  ruff, shellcheck and their unit tests.

### Changed

- `restore_linux.py` is formatted with ruff, with no change in what it does.
