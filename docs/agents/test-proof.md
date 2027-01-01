# Test proof

How `test-prover` runs one test on its own here. The suites and their CI jobs are in
`docs/agents/open-pr.md`.

## Test commands

- Repo root: `linux/tests/test_*.py`, Python's `unittest`. One file:
  `uv run --no-sync python -m unittest discover -s linux/tests -p "$(basename <file>)" -v`; one test,
  by method name: `uv run --no-sync python -m unittest discover -s linux/tests -k <name> -v`.
  Worktree: link `.venv` (or run `uv sync --frozen`).
  `linux/tests/test_backup.py` opens real Backups with a 7-Zip, and skips those tests without one,
  which proves nothing: set `CI=1`, so a missing 7-Zip fails instead, and on Windows
  `HOPOVER_TEST_7Z` to the cached pinned `7zr.exe` (`$LOCALAPPDATA/Hopover/bin/7zr-<version>.exe`).
  Its POSIX-only tests (permissions, sessions, finding `7z`/`7zz`/`7za` on `PATH`) skip on
  Windows: prove them in a Linux container, such as `docker run` of `ubuntu:22.04` with the
  worktree mounted, after `apt-get install -y python3 7zip`.
  Its `ToolFolderTests` need no 7-Zip, but some make a real git repo, so they need `git`, and four
  skip on Windows: the two about links, the one about a named pipe, and
  `test_refuses_a_copy_missing_a_folder_it_couldnt_read`, which root skips too. Prove them all in
  `python:3.10`, which has `git`, as a normal user:
  `MSYS_NO_PATHCONV=1 docker run --rm --user 1000:1000 -e USER=me -v "$(cygpath -w "$PWD"):/src:ro" -w /src python:3.10 python -m unittest discover -s linux/tests -p test_backup.py -k ToolFolderTests -v`.
  Its `SaveFolderTests` need no 7-Zip either, but three skip on Windows, one of which
  (`test_a_folder_that_cant_be_made_isnt_ready_as_an_unplugged_drives`) root skips too: prove them
  with the same command and `-k SaveFolderTests`.
  `linux/tests/test_probe.py` needs no 7-Zip. On Windows its `DriveOfTests`, two
  `SystemProbeTests` (symbolic links) and three `SavePlacesTests` skip, one of which
  (`test_leaves_out_a_drive_you_cant_write_to`) root skips too: prove them with the same command
  and `-p test_probe.py`, without its `-k`. Its stand-in for `lsblk` was checked against a real
  one; a change to what the probe asks `lsblk` for needs checking there again.
  `linux/tests/test_ready.py` needs no 7-Zip but for its `ChecksABackup`, which opens real Backups
  as `test_backup.py` does (`CI=1`, and `HOPOVER_TEST_7Z` on Windows). Its `SharedCases` are
  `tests/ready-cases.json`'s, each a method named as `test_api.py` names its cases;
  `tests/Ready.Tests.ps1` runs the same cases as one data-driven `It`, `<Title>`.
  `linux/tests/test_backup_job.py`'s `MakesTheBackup` opens real Backups the same way, so it
  needs a 7-Zip and `CI=1` too (and `HOPOVER_TEST_7Z` on Windows); its `ClearsWhatABackUpLeft`
  needs no 7-Zip. Its check that the staging folder is `0700` is made only on POSIX, inside the
  test, so on Windows the test passes without it, which proves nothing about that check: prove
  it in the `ubuntu:22.04` container, with
  `test_puts_start_here_beside_the_backup_when_the_folder_is_given_through_a_link`, which skips on
  Windows.
  `linux/tests/test_restore_linux.py`'s POSIX-only tests (file modes, a bash read-back) skip on
  Windows too, and need no 7-Zip: run them in Docker from the checkout or worktree with
  `MSYS_NO_PATHCONV=1 docker run --rm -v "$(cygpath -w "$PWD"):/src:ro" -w /src python:3.10-slim python -m unittest linux/tests/test_restore_linux.py`
  (add `-k <name> -v` for one test). The mount is read-only, and the tests write only in their
  temporary folders. `linux/tests/test_apps.py` builds a scratch filesystem root and a stand-in
  package manager, so it runs on any OS, but its `CommandTests` (which run `linux/apps.py` itself)
  skip on Windows: prove them the same way, with `linux/tests/test_apps.py` in that command.
  `test_api.py`'s server tests, `test_backup.py` and `test_backup_job.py`'s `MakesTheBackup`
  still skip in that image, which has no 7-Zip.
  `linux/tests/test_extras.py`, `linux/tests/test_export_settings.py` and
  `linux/tests/test_capture_restore.py` make real git repos, so they need `git`, which
  `python:3.10-slim` lacks (every such test there errors with `No such file or directory: 'git'`):
  run them in `python:3.10`, which has it. `test_capture_restore.py`'s check that a restored SSH
  key is `0600` is made only on POSIX, inside the test, the same way: Windows passes without it.
  `test_export_settings.py`'s
  `test_gives_up_on_a_docker_that_never_answers_and_stops_its_client` skips on Windows, since its
  stand-in is a shell script: prove it in that `python:3.10` container.
  `test_extras.py` and `test_export_settings.py` each have a test,
  `test_carries_on_past_a_folder_it_cannot_read`, that skips unless it runs on POSIX as a user
  other than root, who reads any folder: Docker's default root user skips it, which proves
  nothing. Run that container as a normal user, `docker run --user 1000:1000 -e USER=<name>`, as
  below.
  `linux/tests/test_api.py` is the Linux page server's: its `ApiCases` (each case of
  `tests/api-cases.json` for Linux as its own method, `test_` and the case's name, lowercased,
  with each run of characters other than `a-z0-9` as `_`) and `ServerOwnTests` start a real
  `linux/hopover_server.py`, and skip on Windows and without a 7-Zip, which proves nothing: prove
  them in the same container, with `CI=1` so a missing 7-Zip fails instead, by
  `python3 -m unittest discover -s linux/tests -p test_api.py -k <name> -v` (they need only the
  standard library). Its `SearchPlacesTests`, `StringTableTests` and `FileViewTests` run on any OS
  and need no 7-Zip, but two `FileViewTests`, a symbolic link and a named pipe, skip off Linux:
  prove them in a Linux container.
  In a container run as a uid with no passwd entry (`docker run --user 1000:1000`), set `USER`
  too (`-e USER=<name>`): `restore_linux.py`'s `System` reads `getpass.getuser()`, which fails
  there (`KeyError: 'getpwuid(): uid not found'` before Python 3.13, `OSError: No username set
  in the environment` from 3.13), and the restore cases then fail as if the code
  were wrong. An orphan's zombie also stays listed in `/proc` there, since no init reaps it, which
  `test_api.py`'s `still_running` allows for.
