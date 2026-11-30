#!/usr/bin/env bash
# check-hopover-sh.sh: runs inside a throwaway container, as root, for Test-HopoverSh.ps1. It sets
# up a desktop's normal user (sudo with a password, a terminal) and has them paste the one line,
# `bash /tool/hopover.sh`, then checks what #31 asks of it:
#
#   - it installs python3, curl and 7-Zip where they're missing, and asks for the sudo password
#     once, keeping it alive while Hopover runs;
#   - the page opens with xdg-open (a stand-in here, which records the address);
#   - the page finds the Backup in Downloads, and a Restore from it installs an app with sudo
#     (git, through the distro's package manager) without asking for the password again;
#   - closing the terminal ends Hopover and its sudo keep-alive.
#
# Needs: /tool (the tool, read-only), /backup/<name>.hopover.7z holding git in its app list, and
# HOPOVER_TEST_PASSWORD, the Backup's password. Prints PASS and FAIL lines, and ends 0 only when
# every check passed.
set -u
fails=0
pass() { echo "PASS: $*"; }
fail() { echo "FAIL: $*"; fails=$((fails + 1)); }
sudo_pw="hopover-test-sudo"
user=tester
home="/home/$user"
out=/tmp/hopover.out

echo "== setting up a desktop user"
# What a desktop install has and a container may not: sudo, script (a terminal), useradd.
if command -v apt-get >/dev/null; then
    apt-get update -qq && DEBIAN_FRONTEND=noninteractive apt-get install -y -qq sudo bsdutils passwd >/dev/null
elif command -v dnf >/dev/null; then
    dnf install -y -q sudo util-linux-script shadow-utils >/dev/null 2>&1 || dnf install -y -q sudo util-linux shadow-utils >/dev/null
elif command -v pacman >/dev/null; then
    pacman -Sy --noconfirm --needed sudo util-linux >/dev/null
