# On Linux, the Ready check judges whole disks

On Windows a wiped drive is a drive letter. On Linux it is a whole physical disk, with every
partition on it, because installers there offer to erase the disk: a Backup on another partition of
the system's disk goes with it. A wrong "no" costs the user one more copy, and a wrong "go" costs
them the Backup.

The disks that hold `/`, `/usr`, `/var`, `/home` or the user's own home folder are always wiped. `/boot` and the EFI partition
don't count: in a dual boot they can sit on the Windows disk, which the reinstall may leave alone.
The user marks any other internal disk that will be wiped.

## A copy survives only where Hopover can tell it does

A copy survives on an identified disk that isn't wiped, on a known kind of network share, or in a
synced folder, where the check asks the user to confirm its upload. Anywhere else (memory, ZFS, an unknown mount)
counts as wiped. If the system's own disk can't be identified, no internal disk counts as safe.

A volume that spans several disks (LVM, RAID, btrfs) is wiped when any of them is.

## Considered options

- **Judge each partition, as on Windows**: it suits someone who keeps `/home` or a data partition
  by hand, but it passes a Backup that "Erase disk" then destroys.
- **Whole disks, with a switch to keep one partition**: the switch asks the user to predict what
  the installer will do, and a wrong answer loses the Backup.
- **Whole disks** (chosen).

## Consequences

- Someone who really does keep a partition on the system's disk gets a false "no", and needs a copy
  on another disk, a network share or in a synced folder.
- A mark is saved by the ID in the disk's partition table, or its file system's ID when it has no
  table: names such as `sda` can swap between disks after a restart. Cloned disks share an ID, so
  marking one marks both.
- The marks are an Option of their own, `linux.wipedDrives`, beside Windows' `wipedDrives` letters.
