#!/usr/bin/env bash
# From the checkout, run bash linux/tests/check-linux-source.sh with Docker Desktop or Docker Engine.
set -euo pipefail
if [[ ${1:-} == --inside ]]; then
    # shellcheck source=linux/bootstrap.sh
    source /tool/linux/bootstrap.sh
    hopover_need_python_and_curl
    hopover_check_python Hopover
    hopover_need_7zip
    python3 /tool/linux/tests/linux_source.py "$2"
    exit
fi

cd "$(dirname "$0")/../.."
export MSYS_NO_PATHCONV=1
host_path() {
    if command -v cygpath >/dev/null; then cygpath -w "$1"; else printf '%s' "$1"; fi
}
scratch=$(mktemp -d)
trap 'rm -f "$scratch/Ubuntu.hopover.7z"; rmdir "$scratch"' EXIT
for system in ubuntu fedora archlinux; do
    mode=ro
    if [[ $system == ubuntu ]]; then mode=rw; fi
    docker run --rm -v "$(host_path "$PWD/linux"):/tool/linux:ro" \
        -v "$(host_path "$PWD/catalog"):/tool/catalog:ro" \
        -v "$(host_path "$scratch"):/fixture:$mode" \
        "$system:latest" bash /tool/linux/tests/check-linux-source.sh --inside "$system"
done
