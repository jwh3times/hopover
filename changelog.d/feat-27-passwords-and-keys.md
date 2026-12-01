### Added

- An encrypted Backup carries your passwords and keys, so the restore can put them back: the values
  of secret environment variables, the original of every settings file the export hides a token or
  password in (an `.npmrc` login, a password in a git URL), local `.env` files and the `.ssh`
  folder. The Back up form's **Include passwords and keys** box is ticked by default; untick it, or
  run `New-Backup.ps1 -NoPasswordsAndKeys`, to leave them out.
- The Windows restore puts those settings files back whole, restores `.npmrc` and sets the secret
  environment variables, printing their names but never their values. The npm login and secrets
  to-do items then list only what is still missing, and the restore plan lists the variables the
  Backup keeps, without their values.
- The Linux restore uses the same originals for the files it copies, restores `.npmrc`, and puts
  `~/.ssh` back, readable only by you, without overwriting a key that is already there.

### Security

- An unencrypted Backup, or one made with **Include passwords and keys** unticked, holds none of
  them, whatever was captured. Sign-in sessions, credential stores and browser cookies are never
  captured in any Backup, so a stolen Backup can't sign anyone in. The settings the export writes
  to a data folder, the companion repository or a Backup's `data` folder stay redacted as before.