- Repo root: `tests/*.Tests.ps1`, Pester 6. Check [Commands](../../AGENTS.md#commands)
  for when to run one PowerShell edition at a time to avoid transcript collisions.
  One test, by its full name (the `Describe` and `It`
  names joined by a dot, `Split-List.drops the empty string an unset list parameter passes`):
  `pwsh -NoProfile -Command 'Import-Module Pester -RequiredVersion 6.2.0; $r = Invoke-Pester -Configuration @{Run=@{Path="<file>"; PassThru=$true}; Filter=@{FullName="<name>"}; Output=@{Verbosity="Detailed"}}; "Pester ran {0} tests" -f ($r.PassedCount + $r.FailedCount); exit $r.FailedCount'`;
  one file: the same with `FullName="*"`. The single quotes keep bash from expanding `$r`. The name
  sits in a PowerShell double-quoted string, so a `"` or `$` in it is written as `*`
  (`FullName` takes wildcards): a raw `"` breaks the command into a parse error that reads as red,
  and a raw `$` expands to nothing and selects no test. A data-driven `It` (one with `-ForEach`
  data) is named by the `It` line as written, Pester's own `<…>` placeholders typed as they are,
  not filled in: `FullName="The icon set.has <name> at <size> px"`. A case's expanded name
  (`The icon set.has favicon-16.png at 16 px`) selects no test. The template runs every case
  together, so read which case went red. The cases in `tests/api-cases.json` are such a template,
  the only `It` in its `Describe`, so `FullName="The page API (api-cases.json).*"` runs them.
  To run some of them alone, set `HOPOVER_API_CASE` to a wildcard on the case names before the
  command (`HOPOVER_API_CASE='opens a Backup*' pwsh ...`): `tests/Api.Tests.ps1` keeps only the
  matching cases, since Pester's own filter sees only the template's name, `<Title>`. A wildcard that
  matches no case runs no test, so check the count.
  Windows PowerShell 5.1 runs the same command with `powershell` in place of `pwsh`.
  Count: `--count "Pester ran ([0-9]+) tests"`, the line the command prints, since Pester's own
  summary puts the passed and failed counts in separate numbers. Worktree: none.
  `tests/Backup.Tests.ps1`, `tests/Restore.Tests.ps1`, `tests/Ready.Tests.ps1`, `tests/Api.Tests.ps1` and `tests/SaveBackup.Tests.ps1` download the
  pinned `7zr.exe` (`lib/7zip.json`) from GitHub on every run, so they need the network: offline,
  every test in them goes red in `BeforeAll`, which proves nothing about the guard.
  Tests that restore a step of the normal pass (in `tests/Restore.Tests.ps1`, such as
  `Restore.ps1 with a Docker that does not answer`, `tests/Browsers.Tests.ps1` and
  `tests/YourFiles.Tests.ps1`) skip from an elevated prompt, GitHub's Windows runners included,
  which proves nothing: run them from a normal one.
  `tests/Picker.Tests.ps1` opens real dialogs on the desktop, so it skips unless
  `HOPOVER_DESKTOP_TESTS` is `1`, which proves nothing: set it, in a signed-in desktop session
  (the tests open and close the dialogs themselves, with no clicks).
- Repo root: `scripts/*.test.mjs`, node's runner. One file: `node --test <file>`; one test:
  `node --test --test-name-pattern="<name>" <file>`. Worktree: none (the scripts need no
  dependencies).
- Repo root: `site/build.test.mjs`, node's runner. All of it: `node --test site/`; one test:
  `node --test --test-name-pattern="<name>" site/build.test.mjs`. Worktree: link
  `site/node_modules` after `npm ci --prefix site --ignore-scripts` in the checkout.
  The fixture builds in a temporary directory and dry-runs the prebuilt Worker without credentials.
- Repo root: `.github/release-app-key.test.mjs`, node's runner. All of it: `node --test .github/`;
  one test: `node --test --test-name-pattern="<name>" .github/release-app-key.test.mjs`. Worktree:
  none (no dependencies; it makes its own RSA key and never calls `op` or GitHub).
- Repo root: `tests/page/page.test.mjs`, node's runner, Windows only. All of it:
  `node --test tests/page/`; one test: `node --test --test-name-pattern="<name>" tests/page/page.test.mjs`
  (the pattern is a regular expression on the test's name). A test run alone still runs the
  file's `before`, which starts the scratch Hopover and headless Edge. It skips without Microsoft Edge (`HOPOVER_EDGE` names one elsewhere), which proves nothing: set
  `CI=1`, so a missing Edge fails instead, and read `# pass` and `# skipped` in what node prints.
  `Start-PageServer.ps1` downloads the pinned `7zr.exe` unless `lib/7zr.exe` matches the pin, so
  offline, with no matching copy, every test goes red in `before`, which proves nothing about the
  guard. A red flow leaves its screenshot, the page's text and the server's side (`<name>-server`:
  `state.json`, the jobs' records and events, the copy markers, `todo.json` and the logs) in
  `HOPOVER_PAGE_ARTIFACTS` (default `%TEMP%\hopover-page`): read them to see which step went red.
  Worktree: none.
- Manual integration checks run separately from CI. `test-prover` reports them as not proven.
  `linux/tests/Test-LinuxCatalog.ps1` reaches vendor URLs. `linux/tests/Test-LinuxRestore.ps1` and
  `linux/tests/Test-HopoverSh.ps1` (which runs `check-hopover-sh.sh`) restore fixture Backups with
  Docker Desktop and network access. With Docker Desktop or Docker Engine and network access,
  run `bash linux/tests/check-linux-source.sh` from the checkout to check a Backup made on Ubuntu
  and restored on Fedora and Arch. `tests/Test-PickerInFront.ps1` needs a person's two clicks.

## Windows module discovery

If Windows PowerShell says `Get-FileHash` is “not recognized”, it could not run the hash
check. A refusal showing both the actual and pinned SHA-256 means the check ran and found
a mismatch. Stop and investigate that file. Keep the pin and verification in place.

For a missing command, check the last `job-finished` event in the affected job's
`events.jsonl`. If the fixture failed before starting a job, look for the first Pester
setup error in `Get-SevenZip`. Several Backup and Restore failures can share that cause.

If you started the checks from Git Bash, open PowerShell directly from Windows. From the
root of the same checkout, rerun the identical failing command from
[Commands](../../AGENTS.md#commands). Run each required edition separately and check
`$LASTEXITCODE` immediately after each run. Expect zero and `All PowerShell checks passed`
for that edition.

If the failure persists, compare these results in the parent PowerShell and the failing
child at a debugger breakpoint before the hash check. A command available in the parent
can be missing in its child. Inspect loaded modules first because command lookup can load one.

```powershell
$PSVersionTable.PSVersion
Get-Module Microsoft.PowerShell.Utility | Select-Object Version, Path
Get-Module -ListAvailable Microsoft.PowerShell.Utility | Select-Object Version, Path
$env:PSModulePath -split ';'
Get-Command Get-FileHash | Select-Object Name, Source, Version
```

Record the launcher, edition, first error, module versions and differences in search order.
Remove personal paths before sharing. Leave the machine's module path unchanged.

In [#228](https://github.com/jwh3times/hopover/issues/228), the API case selected by
`HOPOVER_API_CASE='runs the administrator steps in one helper*'` reported a missing
`Get-FileHash` in `job-finished` under Git Bash. The same case passed from native
PowerShell on the same checkout. On that machine, Windows PowerShell 5.1 probes loaded
`Microsoft.PowerShell.Utility` 7.0.0.0 under Git Bash and 3.1.0.0 from native PowerShell.
The inherited module path explained the difference in those probes. Other setups can differ.
