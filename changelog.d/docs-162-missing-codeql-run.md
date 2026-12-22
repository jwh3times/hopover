### Added

- For contributors, `docs/agents/merging.md` says how to tell a CodeQL run that never started from a
  pending scan, a failed one and an alert, and how to start it: catch the branch up when it's
  behind `main`, or else ask before pushing an empty commit. It says when to stop, too (#162).

### Fixed

- For contributors, `docs/agents/merging.md` no longer says that re-running a failed `tag` job always
  helps: once the job has pushed its tags, a re-run doesn't create a missing GitHub Release.
