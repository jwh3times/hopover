# shellcheck shell=bash
# linux/bootstrap.sh: what hopover.sh and linux/restore-linux.sh share, sourced by both (never run
# on its own): refusing to run under sudo, finding the distro's package manager, and installing
# python3, curl and 7-Zip when they're missing. Works on apt (Debian, Ubuntu, Linux Mint, Pop!_OS...),
# dnf (Fedora) and pacman (Arch, CachyOS, EndeavourOS, Manjaro) systems.

hopover_family=""
if command -v apt-get >/dev/null 2>&1; then
    hopover_family=apt
elif command -v dnf >/dev/null 2>&1; then
    hopover_family=dnf
elif command -v pacman >/dev/null 2>&1; then
    hopover_family=pacman
fi
hopover_sudo=""
if [ "$(id -u)" -ne 0 ]; then hopover_sudo="sudo"; fi
hopover_apt_updated=""

# Stops, saying $1, when this runs under sudo: what Hopover writes must belong to the user.
hopover_refuse_sudo() {
    if [ "$(id -u)" -eq 0 ] && [ -n "${SUDO_USER:-}" ]; then
        echo "$1" >&2
        exit 1
    fi
}

# Installs packages with the distro's package manager; fails when one isn't there.
hopover_install_packages() {
    case "$hopover_family" in
        apt)
            if [ -z "$hopover_apt_updated" ]; then
                $hopover_sudo apt-get update || return 1
                hopover_apt_updated=1
            fi
            $hopover_sudo env DEBIAN_FRONTEND=noninteractive apt-get install -y "$@"
            ;;
        dnf) $hopover_sudo dnf install -y "$@" ;;
        # Arch doesn't support partial upgrades, so sync and upgrade together.
        pacman) $hopover_sudo pacman -Syu --needed --noconfirm "$@" ;;
        *) return 1 ;;
    esac
}

# 7-Zip opens Backups: the 7zip package's 7z (7zz on Ubuntu 22.04 and Debian 12), or p7zip's 7za.
hopover_have_7zip() {
    command -v 7z >/dev/null 2>&1 || command -v 7zz >/dev/null 2>&1 || command -v 7za >/dev/null 2>&1
}

# Installs python3 and curl when either is missing; stops when it can't.
hopover_need_python_and_curl() {
    local missing=()
    command -v python3 >/dev/null 2>&1 || missing+=(python3)
    command -v curl >/dev/null 2>&1 || missing+=(curl)
    [ "${#missing[@]}" -eq 0 ] && return 0
    if [ -z "$hopover_family" ]; then
        echo "No apt-get, dnf or pacman found. Install python3 and curl yourself, then rerun." >&2
        exit 1
    fi
    echo "Installing ${missing[*]} first..."
    if [ "$hopover_family" = pacman ]; then
        hopover_install_packages python curl ca-certificates
    else
        hopover_install_packages python3 curl ca-certificates
    fi
}

# Installs 7-Zip when it's missing, and says so when that didn't work (restoring a Backup needs it).
hopover_need_7zip() {
    if ! hopover_have_7zip && [ -n "$hopover_family" ]; then
        echo "Installing 7-Zip, which opens Backups..."
        # The 7zip package where the release has one; p7zip where it doesn't (Fedora 41 and 42).
        case "$hopover_family" in
            apt) hopover_install_packages 7zip || hopover_install_packages p7zip-full || true ;;
            *) hopover_install_packages 7zip || hopover_install_packages p7zip || true ;;
        esac
    fi
    if ! hopover_have_7zip; then
        echo "No 7-Zip (7z, 7zz or 7za): restoring a Backup needs the distro's 7zip or p7zip package." >&2
    fi
}

# Stops when python3 is older than 3.10, which Hopover's Python needs. Checked here, in bash,
# because an older python3 may fail to parse the scripts before they could say so themselves.
hopover_check_python() {
    if ! python3 -c 'import sys; sys.exit(sys.version_info < (3, 10))' 2>/dev/null; then
        local found
        found="$(python3 -c 'import platform; print(platform.python_version())' 2>/dev/null || echo unknown)"
        echo "$1 needs Python 3.10 or newer; this system's python3 is ${found}." >&2
        echo "Upgrade the distro, or install a newer python3, then rerun." >&2
        exit 1
    fi
}
