#!/usr/bin/env bash
# The release zip, hopover-<version>.zip: the tool as `git archive` exports it (.gitattributes'
# export-ignore leaves out the development and agent files), with the pinned 7zr.exe added at
# lib/7zr.exe, beside its licence notice (lib/7zr-license.txt), so a PC with no network yet can
# open a Backup. The release workflow runs it, and CI builds and checks a zip on every pull request.
#
#   build-release-zip.sh fetch <dir>                        download the 7zr.exe lib/7zip.json pins
#                                                           into <dir> and check its SHA-256
#   build-release-zip.sh zip <ref> <version> <out> <7zr>    write the zip of <ref> to <out>, adding
#                                                           <7zr> only if it matches <ref>'s pin
#   build-release-zip.sh check <zip> <version>              check what the zip holds
#
# HOPOVER_7ZIP_PIN names another pin file for `fetch` (CI uses it to check a mismatch is refused),
# and PYTHON the Python `check` runs (python3 by default). Run it from the repository's root.
set -euo pipefail

die() {
  echo "build-release-zip: $*" >&2
  exit 1
}

# A field of a pin file's JSON, which keeps each one on a line of its own.
pin_field() {
  sed -n "s/^ *\"$1\": *\"\([^\"]*\)\".*/\1/p" <<<"$2"
}

sha256() {
  sha256sum "$1" | cut -d' ' -f1
}

fetch() {
  local dir=$1 pin url want got
  pin=$(cat "${HOPOVER_7ZIP_PIN:-lib/7zip.json}")
  url=$(pin_field url "$pin")
  want=$(pin_field sha256 "$pin")
  [ -n "$url" ] && [ -n "$want" ] || die "no url or sha256 in the pin"
  mkdir -p "$dir"
  rm -f "$dir/7zr.exe"
  curl -fsSL --retry 3 -o "$dir/7zr.exe.download" "$url"
  got=$(sha256 "$dir/7zr.exe.download")
  if [ "$got" != "$want" ]; then
    rm -f "$dir/7zr.exe.download"
    die "refused $url: its SHA-256 is $got, not the pinned $want"
  fi
  mv "$dir/7zr.exe.download" "$dir/7zr.exe"
  echo "7zr.exe from $url matches the pin ($want)."
}

build() {
  local ref=$1 version=$2 out=$3 exe=$4 pin want got
  pin=$(git show "$ref:lib/7zip.json") || die "no lib/7zip.json in $ref"
  want=$(pin_field sha256 "$pin")
  [ -n "$want" ] || die "no sha256 in $ref's lib/7zip.json"
  got=$(sha256 "$exe")
  [ "$got" = "$want" ] || die "$exe's SHA-256 is $got, not $ref's pinned $want"
  rm -f "$out"
  # --add-file takes the --prefix before it; the tracked files take the last one.
  git archive --format=zip --output="$out" \
    --prefix="hopover-$version/lib/" --add-file="$exe" \
    --prefix="hopover-$version/" "$ref"
  echo "Wrote $out."
}

check() {
  local zip=$1 version=$2
  "${PYTHON:-python3}" - "$zip" "hopover-$version/" <<'PY'
import sys
import zipfile

zip_path, top = sys.argv[1], sys.argv[2]
names = zipfile.ZipFile(zip_path).namelist()
problems = []
for want in ("lib/7zr.exe", "lib/7zr-license.txt", "lib/7zip.json", "lib/Backup.ps1", "Hopover.cmd", "hopover.sh"):
    if top + want not in names:
        problems.append("missing " + top + want)
left_out = (".agents/", ".claude/", ".github/", "docs/", "tests/", "linux/tests/", "scripts/", "site/",
            "changelog.d/", "AGENTS.md", "CLAUDE.md", ".gitattributes", ".gitignore")
for name in names:
    if not name.startswith(top):
        problems.append("outside " + top + ": " + name)
    elif name[len(top):].startswith(left_out):
        problems.append("should be left out: " + name)
for problem in problems:
    print(problem, file=sys.stderr)
if problems:
    sys.exit(1)
print(f"{zip_path}: {len(names)} entries under {top}, 7zr.exe and its notice in lib/, no development files.")
PY
}

case "${1:-}" in
  fetch) [ $# -eq 2 ] || die "usage: fetch <dir>"; fetch "$2" ;;
  zip) [ $# -eq 5 ] || die "usage: zip <ref> <version> <out> <7zr.exe>"; build "$2" "$3" "$4" "$5" ;;
  check) [ $# -eq 3 ] || die "usage: check <zip> <version>"; check "$2" "$3" ;;
  *) die "usage: fetch <dir> | zip <ref> <version> <out> <7zr.exe> | check <zip> <version>" ;;
esac
