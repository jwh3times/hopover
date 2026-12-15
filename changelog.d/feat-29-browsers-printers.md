### Added

- Every Backup carries each Chrome, Edge and Firefox profile's bookmarks and the list of its
  extensions, never its history, passwords, cookies or sign-ins. Customize lists each profile under
  Settings, with its counts, and for Firefox the date of the bookmark backup it takes (Firefox
  backs its bookmarks up once a day).
- A restore puts the old PC's main Chrome or Edge bookmarks into a browser that has none yet. Every
  profile's bookmarks and extension list are also saved in `Documents\Bookmarks from your old PC`,
  as a bookmarks file any browser imports and a page linking each extension to its store. A file
  already there is kept.
- The to-do list gains the bookmarks to import, the extensions to install again, turning on each
  browser's sync, and each printer to set up again (with its driver and port). The settings export
  writes the printers as `windows\printers.json`, leaving out the ones Windows makes itself, and
  Customize lists them so you can untick any. Printers are never installed for you.
- The Linux restore does the same for the Linux builds of Chrome and Edge, and puts Firefox's
  files and the printers on the to-do list.