fi
useradd -m -s /bin/bash "$user"
echo "$user:$sudo_pw" | chpasswd
echo "$user ALL=(ALL) ALL" > "/etc/sudoers.d/$user"
chmod 440 "/etc/sudoers.d/$user"
printf '#!/bin/sh\necho "$@" >> /tmp/xdg-open.log\n' > /usr/local/bin/xdg-open
chmod 755 /usr/local/bin/xdg-open
mkdir -p "$home/Downloads"
cp /backup/*.hopover.7z "$home/Downloads/"
chown -R "$user:$user" "$home/Downloads"
before=""
for c in python3 curl git; do command -v "$c" >/dev/null || before="$before $c"; done
command -v 7z >/dev/null || command -v 7zz >/dev/null || command -v 7za >/dev/null || before="$before 7-Zip"
echo "missing before hopover.sh:${before:- nothing}"

echo "== the user pastes the one line"
# The terminal is script's; what the user types comes through a FIFO, after the prompt shows.
mkfifo /tmp/typed
chmod 666 /tmp/typed
su "$user" -c "cd ~ && script -qfec 'bash /tool/hopover.sh --port 8765' $out < /tmp/typed" &
exec 3>/tmp/typed
# sudo's prompt, "[sudo] password for tester:", or sudo-rs's (Ubuntu 25.10 on),
# "[sudo: authenticate] Password:".
prompt='\[sudo[^]]*\] [Pp]assword'
for _ in $(seq 1 120); do
    grep -qE "$prompt" "$out" 2>/dev/null && break
    sleep 1
done
printf '%s\n' "$sudo_pw" >&3

record="$home/.local/state/hopover/server.json"
for _ in $(seq 1 1200); do
    [ -s "$record" ] && break
    sleep 1
done
if [ ! -s "$record" ]; then
    fail "the page's server didn't start within 20 minutes"
    tail -40 "$out"
    exit 1
fi
pass "the page's server started"
token="$(python3 -c 'import json, sys; print(json.load(open(sys.argv[1]))["token"])' "$record")"
url="$(python3 -c 'import json, sys; print(json.load(open(sys.argv[1]))["url"])' "$record")"
for c in python3 curl; do
    if command -v "$c" >/dev/null; then pass "$c is there"; else fail "$c is missing"; fi
done
if command -v 7z >/dev/null || command -v 7zz >/dev/null || command -v 7za >/dev/null; then pass "7-Zip is there"; else fail "7-Zip is missing"; fi
if grep -qF "${url}#token=${token}" /tmp/xdg-open.log 2>/dev/null; then
    pass "xdg-open opened the page"
else
    fail "xdg-open wasn't given ${url}#token=..."
fi

api() {  # <method> <path> [json body]
    if [ $# -ge 3 ]; then
        curl -s -X "$1" -H "X-Token: $token" -H 'Content-Type: application/json' --data-binary "$3" "${url%/}$2"
    else
        curl -s -X "$1" -H "X-Token: $token" "${url%/}$2"
    fi
}
field() {  # <python expression over j> reading JSON on standard input
    python3 -c "import json, sys; j = json.load(sys.stdin); print($1)"
}

state="$(api GET /api/state)"
if [ "$(echo "$state" | field 'j["os"]')" = linux ]; then pass "/api/state says linux"; else fail "/api/state: $state"; fi
backups="$(api GET /api/backups)"
path="$(echo "$backups" | field '[b["path"] for b in j["backups"] if b["path"].startswith("'"$home"'/Downloads/")][0]' 2>/dev/null)"
if [ -n "$path" ]; then pass "found the Backup in Downloads: $path"; else fail "no Backup found in Downloads: $backups"; fi

echo "== Restore from the page"
body="$(python3 -c 'import json, os, sys; print(json.dumps({"path": sys.argv[1], "password": os.environ["HOPOVER_TEST_PASSWORD"], "steps": ["packages", "git-config"]}))' "$path")"
job="$(api POST /api/restore "$body" | field 'j["job"]["id"]')"
status=running
for _ in $(seq 1 1200); do
    events="$(api GET "/api/jobs/$job/events?since=0")"
    status="$(echo "$events" | field 'j["job"]["status"]')"
    [ "$status" != running ] && break
    sleep 1
done
if [ "$status" = finished ]; then pass "the Restore finished"; else fail "the Restore ended $status"; fi
if [ "$(echo "$events" | field '[e.get("ok") for e in j["events"] if e["type"] == "step-finished" and e.get("step") == "packages"]')" = "[True]" ]; then
    pass "the packages step finished well"
else
    fail "the packages step: $(echo "$events" | field '[e for e in j["events"] if e.get("step") == "packages" or e.get("code") == "restore-step-failed"]')"
fi
if command -v git >/dev/null; then pass "git was installed, with sudo"; else fail "git wasn't installed"; fi
if grep -q "Fixture User" "$home/.gitconfig" 2>/dev/null; then pass "the git config was restored"; else fail "no restored ~/.gitconfig"; fi
asked="$(grep -cE "$prompt" "$out")"
if [ "$asked" = 1 ]; then pass "sudo asked for the password once"; else fail "sudo asked for the password $asked times"; fi

echo "== the user closes the terminal"
# The terminal goes away: everything in it gets a hangup, as when its window closes.
pkill -HUP -u "$user" -x script || true
exec 3>&-
for _ in $(seq 1 20); do
    pgrep -u "$user" -f hopover_server.py >/dev/null || break
    sleep 1
done
if pgrep -u "$user" -f hopover_server.py >/dev/null; then fail "the server still runs"; else pass "the server ended"; fi
# The sudo keep-alive is a subshell of hopover.sh, so it has the same command line.
for _ in $(seq 1 20); do
    pgrep -u "$user" -f "bash /tool/hopover.sh" >/dev/null || break
    sleep 1
done
if pgrep -u "$user" -f "bash /tool/hopover.sh" >/dev/null; then
    fail "hopover.sh or its sudo keep-alive still runs"
    ps -o pid,ppid,pgid,stat,args -u "$user"
else
    pass "hopover.sh and its sudo keep-alive ended"
fi

echo "== $fails check(s) failed"
[ "$fails" -eq 0 ]
