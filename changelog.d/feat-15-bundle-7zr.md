### Added

- The release zip now carries the 7-Zip Hopover uses (`lib\7zr.exe`), with its licence notice
  beside it, so a fresh PC with no network yet can still open a Backup. Hopover runs it only when
  it matches the pinned version and checksum; a copy that doesn't is refused, and Hopover
  downloads its own instead, as a copy cloned from git always has.

### Changed

- Each release's zip is built and checked before its version is tagged: a 7-Zip download that
  doesn't match the pin, or a zip missing it, stops the release with nothing published.
