### Fixed

- On Windows, **Check I'm ready** now stops if it can't read a surviving copy's `hopover.json` or the copy needs a newer Hopover, even when 7-Zip can open the archive.
- On Windows and Linux, **Check I'm ready** now stops if the Backup's creation date is missing, unreadable or more than five minutes ahead of this PC's clock.
