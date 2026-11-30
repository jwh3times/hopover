### Changed

- For contributors, `docs/agents/test-proof.md` says how to run a data-driven Pester test on its
  own: an `It` with `-ForEach` data is selected by the `It` line as written, with its `<…>`
  placeholders, such as `The icon set.has <name> at <size> px`. A case's filled-in name selects no
  test, so a run meant to go red runs nothing.
