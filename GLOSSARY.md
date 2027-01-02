# Hopover

Hopover moves one PC's apps, settings and files onto a fresh install of Windows or Linux, for anyone from a first-time user to a developer with many repos.

## Language

### The Backup

**Backup**:
What Hopover saves of a PC's apps, settings, app data, drivers and files, encrypted by default. A Backup can be one file or a set of numbered pieces that belong together. The user names it and keeps it on a drive or in the cloud.
_Avoid_: snapshot, export, archive, capsule, migration drive

**Copy**:
The same Backup saved in one more place. A Back up can save a second copy, which it tests there with the password; the Ready check tests every copy, and needs one that survives the wipe. Not the unpacked copy a restore works from, which is a Backup opened up and is removed when the user is done with it.
_Avoid_: duplicate, mirror

**Back up**:
The button on Hopover's page and the work it starts, which runs in the background until the Backup is made or the user stops it. Use two words for the action (Back up) and one for the result (Backup).
_Avoid_: backup (for the action), save

**Scan**:
Hopover looking through a PC for what a Back up would hold, and how big each item is, without archiving anything. Back up runs one, on Windows and on Linux, so the user can choose before the Backup is made; only the latest is kept.
_Avoid_: preview, dry run, survey

**Cloud backup service**:
A third-party service such as Backblaze or OneDrive that keeps copies of files online. It is not a Backup, and Hopover only checks on it.
_Avoid_: backup (without "cloud")

**Companion repo**:
An optional private git repository a developer keeps their data folder in, committing its redacted settings exports by hand to see what changed over time. Hopover never commits or pushes to it, and it is never needed to restore.
_Avoid_: data repo, private repo, data folder

**Your files**:
The user's own folders (Desktop, Documents, Pictures, Music, Videos, Downloads) as a part of a Backup. Each folder is an item, and so is each folder directly inside one. They come back into the new account's own folders, whatever its user name, and never replace a file already there.
_Avoid_: user data, personal data

**Passwords and keys**:
The secrets a user owns, such as SSH keys, Wi-Fi passwords, secret environment variables, local `.env` files and tokens in settings files. Only an encrypted Backup carries them, in a part of its own, unless the user unticks "Include passwords and keys". Sign-in sessions, credential stores and browser cookies are never among them.
_Avoid_: credentials, secrets

**Wiped drive**:
A drive the user will erase when reinstalling: on Windows a drive letter, on Linux a whole physical disk with every partition on it. The Windows drive always is one, and so is every Linux disk that holds the system or the home folders.
_Avoid_: keep drive, target drive

**Ready check**:
The go/no-go test before wiping. It says no unless a copy of the Backup will survive the wipe, every copy that survives opens with its password, and the Backup is recent; Your files are kept somewhere, in the Backup or by a cloud backup service; and every repo's work is pushed.
_Avoid_: wipe check, preflight

**Synced folder**:
A folder that comes back when the user signs in to the cloud service that keeps it online. For OneDrive and Dropbox, a **Backup** lists the folder but leaves it out unless the user ticks it, and the plan remembers that tick.

On Windows, Hopover suggests where to save a **Backup** in Proton Drive and searches there for a **Restore**. It keeps selected folders in **Your files** even when Proton Drive syncs them.

For Google Drive, only a verified, active My Drive mirror meets the [rule for local mirrors](docs/adr/0004-cloud-folder-exclusions.md). A folder listed only under Computers stays included. Hopover does not yet detect local mirrors.
_Avoid_: cloud folder, OneDrive folder

### Choosing what comes back

**Open**:
Unlocking a Backup with its password on the new PC, so the user can choose what comes back before restoring it. It restores nothing and leaves the saved Backup unchanged. One Backup is open at a time, until it is restored or the user is done with it.
_Avoid_: load, mount, import

**Group**:
A plain-language part of a Backup that the user turns on or off: Apps, Your files, Settings, Games, Developer tools. Only the groups found are shown, by the scan of the PC before a Back up or in the open Backup before a restore, and turning one off changes the plan.
_Avoid_: category, section

**Item**:
One thing within a group that can be ticked or unticked: an app, a folder, a settings file, a repo.
_Avoid_: entry, element

**Customize**:
The view that lists every item in every group, for a user who wants to choose item by item.
_Avoid_: advanced mode, plan page

**Plan**:
The user's choices about what to restore on Windows or Linux. Some choices also keep items out of the Backup. Turning off a whole step on one system keeps its items in the Backup if the other system still needs them.
_Avoid_: restore list, selection

**Step**:
One stage of a Back up or a restore, such as listing apps or cloning repos, run in a fixed order.
_Avoid_: task, phase

**To-do list**:
What a restore couldn't do by itself (signing in, apps no installer covers), kept until the user ticks each item off.
_Avoid_: manual steps, still to do by hand

**Options**:
How Hopover itself behaves on a PC (where repos go, which drives get wiped, the Linux install order), chosen on the page and carried in each Backup.
_Avoid_: settings, config

**Catalog key**:
Hopover's own name for an app, the same on every OS. A Backup lists apps by it, so a Backup made on one OS can be restored on another.
_Avoid_: app id, package id
