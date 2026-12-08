### Added

- For contributors, `linux/apps.py` finds the apps on a Linux PC by the launchers its menu shows,
  for a Linux Back up to list: Flatpaks, snaps, AppImages, and the distro package that owns each
  launcher (asked of dpkg, rpm or pacman), so a library or a runtime is never listed as an app.
  Each app gets its catalog key from `catalog/linux-packages.json` when the catalog knows it,
  found by how the catalog installs it or by its name, so an app from a vendor's `.deb`, a snap or
  a renamed AppImage is known too; one the catalog doesn't know is listed by its package, Flathub
  id, snap, AppImage or launcher. `python3 linux/apps.py` prints the list. Nothing on the page uses
  it yet: the Linux page still offers Restore only.
