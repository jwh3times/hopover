### Added

- On Linux, Back up checks for space before it starts copying files. If the temporary files and
  the Backup share a drive, it checks for room for both. If space is short, it tells you how much
  you need and how much is free.

### Fixed

- On Linux, turning off **Include passwords and keys** now keeps local files ignored by Git,
  such as `.env`, out of the temporary copy as well as the finished Backup.
