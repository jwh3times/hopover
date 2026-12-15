### Added

- A Back up on Windows now carries **Your files**: Desktop, Documents, Pictures, Music, Videos
  and Downloads, each folder an item of its own, and each folder directly inside one an item
  **Customize…** can untick. A folder OneDrive or Dropbox syncs is listed but left out, since it
  comes back when you sign in, unless you tick it in **Customize…**, and the plan remembers that
  tick. Your dev folder is left out wherever it sits, since the repos and dev folders steps bring
  it back. File names in any language are kept.
- A new **your-files** restore step puts them into the new account's own folders, whatever its
  user name: its Known Folders on Windows, its XDG folders (`Documents`, or `Dokumente` and the
  like) on Linux. It never replaces a file already there, and says how many it kept. Turning
  **Your files** off leaves them out of the Back up and the restore.
- A Backup that holds any of these folders passes the **Check I'm ready** line for Your files.
