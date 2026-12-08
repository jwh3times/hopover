### Fixed

- The settings export no longer prints a red `Cannot bind argument to parameter 'LiteralPath'`
  error when your user account has no Startup folder, as on a fresh or trimmed profile. The export
  already carried on and its startup apps list was right; now it skips the missing folder quietly,
  in Windows PowerShell 5.1 and PowerShell 7.
- For contributors, `AGENTS.md`'s note on `[Environment]::GetFolderPath` says that 5.1 also returns
  an empty string for some missing known folders, such as `Startup`. It used to say only
  PowerShell 7 does.
