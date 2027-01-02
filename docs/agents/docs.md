# Docs

## Doc map

- `README.md`: what Hopover is, how to get it, the three buttons on its page, then, for
  developers, what each script does, how to capture a PC and restore it on Windows or Linux, and
  the configuration; for people running the tool. Update when a script, a parameter, a `lib\`
  module (added or removed: "What's in the repo" lists each), an option or where options are read
  from (`config.example.json`, `Get-ConfigDefaults`, `Get-Options`, `Set-OptionsValue` and
  `Get-OptionsPath` in `lib/Common.ps1`, `options_path` in `linux/restore_linux.py`), a restore
  step (`STEPS` in `linux/restore_linux.py`), the catalog format, the groups
  (`catalog/groups.json`), what the plan lists or leaves out of a Back up (`lib/Plan.ps1`,
  `linux/plan.py`), the scan (`Measure-Backup.ps1`, `Backup-Extras.ps1 -ListOnly`,
  `linux/scan.py`), what a Back up captures of the browsers (`lib/Browsers.ps1` and
  `linux/browsers.py`), what the release
  zip holds (`.github/build-release-zip.sh`: getting Hopover, and the `Hopover` folder beside a
  Backup, which `Copy-ToolFolder` in `lib/Backup.ps1` and `copy_tool_folder` in `linux/backup.py`
  leave), where the website is built and deployed (`site/`, `.github/workflows/site.yml`: its
  file-table entry, and where "Get Hopover" sends people), or what the page does (`ui/index.html`, the page API in `tests/api-cases.json`, the
  jobs in `lib/Jobs.ps1`, Back up's suggested places to save in `Get-SavePlaces` in
  `lib/Probe.ps1`, where Restore looks for Backups in `Get-BackupSearchPlaces` in
  `lib/Backup.ps1`, the `Hopover Backups` folder and Dropbox and Proton Drive folders both of them use
  (`Get-SyncedBackupFolder`, `Get-DropboxFolders` and `Get-ProtonDriveFolders` in `lib/Common.ps1`), a Restore in
  `Restore-Backup.ps1`, the to-do list in `lib/Todo.ps1`, Check I'm ready's view in
  `lib/Ready.ps1` and its job in `Test-WipeReady.ps1`, the Windows dialogs in
  `lib/Picker.ps1`, and on Linux `hopover.sh`, `linux/bootstrap.sh`, `linux/backup.py`,
  `linux/hopover_server.py`, `linux/probe.py`, `linux/ready.py`, `linux/backup_job.py`,
  `linux/restore_job.py`, `linux/jobs.py` and `linux/todo.py`) changes, or what `linux/apps.py` finds or
  `linux/export_settings.py` and `linux/extras.py` capture (their file-table entries).
- `CHECKLIST.md`: the step-by-step order for moving a PC, from capture to wipe to restore. Update
  when a script is added or removed, when what a Back up leaves out changes (`lib/Plan.ps1`,
  `linux/plan.py`), or
  when the Ready check (`lib/Ready.ps1`, read through `lib/Probe.ps1`, with `Test-WipeReady.ps1`
  its command line, and `linux/ready.py` on Linux) checks something new, or when what a restore asks of the user changes
  (`Restore.ps1`'s steps and messages, `Restore-Backup.ps1`, the page's to-do list), such as a
  step that stops for a restart or a to-do item the page finishes with a button.
- `CHANGELOG.md`: one dated section per version a merge mints, stamped by the release workflow's
  `scripts/stamp-changelog.mjs` after the merge (`docs/agents/releases.md`). `frozen`: no branch
  writes its sections.
- `changelog.d/README.md`: the fragment format and how fragments are stamped, for whoever writes
  one. Update when the fragment rules in `scripts/check-changelog.mjs` or the stamping in
  `scripts/stamp-changelog.mjs` change.
- `changelog.d/*.md`: each branch's changelog fragment (every file there but the README), stamped
  into `CHANGELOG.md` after its merge and checked by the `changelog` CI job. `ship-owned`, like the
  `VERSION` file.
- `GLOSSARY.md`: the project's language, one tight definition per term with the words to avoid,
  and no implementation detail. Update when a term is settled or renamed while designing a change.
- `docs/brand/README.md`: the brand in short (the mark, the colours, type and spacing, the line
  icons, the words) and where each lives in the repository, beside the kit's own files (the guide
  PDF, the identity and interface SVGs, the tokens and the campaign images). Update when the mark
  (`ui/favicon.svg`), the page's colour variables or `ICONS` in `ui/index.html` change, or a
  campaign image is replaced.
- `docs/brand/campaign/copy.md`: the brand kit's campaign copy and editorial notes, as the kit
  wrote them. `frozen`: a new kit replaces it whole.
- `docs/research/*.md`: research notes, their sources and the limits of the evidence.
  Update when a new observation changes what Hopover can safely rely on.
- `docs/adr/*.md`: architecture decision records, one decision each with the reason it was made.
  When to add one, its format, and what to do when the code moves on from one follow the shared
  `domain-modeling` skill's `.agents/skills/domain-modeling/ADR-FORMAT.md`. The `status:` front
  matter of the first three predates that format: new ADRs carry none, and those three keep theirs
  until one is replaced.
- `AGENTS.md`: guidance for every coding agent: the layout, the private companion, the rules for
  changes, the commands, the development flow and the agent skills. Update when a command, a
  folder or a cross-file rule (plan keys, the groups in `catalog/groups.json`, the page API
  contract in `tests/api-cases.json`, PowerShell 5.1 traps, `.gitattributes` line endings)
  changes, or when either generated hook configuration changes (`.claude/settings.json` and
  `.codex/hooks.json`). `scripts/sync-agents.mjs` writes both configurations and the `shared:`
  blocks in `AGENTS.md`. Never edit the generated blocks here.
- `CLAUDE.md`: imports `AGENTS.md` for Claude Code. `owner-only`.
- `docs/agents/*.md`: settings the shared skills read. Update when this repository's process
  changes, or the `main` ruleset's required checks do (`open-pr.md` lists them).
- `docs/agents/merging.md`: previewing a branch's release, then from open PR to tagged release.
  Update when a merge or release lesson is learned that no check enforces, or `release.yml`,
  `site.yml` (the website's deploy, which the release run calls), `.github/build-release-zip.sh`
  or the walk and dry run of `scripts/stamp-changelog.mjs` change.
- `docs/agents/dependabot.md`: what reviewing a Dependabot pull request takes here, read by the
  `dependabot` skill. Update when `.github/dependabot.yml`, `pyproject.toml`'s dev group, a
  workflow's toolchain pins or install steps, the pinned PowerShell modules or the pinned 7-Zip
  (`lib/7zip.json`, with its notice `lib/7zr-license.txt`) change.
- `docs/agents/test-proof.md`: how the `test-prover` skill runs one test on its own here. Update
  when a test runner, a test folder or a test command changes.
- `.agents/skills/**`: installed skills, listed in `skills-lock.json`. `frozen`: a reinstall
  overwrites them, and `scripts/check-skills.mjs` fails on an edited copy.

## Drift probes

- Scripts and their parameters in `README.md`: the `param()` blocks of the root `*.ps1` files and
  `restore-linux.sh --help`, and the header comment of `hopover.sh` with
  `python3 linux/hopover_server.py --help`.
- Restore steps in `README.md`: `STEPS` in `linux/restore_linux.py`.
- Configuration in `README.md`: `config.example.json`, and `Get-ConfigDefaults` and
  `Get-Options` in `lib/Common.ps1` (where options are read from, and in what order).
- Hopover's page in `README.md` (Back up, its groups and Customize, Check I'm ready, Restore and
  its to-do list, background jobs, the token): `tests/api-cases.json`, `Hopover.ps1`,
  `lib/Jobs.ps1`, `lib/Plan.ps1`, `lib/Ready.ps1`, `lib/Probe.ps1` (Back up's suggested places
  to save), `Get-BackupSearchPlaces` in `lib/Backup.ps1` (where Restore looks),
  `Get-SyncedBackupFolder`, `Get-DropboxFolders` and `Get-ProtonDriveFolders` in `lib/Common.ps1` (the `Hopover Backups`
  folder and Dropbox and Proton Drive folders both of them use), `Restore-Backup.ps1`, `lib/Todo.ps1`,
  `lib/Picker.ps1` (its dialogs) and `MSG` in `ui/index.html`; on Linux,
  `linux/hopover_server.py` (its search places, file and folder dialogs and folder browser),
  `linux/probe.py` (Back up's suggested places to save, and the drive and Dropbox folders Restore
  searches too), `linux/scan.py`, `linux/plan.py`, `linux/backup_job.py`, `linux/restore_job.py`
  and `linux/todo.py`.
- The Ready check on Linux in `README.md` (`ready.py`): `python3 linux/ready.py --help`, and the
  rules in `linux/ready.py` and `system_probe` in `linux/probe.py`.
- Groups in `README.md`, `AGENTS.md` and `GLOSSARY.md`: `catalog/groups.json`.
- CI jobs and their commands in `AGENTS.md` and `docs/agents/open-pr.md`:
  `.github/workflows/ci.yml`.
- Dev tools in `docs/agents/dependabot.md`: `pyproject.toml` and `tests/Invoke-PowerShellChecks.ps1`.
