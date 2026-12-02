### Changed

- `README.md`'s **hopover.sh** section says Hopover's page on Linux has **Restore** only, with no
  restore plan view, so a Restore follows the plan the Backup carries. Before, it named work
  planned for a later version. Its **Check I'm ready** bullet says what a drive switch judges
  again: the Options and how long ago the Backup was made. Anything the check saw on the PC, such
  as a repo you've just pushed or an installer USB you've just plugged in, needs **Check** again.
- For contributors:
  - `docs/agents/open-pr.md`'s fast checks run Pester when a branch changes `catalog/`,
    `tests/api-cases.json` or `ui/`, and the Linux unit tests when it changes `catalog/`. A
    branch that changed only those used to skip the tests that read them.
  - `AGENTS.md` names `tests\api-cases.json` and `tests\fixtures\`, and says only `test_api.py`'s
    server tests skip off Linux.
  - `docs/agents/test-proof.md` says to set `USER` when proving the Linux tests in a container run
    as a user with no passwd entry. Without it the restore cases fail as if the code were wrong.
  - `docs/agents/docs.md` says to update `CHECKLIST.md` when what a restore asks of the user
    changes.
