### Added

- A Restore on Hopover's page carries on after a restart. When a step needs Windows to restart
  before the rest can work (a driver or a Windows feature that finishes installing then, or an
  installer that exits with 3010), the Restore stops after it and waits. The page says so, with
  **Restart now…** (it restarts only once you confirm) and **Stop this restore…**. As you sign in
  again, Hopover opens by itself and carries on from the next step, from the unpacked copy, with no
  password to type, keeping the to-do list so far. If it doesn't, **Carry on now** on the start
  page does.
- To-do items that wait on an app being opened once (Windows Terminal, Docker Desktop, and the app
  data of Stream Deck, SimHub, games and the like), or on dev tools being installed, have
  **I've opened it, finish it**. It runs just that step again, in the same pass, and ticks the item
  only when the step finished well.
- `Restore.ps1` stops after a step that needs Windows to restart and says so. `-After <step>`
  carries on after that step.

### Changed

- No message asks you to type `-Steps` (or `--steps` on Linux) any more. A step that waits on
  something says to restore again, or has a button on the page that runs it again.
- While a Restore waits for a restart, starting another Restore, **I'm done** and finishing a to-do
  item are refused, so the copy it carries on from stays.
