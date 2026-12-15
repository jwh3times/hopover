# Releases

## Scheme

stamp-on-tag — `.github/workflows/release.yml` tags every merge to `main`
`v<major>.<minor>.<build>` with a GitHub Release, and attaches `hopover-<version>.zip`, the tool
as `git archive` exports it with the pinned `7zr.exe` added at `lib/7zr.exe`
(`.github/build-release-zip.sh`, which builds and checks each tag's zip before any tag is pushed).
Each branch's entries live in its own `changelog.d/<branch-slug>.md`
fragment; the workflow stamps them into the merge's dated section and tags the merge commit
(`changelog.d/README.md`; [ADR 0001](../adr/0001-stamp-changelog-on-tag.md)). `Unreleased` stays
an empty placeholder.

## Skipped tags

none

- **Ignore:** `v0.0.0`

## Version file

`VERSION` — the bare `<major>.<minor>.<build>` release line. It starts at `0.1.0`; `v0.0.0`, on the
last commit before the scheme, was the baseline the first stamp counted from. It has no Release and
no changelog section, so `Skipped tags` lists it under **Ignore**.

## Ask before bumping

when ambiguous
