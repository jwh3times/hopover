### Fixed

- For contributors, `AGENTS.md` and `docs/agents/merging.md` say what
  `node scripts/stamp-changelog.mjs --dry-run` shows on a branch. It is exact only on `main`: on a
  branch it reads only committed fragments and counts each of the branch's commits as a merge of
  its own, so its version numbers run ahead of what the merge mints. `docs/agents/merging.md` gives
  a preview that is exact, from a scratch merge of the branch into `main`.
