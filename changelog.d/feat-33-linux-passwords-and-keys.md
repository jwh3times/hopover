### Added

- For contributors, `linux/export_settings.py` now captures the secret environment variables a
  Linux PC sets for the user: the ones its environment.d files, shell startup files (`~/.profile`,
  `~/.bashrc`, `~/.zshrc` and the like) and a Hopover restore's own `secret-env.sh` export. It reads
  each line as the shell does, so a variable a function only sets locally, or one set for a single
  command, is left out. It names them where the Windows export names the user's secret variables,
  and keeps their values only in the passwords and keys part of an encrypted Backup, where the
  Linux restore sets them again. A copied file that still holds one of the values is taken out of
  the export, as on Windows.
- For contributors, `linux/extras.py` can add the `~/.ssh` folder as the `app-ssh` item
  (`--include app-ssh`), for an encrypted Backup that includes passwords and keys only, as a
  Windows Back up does. Any other Backup leaves it out, and the Linux restore puts the keys back
  readable by the user alone.
