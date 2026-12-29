#!/usr/bin/env bash
# restore-linux.sh: set up a Linux install from a Windows or Linux PC's Backup (or the exports in a data
# folder). Makes sure python3 and curl exist, and 7-Zip for a Backup, then runs restore_linux.py.
#
#   linux/restore-linux.sh --backup "/media/me/USB/Laptop 2026-11-27.hopover.7z" --dry-run
#                                           # open the Backup and show what would happen
#   linux/restore-linux.sh --backup <file>  # do it (asks for the password, and for sudo when needed)
#   linux/restore-linux.sh --list           # list the steps
#   linux/restore-linux.sh --help           # all options
#
# The password is asked for once, or read from standard input when a program pipes it in.
# Run it as your normal user, not with sudo. Works on apt (Debian, Ubuntu, Linux Mint, Pop!_OS...),
# dnf (Fedora) and pacman (Arch, CachyOS, EndeavourOS, Manjaro) systems. Note: if python3 or curl
# is missing, or 7-Zip when --backup is given, this installs it first, even with --dry-run. It stops
# if python3 is older than 3.10. hopover.sh, beside the linux folder, does the same for the page.
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=/dev/null  # linux/bootstrap.sh, checked on its own
. "$here/bootstrap.sh"

hopover_refuse_sudo "Run this as your normal user (not with sudo); it asks for sudo when it needs it."
hopover_need_python_and_curl

# Only a restore from a Backup needs 7-Zip, so --list, --help and a data folder never install it
# (on Arch an install upgrades the whole system).
from_backup=""
for a in "$@"; do
    case "$a" in --backup|--backup=*) from_backup=1 ;; esac
done
if [ -n "$from_backup" ]; then hopover_need_7zip; fi

hopover_check_python restore_linux.py

exec python3 "$here/restore_linux.py" "$@"
