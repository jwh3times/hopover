### Fixed

- On drives where `Laptop` and `laptop` are the same name, Back up now spots a split Backup
  with that name in either the save folder or the second copy's folder before it starts.
  You can choose another name without waiting for 7-Zip to fail.
- On Windows, a failed or stopped Back up now leaves other Backups alone even when their
  names start with the same text.
