# Can Hopover recognise a Google Drive mirror on Windows?

[Issue 146](https://github.com/jwh3times/hopover/issues/146) follows
[the mirror spec](https://github.com/jwh3times/hopover/issues/110) and
[ADR 0004](../adr/0004-cloud-folder-exclusions.md). **No positive detection rule is
validated here.** Keep unsupported folders included and automatic exclusions disabled.

| Decision | Evidence needed | Scope today |
| --- | --- | --- |
| Suggest and search | Current My Drive mirror for a connected account, resolved to a local directory. Upload status may be unknown. | No new automatic locations. Preserve [streamed volumes](../../lib/Probe.ps1) and [Restore search](../../lib/Backup.ps1). |
| Leave files out | Also prove active syncing and stable ownership at scan and capture. Apply the selection and release conditions in ADR 0004. | No automatic omission. |
| Survive a wipe | Verify each relied-on upload and the original account. Evaluate the Backup copy separately from omitted files. | A local path on a disk being wiped proves no surviving copy. |

## What the client can tell a person

- In each account's Preferences, compare **Folders from Drive** and the selected
  [My Drive syncing option](https://support.google.com/drive/answer/13401938?hl=en)
  with **Folders from your computer**. The latter also use
  [mirroring](https://support.google.com/drive/answer/16631477?hl=en). A generic
  mirror flag cannot separate Computers from My Drive. After a switch to streaming
  the old local folder stops syncing and can remain on disk.
- Windows can [stream into a folder or a drive letter](https://support.google.com/drive/answer/13470231?hl=en).
  Neither a directory nor a familiar name identifies a mirror. Google's
  [configuration reference](https://knowledge.workspace.google.com/admin/drive/advanced-drive-for-desktop-configuration)
  documents host and user Software\Google\DriveFS settings and machine policy under
  Software\Policies\Google\DriveFS. DefaultMountPoint controls mounting.
  DisableMirroredMyDrive and DisableMirroredFolders restrict separate features.
  Permission to mirror says nothing about an account's choice.
- [Drive supports up to four accounts](https://support.google.com/drive/answer/10838124?hl=en)
  and shows sync activity and notifications. A running process cannot establish
  which account is connected. [Pausing stops sync](https://support.google.com/drive/answer/13470231?hl=en)
  and [unsynced changes can remain local](https://support.google.com/drive/answer/16631477?hl=en).
  Before wiping, check the original account, sync activity and errors, then verify
  the current files and every relied-on Backup part in that account online.
  This is a user check. The probe must work offline.

These sources give no supported local mapping from a connected account through
current mode to a particular mirror root, pause state or completed upload. Treat
any private registry values, database fields or numeric codes as hypotheses for
one client build. No layout is approved. Never infer ownership from a Windows
user, path, folder timestamp or account slot.

## Local observations on 2026-12-20

Source for this section is a read-only inspection of one running Drive for desktop
135.0.1.0 installation on Windows build 26300. Windows PowerShell 5.1 and
PowerShell 7.7.1 both queried the same schema through the installed Windows
SQLite library (file version 3.53.4). No Drive settings were changed. The client
mode was not independently confirmed. This is an inconclusive case, not a
known streaming or mirroring sample.

| Evidence checked | Observation | Limit |
| --- | --- | --- |
| Current user's DriveFS registry key | PerAccountPreferences was a string value containing a JSON object with a per_account_preferences array. CurrentAccountToken matched a numeric profile directory name in a local equality check. | No proof of connection, stable ownership or mode. Never export those values. |
| DriveFS root_preference_sqlite.db | The roots table exposed is_my_drive, account_token, state, sync_type, destination, media_id, root_path and last_seen_absolute_path. The main file snapshot held zero rows. | A nonempty write-ahead log was present. The snapshot may omit committed changes. |
| Per-profile mirror_sqlite.db | root_config exposed is_my_drive, root_state, root_id, local_stable_id and item_id. mirror_item exposed is_root, volume and local_filename. Zero configuration rows and zero items with is_root equal to 1 were observed. | Database presence alone cannot select a folder. No join, state code or volume encoding was demonstrated. |

To reproduce this **schema check only**, open the two main files for shared
read access, skipping files over 16 MiB. Use private in-memory buffers and
apply the [SQLite deserialisation instructions](https://www.sqlite.org/c3ref/deserialize.html)
for WAL headers to the buffers only. Use SQLITE_DESERIALIZE_READONLY, disable
trusted schema and keep temporary storage in memory. Inspect table and column
names and count the rows described above. Do not print row contents, open the
live files through SQLite or save snapshots. The check did not replay the
[write-ahead log](https://www.sqlite.org/wal.html#how_wal_works) or establish
a consistent view across files. The research size cap is separate from the
proposed runtime budget below.

For this observation the fixture expectation is an empty googleDriveMirrors
array. The decisive missing comparison is a confirmed active My Drive mirror
alongside a Computers folder, followed by the same location after switching
modes. Test whether the two is_my_drive fields distinguish those cases and
whether stale rows survive. Until then, neither field is a detection rule.

## Confirmed streaming observation on 2026-12-28

On a consented Windows build 26300 installation with Drive 135.0.1.0
running, both shells saw the per-account preference value and one numeric
profile with a mirror database. The user independently confirmed that
My Drive was set to **Stream files** in Preferences for this observation.
The check read no synced files, account values or folder names inside a mirror.

| Shell | Roots / marked My Drive | Configurations / marked My Drive | Root items | Elapsed |
| --- | --- | --- | --- | --- |
| Windows PowerShell 5.1 | 0 / 0 | 0 / 0 | 0 | 236 ms |
| PowerShell 7.7.1 | 0 / 0 | 0 / 0 | 0 | 206 ms |

The same in-memory method counted rows in `roots` and `root_config`,
then rows where `is_my_drive = 1` in each and `is_root = 1` in
`mirror_item`. The check considered at most 64 immediate metadata
directories and four numeric profiles. It skipped redirected database
files and applied the 16 MiB cap per file. Times exclude shell startup
and compilation. These single samples do not establish probe deadlines.

The zero counts are consistent with streaming. They cannot identify the
mode on their own. The roots database again had a nonempty write-ahead
log, so the main file snapshot can miss current changes.
The observations cannot establish account continuity or distinguish an
active mirror from a Computers folder, a paused client or an abandoned root.

## What stock Windows can resolve

[Windows PowerShell 5.1](https://learn.microsoft.com/en-us/powershell/module/microsoft.powershell.utility/add-type?view=powershell-5.1)
and [PowerShell 7](https://learn.microsoft.com/en-us/powershell/module/microsoft.powershell.utility/add-type?view=powershell-7.5)
can call native APIs through Add-Type. The following is a proposed lookup,
conditional on first validating the meaning of the client's volume and path fields.

1. Accept only an unambiguous local volume identity and relative components
   confined to that volume. Never reinterpret an opaque Drive ID as a Windows GUID.
   For a known volume GUID, [GetVolumePathNamesForVolumeNameW](https://learn.microsoft.com/en-us/windows/win32/api/fileapi/nf-fileapi-getvolumepathnamesforvolumenamew)
   gives letters and mounted directories. Avoid a machine-wide storage query in
   the [quick probe](../../lib/Probe.ps1).
2. Reject network paths, traversal and unverified redirections before following
   components. Open only existing directories with [CreateFileW](https://learn.microsoft.com/en-us/windows/win32/api/fileapi/nf-fileapi-createfilew)
   (zero access, OPEN_EXISTING, FILE_FLAG_BACKUP_SEMANTICS). Compare the
   [resolved GUID path](https://learn.microsoft.com/en-us/windows/win32/api/fileapi/nf-fileapi-getfinalpathnamebyhandlew)
   to the expected volume and root. Collapse proven aliases while retaining
   ownership evidence. Reject unavailable, ambiguous or changed bindings.
   Do not enumerate children.

Windows 10 supplies [winsqlite3.dll](https://learn.microsoft.com/en-us/dotnet/standard/data/sqlite/custom-versions).
That alone cannot justify reading live Drive databases. Even a read-only
[WAL open can create side files](https://www.sqlite.org/wal.html#read_only_databases)
and [immutable disables change detection](https://www.sqlite.org/uri.html#uriimmutable).
Skip live databases without a proven consistent, bounded, write-free reader.
Never copy profiles, collect credentials or install a provider.

## Proposed Windows probe contract

The [shared test cases](../../tests/fixtures/google-drive-mirrors.json) extend the
[probe fixture](../../lib/Probe.ps1) with one optional local
**googleDriveMirrors** array shared by quick and full consumers. Absent means no
evidence. Keep it separate from syncedFolders, which [Ready](../../lib/Ready.ps1)
already uses. Example synthetic rows at the probe boundary follow.

~~~json
{
  "googleDriveMirrors": [
    {"path":"<root>","ownerKey":"A","kind":"my-drive","state":"active","locationVerified":true,"eligible":true,"upload":"unknown","reason":null},
    {"path":null,"ownerKey":"B","kind":"unknown","state":"unknown","locationVerified":false,"eligible":false,"upload":"unknown","reason":"timeout"}
  ]
}
~~~

Use a scratch directory for the placeholder. These are expected results for
consumer tests, never proof that a live reader can produce a positive row.

Each `cases[].probe` is a complete input for the quick save-place lookup.
For the full check, add the same `googleDriveMirrors` array to a scratch PC
with drives, repos and copies. Replace each distinct bracketed path with a
separate scratch directory, using the same directory wherever that label
repeats within a case. The aliases case represents the result *after* resolving
two aliases to one directory. The conflicting owners case keeps both rows
for diagnosis. Owner letters are synthetic and local to one case.

The observed **Stream files** case has an empty `googleDriveMirrors` array.
The December 20 snapshot gave the same result, but its mode remains unknown.
The separate **Streaming alone** case uses a synthetic stream path and
account label. The local check established neither. Every positive mirror
row still needs comparison with a confirmed active mirror.
Neither probe currently adds these rows to `syncedFolders`. Even a synthetic
row with `eligible` set must leave capture unchanged.

- **locationVerified** requires a current account-to-root binding, kind my-drive,
  resolved path and connected state (active or demonstrably paused). Other kinds
  are computers, stream and unknown. Suggest and search Hopover Backups directly
  under each verified root once. Keep ambiguous owners ineligible.
- **ownerKey** is a nullable opaque, stable account reference confined to the
  source PC. **eligible** describes evidence only. Require verified location,
  unique known owner, active state and no known failure. Unknown upload alone
  leaves eligibility unchanged. Never use eligibility as the release switch.
- **upload** is unknown, complete or failed for the specific scope checked.
  Never extrapolate root health to a file. Without scope-specific proof return
  unknown. **reason** records a bounded diagnostic code without personal values.
  Disconnected, signed-out, stale and unknown states invalidate the location.
- Per [ADR 0004](../adr/0004-cloud-folder-exclusions.md), recheck at capture,
  restore uncertain items and recheck space. Keep only the association of Backup
  identity and omitted logical folder to ownerKey locally. Keep account keys
  out of the UI and logs, and keys and absolute paths out of the exclusion
  record. Missing or changed owner or known failure
  blocks Ready. Where only completion is unknown, require fresh confirmation
  per check, retained when reopening that check.

Proposed starting limits, unmeasured. Bound account discovery and run up to
four independent workers concurrently. Give quick lookup 250 ms per account
and 500 ms overall, full lookup 2 s per account and 3 s overall, including
startup. Cap metadata at 64 KiB per account and path depth at 64 components.
Use a parent deadline and terminate stalled workers without waiting on I/O.
Keep completed results. Unknown layouts, excess input, locks and timeouts
yield a negative row for the affected account. Global discovery failure returns
no mirrors. Quick may omit evidence but may never weaken verification.

## Reproducing the comparison

| Compare in both shells | Record without personal values | What would invalidate the claim |
| --- | --- | --- |
| Client mode and each account's resolved local root | Fixture label, version, quick and full elapsed times, location result | A Computers folder, streamed location or old path matches |
| Same account after a restart, then a different owner of the same path | Whether the local owner comparison agrees each time | A different account compares equal or a reconnect cannot be distinguished |
| Pause, disconnect, failed upload and missing volume | Location, eligibility, upload state and reason for each account | A stale result remains eligible or an unrelated account disappears |
| Quick and full lookups with locked or unrecognised metadata | Per-account outcomes and total time | A timeout promotes a location or the caller waits past its deadline |

Record unobserved configurations as unverified. A match on one build applies
only to that build. No live reads are needed to use the shared cases.

On a consented test installation record Windows, Drive and shell versions.
For each already configured case, observe the selected account, mode, location,
pause and sync status in the client. Compare both probe modes in both shells
against that observation, recording only synthetic account and location labels,
elapsed times and verdicts. Require a stable owner across restarts and a distinct
owner when a path changes hands. Repeat across independently prepared states
without changing Drive settings during probing.

The shared fixture has been checked locally. It is proposed input for CI.
No automated test reads it yet.

All positive cases below are hypothetical. No live client state transition,
ownership mapping, metadata layout or timeout budget has been validated here.

| Synthetic case | Expected location and eligibility after validation |
| --- | --- |
| Active default or custom My Drive, including mounted folder | One resolved root per mirror, eligible even if completion unknown |
| Two accounts, one locked or timed out | Healthy account alone survives |
| Duplicate aliases, same owner | One location, one owner |
| Same path, conflicting owners | No automatic omission, block continuity |
| Computers alone or alongside My Drive | Only independently verified My Drive qualifies |
| Streaming alone or old mirror after switching | No mirror, retain streamed handling |
| Confirmed paused mirror | Location only |
| Disconnected, signed out, stale or unknown layout | No verified location or eligibility |
| Missing volume, unresolved redirect or inaccessible metadata | No affected location or eligibility |
| Active mirror, known upload failure | Location only, block reliance on failed upload |
| No client | Empty result |
