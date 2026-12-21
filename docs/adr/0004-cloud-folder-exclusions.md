# Leave files out only when the user can recover them

A smaller Backup saves space, but a mistaken exclusion can cost someone their only copy when
they wipe the PC. A cloud service can keep a folder online without putting it back when the
user signs in. Even an active mirror can have uploads pending.

## Google Drive on Windows

Only a verified, active My Drive mirror qualifies for automatic exclusion. A folder listed
under Computers alone stays included because retrieving it can take a separate step. An old
mirror can remain on disk [after a switch to streaming](https://support.google.com/drive/answer/13401938?hl=en).
A folder name or a remembered path alone cannot establish that Drive still syncs it.

- Leave a folder out automatically only if the user can tick it in the plan. Keep deeper
  folders with their selected parent. Honour explicit choices.
- A Back up must never add an automatic exclusion after the user reviews the scan. If the
  mirror becomes uncertain, paused, disconnected or stale, include the affected files and
  check space again before staging.
- The Ready check must account for every folder left out because of a mirror, even when the
  Backup holds other items from Your files. If upload completion is unknown, ask the user to
  confirm it afresh for each check. Reopening that check keeps the answer. A known upload
  failure blocks readiness until it is resolved or a new Backup includes the affected files.

This decision covers local Google Drive mirrors. Existing streaming, OneDrive and Dropbox
behaviour stays unchanged. Apply the same review to other providers in separate work.

## What the Ready check can rely on

The PC's current settings cannot tell us why an earlier Backup left a folder out. Record
automatic exclusions in an optional field in `hopover.json`, with each folder's logical
name, service and reason. Keep account identifiers and absolute paths out of that field.
Keep the existing checks for older Backups that lack it.

The same path can belong to a different account later. Keep a minimal association between
the Backup's identity and the original mirror account on the source PC. If the mirror is
missing, disconnected or cannot be matched to that account, block readiness until the user
can verify the original mirror or make a new Backup containing the files.

On the command line, a failed check takes precedence (exit 1). Otherwise, a pending mirror
confirmation returns 2 and a pass returns 0. Other confirmations keep their existing
behaviour. The page's job can finish and show the user what remains to confirm.

## Evidence before release

Use bounded, local, read-only lookups that work in Windows PowerShell 5.1 without an extra
installation. Never walk a folder's contents to discover a mirror. Evaluate each account
independently and deduplicate paths. A timeout or an unknown metadata layout leaves the
affected mirror unrecognised.

Verify the detection rule on a real installation and keep sanitised or synthetic fixtures
for default and custom locations, multiple accounts, My Drive alongside Computers, switching
to streaming, paused or disconnected syncing, signed-out accounts and stale, unreadable or
unrecognised metadata. Document any case the evidence cannot distinguish.

A verified mirror location can support save suggestions and Restore search even when upload
health is unknown. Location alone cannot establish that a copy will survive a wipe.

Keep automatic exclusions disabled until detection is verified and capture, the Backup
record and both Ready check interfaces enforce these safeguards.
