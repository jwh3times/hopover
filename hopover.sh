#!/usr/bin/env bash
# hopover.sh: Hopover on Linux, in your browser. Paste one line into a terminal, with the path of
# the Hopover folder (beside your Backup, or wherever you unpacked Hopover):
#
#   bash "/media/me/USB/Hopover/hopover.sh"
#
# It installs python3, curl and 7-Zip if they're missing, asks for your sudo password once
# (restoring installs apps, which needs it) and keeps it fresh while Hopover runs, then opens
# Hopover's page (linux/hopover_server.py). Leave the terminal open while Hopover works: closing
# it stops Hopover, and anything it is doing.
#
# Options, passed on to the page's server:
#   --port n        first port to try (default 8765; the next ten are tried after it)
#   --no-browser    don't open the page
#
# Run it as your normal user, not with sudo. Works on apt (Debian, Ubuntu, Linux Mint, Pop!_OS...),
# dnf (Fedora) and pacman (Arch, CachyOS, EndeavourOS, Manjaro) systems.
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=/dev/null  # linux/bootstrap.sh, checked on its own
. "$here/linux/bootstrap.sh"

hopover_refuse_sudo "Run Hopover as your normal user, not with sudo: it asks for your sudo password itself, once."

if [ -t 1 ]; then printf '\033]0;%s\007' "Hopover is running - close this to stop"; fi

# The sudo password, once: installing what Hopover needs and the apps a Restore puts back both
# need it. A loop keeps it fresh until Hopover ends, so a long Restore never stops to ask again.
keep_alive=""
stop_keep_alive() {
    if [ -n "$keep_alive" ]; then kill "$keep_alive" 2>/dev/null || true; fi
}
trap stop_keep_alive EXIT
if [ -n "$hopover_sudo" ]; then
    if ! command -v sudo >/dev/null 2>&1; then
        echo "There's no sudo here, so Hopover can't install apps; it restores your settings and files." >&2
    else
        echo "Hopover asks for your sudo password once: it installs what it needs, and the apps a Restore puts back."
        if sudo -v; then
            # It ends with Hopover: killed on the way out, and it checks this shell is still here.
            (while sleep 50 && kill -0 "$$" 2>/dev/null; do sudo -n -v 2>/dev/null || exit 0; done) &
            keep_alive=$!
        else
            echo "Without sudo, Hopover can't install apps; it restores your settings and files." >&2
            # Never asks again: what follows needs sudo only to install, and then fails instead.
            # shellcheck disable=SC2034  # read by linux/bootstrap.sh's hopover_install_packages
            hopover_sudo="sudo -n"
        fi
    fi
fi

hopover_need_python_and_curl
hopover_need_7zip
hopover_check_python Hopover

python3 "$here/linux/hopover_server.py" "$@"
