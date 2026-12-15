# AGENTS.md

Guidance for every coding agent in this repository (Claude Code reads it through `CLAUDE.md`).

Hopover captures a Windows PC's apps, settings and data and restores them onto a fresh Windows or Linux install. Read `README.md` for what each script does.

## Layout

- Windows scripts (`*.ps1`) live in the repo root and share `lib\Common.ps1` (data folder, Options, helpers). `lib\Backup.ps1` is the Backup module (make, test, find, unpack), with the 7-Zip it uses pinned by SHA-256 in `lib\7zip.json`. The release zip carries that `7zr.exe` at `lib\7zr.exe`, beside its licence notice `lib\7zr-license.txt` (`.github/build-release-zip.sh` builds and checks the zip, in the release workflow and CI's `linux` job), and `Get-SevenZip` runs it when its hash matches the pin, else downloads it (a clone's `lib\7zr.exe` is git-ignored); a new pin changes the notice too, rebuilt from that version's source, and `tests\Backup.Tests.ps1` holds the notice to the pin. The module's tests, `tests\Restore.Tests.ps1`, `tests\Ready.Tests.ps1`, `tests\Api.Tests.ps1` and `tests\SaveBackup.Tests.ps1` download that `7zr.exe` into Pester's `TestDrive` on every run, so they need the network.
- `lib\Ready.ps1` is the Ready check's rules (`Test-WipeReady.ps1` is its command line), and `lib\Probe.ps1` the Windows system probe, the only way the check reads the machine; tests give the check a probe fixture of the shape `lib\Probe.ps1` documents, so a field the probe adds goes in both. Back up's suggested places to save (`GET /api/destinations`) come from the same file: `Get-SavePlaces` reads a probe's drives and synced folders, from `Get-QuickSaveProbe` (`Get-QuickDrives`, quick, since the page waits for it) or the same fixture through `-ProbeFile`.
- `ui\index.html` is the one page: `Hopover.ps1` (started by `Hopover.cmd`) serves it on its home view, `Show-RestorePlan.ps1` on its restore plan view, and on Linux `linux\hopover_server.py` (started by `hopover.sh`) on its home view, with Back up and Restore only (`os` in `GET /api/state` says which server it is). The two Windows ones use `lib\Server.ps1` (localhost listener, per-run token, Content-Security-Policy). `lib\Jobs.ps1` runs a Back up or a Restore as a job in a child process, in a kill-on-close job object, with its progress as JSON events in `%LOCALAPPDATA%\Hopover\jobs\<id>\events.jsonl`. A job runs as the user; its steps that need administrator rights (`$JobAdminSteps`) run in one elevated helper, `Invoke-AdminSteps.ps1`, which `Invoke-AdminHelper` (or `Start-AdminHelper`, which doesn't wait for it) starts through UAC and hands the user's options file (`HOPOVER_OPTIONS`). A Back up's one (`drivers`) runs first. A Restore's two, `admin-first` and `admin-last`, wait in the helper (`-Signals`, a folder) until `Invoke-HeldAdminStep` writes `go-<step>` there, and the helper writes `done-<step>` after each, and `restart-<step>.json` when one of the step's restore steps needs Windows to restart (`-After` carries `admin-first` on after such a step); `Stop-HeldAdminSteps` tells it none are coming. It writes its step events to the job's `events.jsonl` and what its steps print to `admin-steps.log` beside it. Tests swap the helper for `tests\fixtures\Stub-AdminSteps.ps1` through `-AdminHelper` on `Hopover.ps1`, `New-Backup.ps1` and `Restore-Backup.ps1`, which starts it without the prompt.
- `lib\Picker.ps1` is Windows' own dialog behind Back up's **Choose…** (`-Kind folder`, `POST /api/pick-folder`) and Restore's **Choose file…** (`-Kind file`, `POST /api/pick-file`), which `Invoke-Picker` in `Hopover.ps1` runs in a Windows PowerShell of its own (the dialogs need a single-threaded apartment). The page's click leaves the browser in the foreground, and Windows' foreground lock keeps the picker from activating its window, so it joins the browser thread's input for a moment to take the foreground, under a shown TopMost owner; the folder dialog is `IFileOpenDialog`, since Windows PowerShell's `FolderBrowserDialog` can't be titled. `tests\Picker.Tests.ps1` tests the titles and what's picked, only when `HOPOVER_DESKTOP_TESTS` is `1` (it opens real dialogs); whether a dialog opens in front needs a person's click, so `tests\Test-PickerInFront.ps1` checks that by hand.
- `ui\favicon.svg` is the Hopover mark's one source. The page carries it inline, on one line with `#` as `%23`, since its Content-Security-Policy allows only `data:` images; `ui\icons\Render-Icons.ps1` renders the PNG set and `favicon.ico` beside it with Edge headless. A change to the mark edits the source, the page's copy and the renders together; `tests\Icons.Tests.ps1` checks them.
- Back up on `Hopover.ps1`'s page first runs a scan, `Measure-Backup.ps1`, as a job of kind `scan` (`POST /api/scan`): the catalog and settings export, and `Backup-Extras.ps1 -ListOnly`, which lists items with their sizes as `listed` and archives nothing, into the job's `scan` folder. Only the latest scan is kept, since it holds the settings export unencrypted. Tests swap it for `tests\fixtures\Stub-Scan.ps1` through `-ScanScript`. The Back up then hands `New-Backup.ps1` that scan's folder (`-ScanDir`) when it finished; without one, `New-Backup.ps1` measures with `Backup-Extras.ps1 -ListOnly`. Before staging anything, it estimates the Backup from that (`Get-BackupEstimate` in `lib\Plan.ps1`, what the plan keeps, with `Get-DriverStoreBytes`) and checks the staging and save places have room (`Test-BackupRoom` in `lib\Backup.ps1`), ending the job with `no-room` when they don't; it splits a Backup when either place it's saved is FAT32 (`Get-AutoSplitBytes`), and after packing leaves the tool beside it (`Copy-ToolFolder`: from a clone what `git archive` gives under `.gitattributes`, as the release zip, plus `lib\7zr.exe`, replacing only a `Hopover` folder holding its `.hopover-copy` marker and no `data`) and `START HERE.txt` (`Write-StartHere`). A save folder that isn't there is made when its parent is (`Assert-SaveFolder`, and `Resolve-SaveFolder` in `Hopover.ps1`). The page's `copyTo` (`New-Backup.ps1 -CopyTo`) saves a second copy: `Copy-BackupTo` in `lib\Backup.ps1` copies every piece, tests the copy there with the password, and removes what it copied when that fails, and the job ends `copy-failed` with the Backup kept; a copy that passes gets its own tool folder and `START HERE.txt`, and `job-finished` lists it in `copies`, which `GET /api/ready`'s `lastBackup` passes on to Check I'm ready. The Linux server has neither yet: it answers `GET /api/destinations` with no places and refuses `copyTo` with `copy-not-supported`. `tests\SaveBackup.Tests.ps1` tests them.
- Restore on `Hopover.ps1`'s page lists the Backups that `Get-BackupSearchPlaces` and `Find-BackupInPlaces` (`lib\Backup.ps1`) find (`GET /api/backups`), or one picked in Windows' file dialog (`POST /api/pick-file`), and opens it first, as a job of kind `open` (`POST /api/restore/open`, the password on the job's standard input): `Restore-Backup.ps1 -OpenOnly` opens the Backup and unpacks it into its copy, recorded in `todo.json` as a Restore records it, then stops with `backup-opened`, starting no helper. One Backup is open at a time: `Get-OpenBackup` in `Hopover.ps1` (`openBackup` in `GET /api/state`) is the newest Open that worked whose copy's marker holds that Backup, until a Restore runs. The plan routes take `over=backup` to work over its copy (`Get-OpenBackupSource`: the copy's own `data\restore-plan.json`, never the Backup file or the data folder's plan), answering `backup-not-open` when none is open and `job-running` while a Restore or an Open works on the copy; `$CopyJobKinds` in `lib\Jobs.ps1` names those two kinds, so a stopped Open removes its half copy as a stopped Restore does. It restores as a job of kind `restore` (`POST /api/restore`, the password on the job's standard input, or for the open Backup no password, running `-FromCopy`): `Restore-Backup.ps1` opens the Backup, starts the helper, unpacks, then runs `Restore.ps1 -Pass first` (elevated, all but `app-data`), `-Pass user` (as the user) and `-Pass last` (elevated, `app-data` only). Each pass writes its to-do items, as message codes (`todo-*`), to its `-TodoFile`. `lib\Todo.ps1` keeps them, with the unpacked copy, in `%LOCALAPPDATA%\Hopover\todo.json` (`todo` in `GET /api/state`, ticked through `POST /api/todo`); ticking the last item, or `POST /api/restore/finish`, deletes the copy, and only a copy Hopover unpacked inside its restore folder, never while a Restore or an Open runs. A copy recorded for another Backup (`Save-RestoreTodo`) deletes the earlier copy and drops its items. `tests\Todo.Tests.ps1` tests it. Tests point the search at one folder through `-SearchFolder` on `Hopover.ps1`. A to-do item records its `step`, and `finish` marks one that waits on an app opened once: `POST /api/todo/finish` reruns that step alone (`Restore-Backup.ps1 -FromCopy -Only`). A step that needs Windows to restart stops its pass (`Restore.ps1 -RestartFile`); `Restore-Backup.ps1` records `restart.json`, ends the job with status `restart` and adds a RunOnce entry (`Hopover.cmd -Resume`, in `lib\Jobs.ps1`), and `Hopover.ps1 -Resume` carries it on as a new job (`-FromCopy -After <pass>:<step>`). The waiting Restore is `restart` in `GET /api/state`; `POST /api/restart` restarts Windows and `POST /api/restart/carry-on` carries it on at once (both confirmed), and stopping it removes the RunOnce entry. While one waits, a new Restore, **I'm done** and a finish are refused (`restart-waiting`). Tests use a scratch key (`-RunOnceKey`), `-RestartAfter <step>` and a stand-in for the restart (`-RestartScript`, `tests\fixtures\Stub-Restart.ps1`). The Linux server has no Open: it answers `POST /api/restore/open` and `over=backup` with `choose-not-supported`, its `openBackup` is always `null`, and its page restores straight from the password.
- Check I'm ready on `Hopover.ps1`'s page runs `Test-WipeReady.ps1` as a job of kind `ready` (`POST /api/ready`, the password on the job's standard input), which tests every copy where it is saved and saves the probe and what it tested in the job's `ready.json` (`-ResultFile`). `GET /api/ready` judges that record again with the Options as they are then (`Get-ReadyView` in `lib\Ready.ps1`), without the password, so `POST /api/ready/drive`, which saves `wipedDrives` to `options.json`, changes the result at once; `POST /api/ready/confirm` keeps the "confirm yourself" ticks in `%LOCALAPPDATA%\Hopover\ready-confirmed.json`. Tests give it a probe fixture through `-ProbeFile` on `Hopover.ps1`.
- `lib\Plan.ps1` is the restore plan: every item a restore would put back (`Get-PlanCatalog`), with its size and group, the groups found and their state, turning a group off or on in the plan's own keys (`Set-PlanGroup`), what a Back up leaves out (`Test-PlanLeavesOut`, read by `Backup-Extras.ps1` and `New-Backup.ps1`), and the plan's part of the page API (`Invoke-PlanRequest`), which `Show-RestorePlan.ps1` and `Hopover.ps1`'s Customize both serve. `tests\Plan.Tests.ps1` tests it.
- `lib\Browsers.ps1` is the browser bookmarks and extension lists: `Backup-Extras.ps1`'s `browsers` item (`Get-BrowserProfiles`, `Export-BrowserProfile`: each Chrome, Edge and Firefox profile's Chromium `Bookmarks` file, and a `bookmarks.html` and `extensions.html` it makes, Firefox's from its newest `bookmarkbackups\*.jsonlz4` through `Read-MozLz4`, never history, passwords, cookies or sign-ins; every Backup carries it, so it is no secret extra), and `Restore.ps1`'s `browsers` step (`Get-BrowserState`, `Restore-BrowserProfiles`), whose counterpart on Linux is `step_browsers` in `restore_linux.py` (`browser_state`, `bookmarks_empty`); change both together. The printers are `ConvertTo-PrinterList` in `lib\Common.ps1` (the settings export's `windows\printers.json`), put on the to-do list by the `printers` step of each restore. Tests hand `Backup-Extras.ps1` scratch profiles through `-BrowserRoots` and `Restore.ps1` the browsers' state through `-BrowserState`; `tests\Browsers.Tests.ps1` tests them.
- `catalog\` holds data, not code: `app-data.json` (app-data folders to back up, with the `group` of any that isn't its step's), `groups.json` (the groups of a Backup and the restore steps each owns on Windows and Linux), `linux-packages.json` (Windows app to Linux install methods), `linux-repos.json` (vendor repos, installer scripts, prerequisites).
- `linux\` holds the Linux side, all Python 3.10+ on the standard library: `restore_linux.py` (the restore), `backup.py` (the Backup module on Linux: find, test, unpack and make, with the distro's `7z`, `7zz` or `7za`), `apps.py` (the apps on a Linux PC for a Back up, found by their shown launchers, each with its catalog key from `catalog/linux-packages.json` looked up the other way round, and written as `hopover.json`'s `apps` lists it: `{"catalogKey": ..., <source>: id}`, its sources in `SOURCES`), `export_settings.py` and `extras.py` (a Back up's developer items and passwords and keys on Linux: the settings export's dev sections, redacted and leak-scanned as `Export-Settings.ps1` does and written at its paths, and the secret environment variables the user's `environment.d` files, shell startup files and `~/.config/hopover/secret-env.sh` export (read as the shell reads them, literal values only), named in `windows/env-user.json`, with `--secrets-dir` for the originals and those values (its `env-user.json`, which the `env-user` step reads); and the `dev-*` extras items, zips relative to the dev root, `docker-volumes`, a folder of one `.tgz` per named volume, and the optional `app-ssh` (`~/.ssh`), added only when `--include` or the Options' `appData.include` names it and `appData.exclude` doesn't, as `New-Backup.ps1` adds `$SecretOptional`, listed in a `manifest.json` with `Backup-Extras.ps1`'s fields, so both restores read them as a Windows Backup's; `tests\test_capture_restore.py` restores what they capture), `hopover_server.py` (the page's server on `127.0.0.1`, with the per-run token and the page's Content-Security-Policy, one per user; it implements the page API, and `GET /api/browse`, the page's own folder browser, which Choose file... and Back up's Choose... fall back to when `POST /api/pick-file` or `POST /api/pick-folder` answers `picker: false`: no `zenity` or `kdialog`, or no display), `backup_job.py` (a Back up from the page, the counterpart of `New-Backup.ps1`: `find_apps`, the settings export and the extras into a staging folder only the user can read, with `secrets_dir` and `app-ssh` only for a Backup with passwords and keys, leaving out what the data folder's plan turns off, then `make_backup`; `tests\fixtures\stub_backup_job.py` stands in for it through the server's `--backup-script`), `scan.py` (the scan before a Back up, the counterpart of `Measure-Backup.ps1`: the apps as `data/apps.json`, the settings export and the extras `--list-only` into the job's `scan` folder; `tests\fixtures\stub_scan.py` stands in for it through the server's `--scan-script`), `plan.py` (the restore plan on Linux, the counterpart of `lib\Plan.ps1`: `scan_catalog`, a scan's items in the Linux restore's steps, which the server serves as `GET /api/data` with `POST /api/plan`, `POST /api/plan/group` and its config files' views (`GET /api/file`, from the scan's data folder, through `view_file` in `hopover_server.py`), though not Windows' archive view or dry run; the groups and turning them off, Windows' steps as a whole; and `leaves_out`, which `extras.py` reads for what a Back up leaves out), `restore_job.py` (a Restore from the page, the counterpart of `Restore-Backup.ps1`: opens and unpacks the Backup, runs `restore_linux.py --event-log --todo-file` against the copy, and gathers the to-do list) and `jobs.py` and `todo.py` (the job event log and the to-do list, kept as `lib\Jobs.ps1` and `lib\Todo.ps1` keep them, in `~/.local/state/hopover`). Its two bash launchers share `bootstrap.sh` (refusing sudo, finding apt, dnf or pacman, installing `python3`, `curl` and 7-Zip, the 3.10 floor): `restore-linux.sh` runs `restore_linux.py` (7-Zip only for `--backup`), and `hopover.sh`, in the repo root beside `Hopover.cmd`, asks for sudo once, keeps it alive while Hopover runs, and starts `hopover_server.py`; a Restore from the page runs sudo with `-n`, so it never waits on a prompt. `tests\test_backup.py` opens real Backups and `tests\test_backup_job.py`'s `MakesTheBackup` makes them: they need a 7-Zip on `PATH` (or `HOPOVER_TEST_7Z`, such as the cached `7zr.exe` on Windows), skip without one, and fail without one in CI. `tests\test_api.py` runs `tests\api-cases.json` against `hopover_server.py` (with `tests\fixtures\stub_scan.py` for every scan, `tests\fixtures\stub_restore_linux.py` for a Restore that waits, and `tests\fixtures\stub_backup_job.py` for a Back up, which a case's `backup` tells what to do, unless it is `real`) and the server's own tests; they need Linux and a 7-Zip, so they skip on Windows.
- `tests\` holds the Pester tests for the Windows scripts, `Invoke-PowerShellChecks.ps1`, `api-cases.json` (the page API cases every Hopover server runs), `fixtures\`, the stand-ins the tests swap in and the helper the picker tests load, and `page\`, the page in a browser: `page.test.mjs` (Node's runner) has `Start-PageServer.ps1` start a scratch `Hopover.ps1` in Windows PowerShell 5.1, with the API tests' stand-ins (`-AdminHelper`, `-ScanScript`, `-BackupScript`, `-RunOnceKey`, `-RestartScript`, `-SearchFolder`, `-ProbeFile`), per-user folders in a scratch folder and a fixture Backup whose own plan turns off every restore step but `app-data`, so its Restore changes nothing outside that folder; it drives headless Microsoft Edge over the DevTools protocol, clicks by the text a user sees, fails on any script error the page throws, and on a failure saves a screenshot and the page's text to `HOPOVER_PAGE_ARTIFACTS` (default `%TEMP%\hopover-page`). It skips where there's no Edge (`HOPOVER_EDGE` names another), except under `CI`, where that fails, and downloads the pinned `7zr.exe` unless `lib\7zr.exe` matches the pin, so it needs the network like the Backup tests. Only the Windows page is driven: nothing drives the Linux server's page in a browser.
- `scripts\` holds the agent and release scripts from `jwh3times/skills` (see [Agent skills](#agent-skills)); they need Node and nothing else.

## The private companion at `data\`

A user's exports and `config.json` live in `data\`, which is usually a separate private git repository checked out there. This repo ignores the whole folder and must work when it's absent.

- Never commit anything from `data\` to this repo, and never copy personal values (names, paths, drive letters, repo lists, hostnames) into the tool's code, catalogs or docs. Use options or placeholders instead.
- When the companion is present, run its git commands from inside `data\`.
- Scripts find the data folder from `-DataDir`, then `$env:HOPOVER_DATA`, then `data\`.
- Linters and tests read only tracked files (`git ls-files`, ruff's `extend-exclude`), so they never open `data\`.

## Rules for changes

- Windows scripts must run in Windows PowerShell 5.1 (a fresh install has nothing newer) and PowerShell 7. Watch for: `$PSScriptRoot` is empty in `param()` defaults; `ConvertFrom-Json` returns a top-level array as one object; variable names are case-insensitive (`$s` is `$S`); `powershell -File` passes `a,b` as one string (split list parameters with `Split-List`); a `FileInfo` from `Get-ChildItem` turns into a string as its bare name, not its full path (pass `.FullName`); a process started with redirected input on a UTF-8 console gets a BOM before what's written to it (start it with `Start-InputProcess` in `lib/Backup.ps1`); a `.ps1` with no BOM is read in the ANSI code page, so a literal non-ASCII character is garbled in 5.1 only (keep `*.ps1` files ASCII and build such a character from its code point, as `[char]0x00E9` for é; the analyzer's `PSUseBOMForUnicodeEncodedFile` warning is this slip); 5.1's `Get-Content` reads any file with no BOM in the ANSI code page too, so a non-ASCII name in a JSON file Hopover wrote comes back garbled (read it with `Read-JsonFile` in `lib/Common.ps1`, which reads UTF-8); a function finds a variable it doesn't set through its callers' scopes, so a script-level name can be a caller's local of the same name (read it as `$script:<name>`, as `Restore.ps1`'s `$script:TodoList` is); `[Environment]::GetFolderPath` returns an empty string for a known folder that doesn't exist, every one in PowerShell 7 and some, such as `Startup`, in 5.1, where others (`Desktop`) return their path (pass `'DoNotVerify'`, as `lib/Backup.ps1` and `Export-Settings.ps1` do); on GitHub's Windows runners `TEMP` and `LOCALAPPDATA` are short 8.3 paths (`C:\Users\RUNNER~1\...`), which `[IO.Path]::GetFullPath` writes out in full in 5.1 and 7 alike while `Resolve-Path` and `Join-Path` keep them short, so a path check comparing one with the other passes on a developer PC and fails in CI (write both sides out the same way, as `Test-UnpackedCopy` in `lib/Todo.ps1` does). Every script uses `[CmdletBinding(PositionalBinding = $false)]`.
- `linux\`'s Python runs on the distro's own `python3`, as old as 3.10, and `restore-linux.sh` and `hopover.sh` refuse an older one. Ruff targets `py310` and rejects newer syntax, and CI's unit tests run on both the floor (3.10) and the newest Python (`.python-version`'s 3.15). Moving the floor changes all four together: the guard (`hopover_check_python` in `linux/bootstrap.sh`), ruff's `target-version`, the 3.10 step in `ci.yml`, and the docs that state it.
- Keep `*.sh` and `*.py` LF-only, and `*.cmd` CRLF, which `cmd.exe` needs (`.gitattributes` enforces both).
- Secrets: `Export-Settings.ps1` redacts and leak-scans everything it writes to its output (a data folder, the companion repo, the scan, every Backup's `data\`), always: that output may end up in git or in a Backup anyone can open. Keep that intact for any new export. `linux/export_settings.py` does the same on Linux with `Export-Settings.ps1`'s secret key names and patterns (`SECRET_KEY`, `KEY_VALUES`, `TOKEN_SHAPES`, and `SECRET_NAME_END` and `SECRET_VALUE_SHAPE` from its `Test-SecretName` and `Test-SecretValue`, which `linux/tests/test_export_settings.py` holds to the script); change both together. Only an encrypted Backup that includes passwords and keys (the page's "Include passwords and keys", unticked by `-NoPasswordsAndKeys`) also carries them, so the restore can put them back: `New-Backup.ps1` passes the export `-SecretsDir`, the Backup's own `secrets\` part beside `data\`, which holds the secret environment variables' values and the original of every file the export redacted, at its redacted copy's path (`Get-SecretsDir` and `secrets_dir` find it for both restores), and the extras add the secret items. The module (`New-Backup` in `lib/Backup.ps1`) removes that part and those items from any other Backup, whatever was captured, and `tests/Backup.Tests.ps1` plants secret values on a scratch profile and checks no file of such a Backup holds one. Sign-in sessions, credential stores and browser cookies are never captured, in any Backup: a stolen Backup must not sign anyone in.
- Plan keys (`restore-plan.json`) are shared by `lib/Plan.ps1` (the item lists and keys the page shows, and what a Back up leaves out), `linux/plan.py` (the same on Linux, for the Linux restore's steps), the page (`ui/index.html`, which saves the plan, its steps in `SkipSteps` on Windows and `LinuxSkipSteps` on Linux), `Restore.ps1` (`Test-Planned`) and `restore_linux.py` (`ctx.planned`); change them together. `Include`, shaped like `Skip`, names the items that start off which the user ticked (a synced folder of Your files): `Test-PlanIncludes` in `lib/Plan.ps1` and `includes` in `linux/plan.py` read it, the page writes it, a group switch never adds to it, and the restores don't need it (a folder left out has no archive). The step each restore puts an extras item back in is mapped twice, by `Get-ExtrasStep` in `lib/Plan.ps1` and `extras_step` in `linux/plan.py` (`app-ssh` is `app-data` on Windows and `git-config` on Linux), and a Back up keeps an item while its step is on in either restore; change both maps together.
- The groups (`catalog/groups.json`) are shared by the page, both restores and the Back up: `Get-Groups` and `Get-StepGroup` in `lib/Common.ps1`, `load_groups` and `step_group` in `restore_linux.py`, `lib/Plan.ps1` and `linux/plan.py`. Every step of each restore is in exactly one group (`tests/Plan.Tests.ps1` and `linux/tests/test_restore_linux.py` check it), so a new step goes in a group there; a new group also needs its `group-<id>` and `group-<id>-text` entries in `MSG`, and its place in `GLOSSARY.md`'s **Group**, whose list and order `tests/Plan.Tests.ps1` holds.
- The page API is a contract: `tests/api-cases.json` holds its request and response cases, which every Hopover server runs (`tests/Api.Tests.ps1` for `Hopover.ps1`, `linux/tests/test_api.py` for `linux/hopover_server.py`); a case's `os` lists the servers it is for, and the file's `$comment` gives the rules, its path-neutral variables and `/` as the OS's separator among them. An API change changes that file, the page and every server together. Job events, API errors and a Restore's to-do items carry a message code; the page's one English string table (`MSG` in `ui/index.html`) words each code, so a new code needs an entry there (`linux/tests/test_api.py` checks the Linux scripts' codes against it).
- Jobs and the to-do list are kept the same way by `lib/Jobs.ps1` and `linux/jobs.py` (a job's `job.json` and `events.jsonl`, and the event types), and by `lib/Todo.ps1` and `linux/todo.py` (`todo.json`'s fields, and an item's id from its code and details, `Get-TodoId` and `todo_id`, so a second Restore keeps what was ticked); change both together.
- `Restore.ps1` runs only the steps of its prompt's pass, and GitHub's Windows runners are elevated, so a test that runs it must pass from either prompt (`tests/Restore.Tests.ps1` restores `app-data`, which runs in both, from an extras item of the current pass).
- Options (`options.json`, layered over a data folder's `config.json`) are read by `Get-Options` in `lib/Common.ps1` and `load_options` in `restore_linux.py`, with the same keys and the same merge rule, from the file `HOPOVER_OPTIONS` names when it's set (`Get-OptionsPath`, `options_path`); change both together, and their tests.
- A Backup is read and made the same way by `lib/Backup.ps1` and `linux/backup.py`, `hopover.json`'s fields in their order among them: the `.hopover.7z` suffix, the newest `formatVersion` it restores (`$BackupFormatVersion`, `FORMAT_VERSION`), the unpacked copy's `.hopover-unpacked.json` marker, the result names (`ok`, `wrong-password`, `password-needed`, `missing`, `damaged`, `newer`) and the password on 7-Zip's standard input only; change both together, with their tests. `tests/Backup.Tests.ps1` opens a Backup made by the PowerShell module with the Python one, and one made by the Python module with the PowerShell one, through `uv`.
- A user MCP server is added the same way by `Get-McpAdd` in `lib/Common.ps1` (read through `Read-McpServers`, which `Restore.ps1`'s `claude` step and `lib/Plan.ps1`'s Customize share) and `mcp_add` in `restore_linux.py`: from the whole `claude\mcp-servers.json` in the secrets part when the Backup holds one, with `claude mcp add-json <name> - --scope user` and the server's JSON (its type filled in when it has none) on standard input, never on the command line (on Windows through `Add-McpServerJson` in `Restore.ps1`, which runs `claude.exe` or `claude.cmd` with `Start-InputProcess`; on Linux through `Runner.run`'s `stdin`), with what's printed counting its header and env values and never showing them, nor a command's arguments, and a server either can't add, or `claude` refuses, put on the to-do list as `todo-mcp-servers`; change both together, with their tests. Claude Code refuses `add-json` from standard input when it runs inside a Claude Code session, so try a real restore's `claude` step outside one.
- An app's catalog key is found the same way by `Resolve-CatalogKey` in `lib/Backup.ps1` and `Catalog.lookup` in `restore_linux.py` (package key, then alias, then pattern, then `windowsOnly`); change both together. `CatalogKeys.key_for` in `linux/apps.py` reads the same catalog the other way round, for the apps a Linux PC has (which entry's method installs that package, Flathub id or AppImage, else the entry its name names), so a new method kind in `catalog/linux-packages.json` changes it too, with `linux/tests/test_apps.py`. The extras items that hold secrets (`$SecretExtras` in `lib/Backup.ps1`, `SECRET_EXTRAS` in `linux/backup.py`, which `linux/tests/test_backup.py` holds to the same list) are named by `Backup-Extras.ps1`, `linux/extras.py` and `catalog/app-data.json`: a new secret-holding item goes in that list, or an unencrypted Backup carries it; an optional one an encrypted Backup adds of itself goes in `$SecretOptional` too, which `New-Backup.ps1` and `Measure-Backup.ps1` pass to `Backup-Extras.ps1` as `-Include`; an optional app-data item also goes in `$SecretAppData`, and in `OPTIONAL_APP_DATA` in `linux/extras.py`, which `linux/tests/test_extras.py` holds to it (the Wi-Fi networks, `wifi`, which only a Windows Back up captures, are in `$SecretOptional` alone).
- A PSScriptAnalyzer rule is excluded in `PSScriptAnalyzerSettings.psd1` only with the reason beside it; a ruff rule likewise in `pyproject.toml`.

## Commands

The fast checks, which CI runs on every pull request:

```bash
powershell -NoProfile -File tests/Invoke-PowerShellChecks.ps1   # parse, PSScriptAnalyzer, Pester in 5.1 (Backup.Tests.ps1 needs uv)
pwsh -NoProfile -File tests/Invoke-PowerShellChecks.ps1         # the same in PowerShell 7
node --test tests/page/                                         # the page in headless Edge (Windows; downloads 7zr.exe)
uv sync --frozen                                                # ruff and shellcheck, pinned in uv.lock
uv run ruff check . && uv run ruff format --check .             # Python lint and format
uv run shellcheck hopover.sh linux/restore-linux.sh linux/bootstrap.sh linux/tests/check-hopover-sh.sh .github/build-release-zip.sh
for f in hopover.sh linux/restore-linux.sh linux/bootstrap.sh linux/tests/check-hopover-sh.sh .github/build-release-zip.sh; do bash -n "$f"; done
uv run python -m unittest discover -s linux/tests               # linux/ unit tests (test_api.py's server tests skip off Linux)
uv run --isolated --no-project --python 3.10 python -m unittest discover -s linux/tests   # the same on the 3.10 floor
node scripts/sync-agents.mjs --check     # agent config is in sync
node scripts/check-skills.mjs            # installed skills match skills-lock.json
node scripts/lint-agent-neutrality.mjs   # skill and agent sources read correctly from both trees
node scripts/check-docs.mjs              # doc links resolve and docs/agents/docs.md maps every doc
node scripts/check-changelog.mjs         # the branch's changelog.d/ fragment is valid
node --test "scripts/*.test.mjs"         # tests for the scripts above
```

Release helpers:

```bash
node scripts/next-version.mjs                # the version the next merge to main will mint
node scripts/stamp-changelog.mjs --dry-run   # on main, the sections the release workflow would stamp
```

On a branch the dry run's sections and versions differ from the merge's: preview a branch's
release as [docs/agents/merging.md](docs/agents/merging.md) says.

Slower checks, run by hand when a change touches what they cover:

```powershell
# Windows restore without changing anything
.\Restore.ps1 -DryRun

# Choose... and Choose file...: titles and what's picked (opens real dialogs), then in front of the browser (two clicks)
$env:HOPOVER_DESKTOP_TESTS = '1'; Invoke-Pester tests\Picker.Tests.ps1
powershell -NoProfile -File tests\Test-PickerInFront.ps1

# Linux catalog: structure, vendor URLs, GitHub asset patterns (reaches the network)
powershell -File linux\tests\Test-LinuxCatalog.ps1

# Linux restore in Docker (dry run on eight images of six distros; -Install -Only <ids> really installs)
powershell -File linux\tests\Test-LinuxRestore.ps1

# hopover.sh in Docker, pasted by a normal user whose sudo asks for a password (Ubuntu, Fedora, Arch)
powershell -File linux\tests\Test-HopoverSh.ps1
```

`Test-LinuxRestore.ps1` needs Docker Desktop and the network; it restores a fixture Backup it makes with `lib/Backup.ps1` (or `-Backup <file>`, or `-DataDir <folder>`), and its logs are UTF-16 (Windows PowerShell 5.1's `*>`), so read them with `Select-String`, not `grep`. Its containers run as root, so AUR, Flatpak and systemd steps only print what they'd do there.

`Test-HopoverSh.ps1` needs Docker Desktop and the network too, and its logs (`-OutDir`, default `%TEMP%\hopover-sh-tests`) are UTF-16 the same way. In each container `linux/tests/check-hopover-sh.sh` sets up a user with a sudo password and a terminal, pastes `bash hopover.sh`, and checks that it installs what it needs, asks for sudo once, opens the page, finds a fixture Backup in Downloads, restores it (installing git with sudo, without asking again), and ends when the terminal closes; it prints `PASS:` and `FAIL:` lines. `-Images` picks other images.

Once a PR is open, read [docs/agents/merging.md](docs/agents/merging.md).

## Development flow

<!-- shared:development-flow -->

The flow skills are this repository's binding process for changing code. Read
`.agents/skills/open-pr/settings/dev-flow.md` (the routing, exemptions and issue linking) and
`docs/agents/dev-flow.md` (what this repository adds) before the first edit of a change, and
whenever no ready issue exists. `/ask-matt` maps the flow itself.

- **The gate.** Every code edit starts from a ready issue: an open `ready-for-agent` issue whose
  body is a `/to-spec` spec, a `/to-tickets` ticket or a Filing drift record (labelled
  `documentation`, with `## What's wrong`, `## What's needed` and `## Done when`), or that carries a
  `/triage` brief, or a `bug` issue worked through `/diagnosing-bugs`, which needs the number and
  no spec. With none, stop before the first edit and route the user. Reading code, running tests
  and answering questions need no issue.
- **Private work.** A ready issue in the private tracker counts. Its number stays out of the branch,
  the PR, commits and public issues, and it is closed by hand after the merge.
- **The human starts every phase.** `/wayfinder`, `/grill-with-docs`, `/to-spec`, `/to-tickets`,
  `/implement` and `/triage` stay user-invoked. At a phase boundary, name the next command, say in
  one line why, and wait. Inside a phase, use `/tdd`, `/code-review`, `/diagnosing-bugs`,
  `/domain-modeling`, `/codebase-design`, `/prototype` and `/research` whenever they fit.
- **Exempt from the gate:** dependency bumps, changes touching only docs and agent config, release
  prep, and an explicit user waiver recorded in the PR body as `Flow waived by the user: <reason>`.
- **Linking.** Branches are `<type>/<issue#>-<slug>`; the PR body opens with `Closes #N` or
  `Part of #N`.
- **The flow ends at `/open-pr`.** `/implement` stops at a commit; `/open-pr` refreshes the docs,
  writes the changelog and the PR body, and opens the PR (Claude Code's built-in `/ship` is a
  different command, outside this flow). When the user says to merge it, `/land` merges it
  and confirms its release. `/dependabot` reviews the open Dependabot PRs and hands the ones the
  user names to `/land`; nothing merges a Dependabot PR on its own. `/ask-matt` also routes to
  `/pr`, `/retro` and `/implement-spec`, which are not installed here.
- **Tests are proven, reds are read.** Before `/implement` commits a change that adds or changes
  tests, and in `/code-review`, run `/test-prover`: in a scratch worktree it reverts the fix and
  breaks its guards, and every new test must go red. `/open-pr` runs it too. `/land` and
  `/dependabot` read a red check with `/ci-triage`, which never re-runs anything.
  `/records-audit` checks the board, the trackers, the follow-up wiki and the changelog against
  each other; run it weekly, and `/what-next` says when it is due.
- **`/handoff` is the shared skill.** It parks the session for the next one, on either machine or
  harness, closes it out with `/end-session`, and `/lets-go` resumes it. It does not write the
  portable file `/ask-matt` describes, so a `/prototype` detour stays in the session or uses a
  branch.
- **A wizard is not the record.** A step only a human can take follows the `## Procedure` in
  `.agents/skills/open-pr/settings/human-follow-up.md`, whose instructions stand without the script.
- **Research goes where it is safe to keep.** `/research` findings that would expose private
  material go to the private companion, where there is one, never to an ignored folder with no
  repository behind it. Details of an unpublished vulnerability are a draft advisory, never a
  research file.

<!-- /shared:development-flow -->

## Agent skills

Skills are authored in `.agents/skills/` (Codex reads it directly); `.claude/skills/` is a
generated mirror for Claude Code. Never edit the mirror: run `node scripts/sync-agents.mjs`.

### Shared skills

<!-- shared:shared-skills -->

`end-session`, `handoff`, `lets-go`, `open-pr`, `land`, `dependabot`, `docs-updater`, `what-next`,
`test-prover`, `ci-triage`, `records-audit` and `tldr` install from `jwh3times/skills`, and are
never edited here: reinstalling overwrites a local edit.
A fix goes upstream, and what they need to know about this repository goes in the settings files
under `docs/agents/`, which each skill that needs them proposes on first run.

The other shared skills come from one `mattpocock/skills` snapshot, pinned by commit: v1.3.2 plus
the unreleased upstream commits up to `4cf254eb8a`. It is the same in every repository, and its
skills are never edited here either: what they need to know goes in this file or `docs/agents/`.
Moving to a newer snapshot is a change in `jwh3times/skills`. Keep
`.agents/skills/` out of every formatter: `scripts/check-skills.mjs` fails when an installed copy
differs from `skills-lock.json`, or the lock from these commands.

Re-running the install is the update; never run `npx skills update`, which leaves `.claude/skills/`
linked to its source instead of copied:

```bash
npx skills add jwh3times/skills -s end-session -s handoff -s lets-go -s open-pr -s land -s dependabot -s docs-updater -s what-next -s test-prover -s ci-triage -s records-audit -s tldr -a codex --copy -y
npx skills add mattpocock/skills#4cf254eb8ad1036500595515332f8b3030c25cce \
  -s ask-matt -s code-review -s codebase-design -s diagnosing-bugs -s domain-modeling -s grill-me \
  -s grill-with-docs -s grilling -s implement -s improve-codebase-architecture -s prototype \
  -s research -s setup-matt-pocock-skills -s tdd -s teach -s to-questionnaire -s to-spec \
  -s to-tickets -s triage -s wait-what -s wayfinder -s wizard -s writing-for-agents \
  -a codex --copy -y
node scripts/sync-agents.mjs
```

`scripts/sync-agents.mjs`, `lint-agent-neutrality.mjs`, `check-docs.mjs`, `check-skills.mjs`,
`guard.mjs`, and `sync-main.mjs`, `next-version.mjs`, `check-changelog.mjs` and
`stamp-changelog.mjs` where this repository carries them, are canonical in `jwh3times/skills` with
their tests: fix them there, then copy them here.
`sync-agents.mjs` also writes the marked blocks in this file: change them in `jwh3times/skills`, not
here. It registers `guard.mjs` in `.claude/settings.json`, which stops the commands and edits these
rules forbid; this repository's own additions go in `docs/agents/guard.md`.

<!-- /shared:shared-skills -->
