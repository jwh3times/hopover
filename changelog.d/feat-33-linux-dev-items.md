### Added

- For contributors, `linux/export_settings.py` exports a Linux PC's developer settings for a Linux
  Back up:
  - the git config, the global gitignore and `.npmrc`
  - the npm, .NET, Go, Cargo, uv and PowerShell package lists
  - Docker's volumes, containers and images
  - VS Code's settings, snippets and extensions, from any build the Linux restore puts back or from
    Flathub
  - Claude Code's config, memory and MCP servers, with the servers' env and header values hidden
  - Codex's config and rules
  - the report of the repos under the dev root and what a fresh clone would lose

  It writes each file where the Windows export writes it, so the restore plan and both restores
  read a Linux Backup's settings as they read a Windows one's. It redacts and leak-scans the same
  way as on Windows. With `--secrets-dir` it keeps the original of every file it redacted, for an
  encrypted Backup that includes passwords and keys. Sign-in sessions are never captured.
- For contributors, `linux/extras.py` archives a Linux PC's developer extras for a Linux Back up:
  - each folder in the dev root that isn't a repo
  - the files directly in the dev root
  - the repos' gitignored local files, which only an encrypted Backup that includes passwords and
    keys keeps
  - each repo's uncommitted changes, as a patch and its new files
  - Docker's named volumes

  They are zips listed in a `manifest.json` with the fields the Windows extras write. `--list-only`
  lists each item and its size without archiving anything. Nothing on the page uses either module
  yet: the Linux page still offers Restore only.
