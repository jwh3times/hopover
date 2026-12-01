### Added

- The Linux restore sets the secret user environment variables an encrypted Backup with passwords
  and keys holds. It puts them in `~/.config/hopover/secret-env.sh`, which only you can read, and
  `~/.profile` reads that file. It prints their names, never their values. The secret variables the
  Backup doesn't hold go on the to-do list, as on Windows. The new `env-user` step is in the
  Settings group.
- An encrypted Backup with passwords and keys keeps your Claude Code MCP servers' env and header
  values. Both restores add each server with them, and print how many values a server has, never
  what they are.
- Both restores also add MCP servers that run a command, not just those with a URL. On Linux, a
  server Windows started through `cmd /c` runs its command directly.
- An MCP server a restore can't add goes on the to-do list by name. That covers a Backup without
  its values, a command written for Windows on Linux, and a value Windows' command prompt would
  change.

### Changed

- The restore plan lists an MCP server with passwords and keys as one to restore when the Backup
  keeps them, rather than as one to add by hand.
