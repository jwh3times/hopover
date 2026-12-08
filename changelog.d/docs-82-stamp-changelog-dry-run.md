### Fixed

- For contributors, `AGENTS.md` says `node scripts/stamp-changelog.mjs --dry-run` shows the
  sections the release workflow would stamp only on `main`, and `docs/agents/merging.md` says how
  a branch's dry run differs from the merge and how to preview a branch's release exactly. It used
  to say the dry run shows those sections anywhere, but on a branch its versions run ahead of the
  one the merge mints.
