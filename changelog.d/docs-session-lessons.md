### Changed

- For contributors, `docs/agents/merging.md` warns that CodeQL judges test data by its key's name.
  A test fixture that reads a value out of a `Secret*`, `password` or `token` key and writes it to
  a file raises a clear-text storage alert that blocks the merge, so build fixture JSON from
  literals instead.
- For contributors, `docs/agents/test-proof.md` says how to run the Linux restore's Linux-only unit
  tests (file modes, a bash read-back) on Windows, in a Docker container.
