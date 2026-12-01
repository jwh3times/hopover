### Changed

- `CHECKLIST.md` says how to carry on after a Restore from Hopover's page: rerun a step with its
  to-do item's **I've opened it, finish it**, or **Restore** again, or from the command line give
  `Restore.ps1` the Backup with `-Backup`. Its `New-Backup.ps1` row names **Restore** on the page
  beside `Restore.ps1 -Backup <file>`.
- For contributors, `docs/agents/dependabot.md` says every Windows script that makes, checks or
  restores a Backup downloads `7zr.exe`, and `AGENTS.md` lists two more PowerShell traps: a
  function finding a variable through its callers' scopes, and PowerShell 7's
  `[Environment]::GetFolderPath` returning an empty string for a known folder that doesn't exist.
