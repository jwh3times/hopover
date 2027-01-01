# Dependabot

What reviewing a Dependabot pull request takes here, read by the `dependabot` skill in a session
and in the scheduled review. These facts apply to this repository only.

## Stack

Hopover itself has one runtime dependency, 7-Zip. On Windows it is 7-Zip's `7zr.exe`, which every Windows script
that makes, checks or restores a Backup runs from the `lib/7zr.exe` that the release zip, and the `Hopover` folder a Back up
leaves beside a Backup (on Linux, only when the Hopover it runs from has it), carry, or else downloads on first use
(`Get-SevenZip` in `lib/Backup.ps1`), pinned by version, URL and SHA-256 in `lib/7zip.json`. Dependabot does not
track it: it moves by hand, with the new release asset's digest, and `lib/7zr-license.txt` rebuilt from that
version's source (`tests/Backup.Tests.ps1` holds the notice to the pinned version). On Linux it is the distro's own `7zip` (or `p7zip`) package, which `linux/bootstrap.sh` installs (for `hopover.sh` and `restore-linux.sh`) and nothing pins. Otherwise the Windows scripts are Windows
PowerShell 5.1 and PowerShell 7 with built-in modules only, and the Python in `linux/` uses
Python's standard library on whatever `python3` the distro ships (3.10 and up). Dependabot updates
only the development tools and the workflows' actions.

- **Website tools** are pinned in `site/package.json` and its npm lockfile. Update them in
  reviewed PRs with `npm install --prefix site --save-dev --save-exact --ignore-scripts <package>@<version>`.
  Check the lockfile diff, typecheck both configs and run the website tests before merging.
  These packages stay out of the release zip.
- **uv, `/`:** `pyproject.toml` and `uv.lock` pin the dev group: `ruff` (lint and format) and
  `shellcheck-py` (the shellcheck binary). `python-minor-and-patch` groups minor and patch updates;
  each major is its own PR.
- **github-actions, `/`:** `actions-minor-and-patch`; each major is its own PR. Every action is
  pinned by commit SHA with its version in a comment.

PSScriptAnalyzer (1.25.0) and Pester (6.2.0) come from the PowerShell Gallery, which Dependabot
does not cover: their versions are pinned in `tests/Invoke-PowerShellChecks.ps1` and in `ci.yml`'s
install step, and move by hand, together.

`.github/workflows/ci.yml` runs four jobs, all required on `main`: `windows` (sets up uv, whose Python
runs `linux/backup.py` in `tests/Backup.Tests.ps1`, installs the two modules, then `tests/Invoke-PowerShellChecks.ps1` in Windows PowerShell 5.1 and in PowerShell 7,
then the page test, `node --test tests/page/`, in headless Edge on the Node in `.nvmrc`, uploading its screenshots, page text and server side (`<name>-server`) with `actions/upload-artifact` on a failure),
`linux` (the distro's `7zip` package, then `uv sync --frozen`, `ruff check`, `ruff format --check`, shellcheck, `bash -n` and
`python -m unittest discover -s linux/tests` on Python 3.15 from `.python-version`, a release zip built and checked
with `.github/build-release-zip.sh`, and the unit tests again on 3.10, the floor), `changelog`
(`node scripts/check-changelog.mjs`) and `agents` (the repository scripts, and the website's build tests, `node --test site/`, on the Node in `.nvmrc`).
`release.yml` runs on a push to `main` and stamps, tags and releases each merge, then calls
`site.yml`, which builds the website in `site/` (`site/build.mjs`, on the Node in `.nvmrc`) and
packages it with Vite and deploys the validated prebuilt Worker with `cf`, reading the Cloudflare token from
1Password with `1password/load-secrets-action`. No pull request runs `site.yml`,
so a bump to an action it uses first runs in the release after its merge (the `agents` job's
`node --test site/` tests the build, dry run, Worker settings and workflow without deploying).

## Review triggers

- **A ruff bump that moves its default rules or formatter style**: CI goes red on code the PR
  never touched. Read which rule or style changed before calling it a regression.

## Resolution

- **Toolchain.** Node from `.nvmrc` (26, the newest), Python from `.python-version` (3.15, the
  newest), and 3.10 for the floor's unit-test run (ruff's `target-version = "py310"` covers its
  syntax). If `uv python find 3.15` or `3.10` fails, run `uv python install` with that version.
- **uv** (`pyproject.toml`, `uv.lock`), from the repository root: `uv lock --check`, then
  `uv sync --frozen`.

## Where to look

- The `[tool.ruff]` sections of `pyproject.toml` (`select = ["E", "F", "I", "B", "UP", "SIM"]`,
  `target-version = "py310"`, the ignores with their reasons).
- The Python in `linux/` (`restore_linux.py`, `hopover_server.py` and the modules beside them), `linux/tests/`, and
  the shell scripts: `hopover.sh`, `linux/restore-linux.sh`, `linux/bootstrap.sh`, `linux/tests/check-hopover-sh.sh` and `.github/build-release-zip.sh`.
- The `with:` inputs in `ci.yml`, `release.yml` and `site.yml`.

## Grounding facts

- **Dependabot reads `.python-version` for the `uv` ecosystem and supports only recent Pythons**
  (3.10 to 3.15 on 2026-11-24). A pin below its range fails every `uv` update job before it reads a
  dependency, with `tool_version_not_supported`, and opens no PR: Hopover's first run did, on
  3.9. The 3.15 pin works: its first `uv` run, on 2026-11-25, concluded `success`. Check the
  `Dependabot Updates` runs when `uv` PRs stop arriving: a `success` that opens no PR means no
  update was due.

## Playbook

- **ruff bump:** run `uv run ruff check .` and `uv run ruff format --check .`; cite the rule or
  style change against `[tool.ruff]`. A formatter change is fixed in the same PR with
  `uv run ruff format .`, which must change no behaviour.
- **shellcheck-py bump:** run `uv run shellcheck hopover.sh linux/restore-linux.sh linux/bootstrap.sh linux/tests/check-hopover-sh.sh .github/build-release-zip.sh`; a new warning names its
  `SC` code, which the fix or a `# shellcheck disable=SCxxxx` comment with a reason addresses.
- **GitHub Actions major:** NEEDS EFFORT only when a removed or renamed input, or a changed default,
  reaches a `with:` input; name the step. The inputs in use: `actions/checkout` (`fetch-depth: 0`,
  `ref: main`, `token`), `actions/setup-node` (`node-version-file: .nvmrc`),
  `actions/upload-artifact` (`name`, `path`, `if-no-files-found: ignore`), `astral-sh/setup-uv`
  (none: uv reads `.python-version`), `actions/create-github-app-token` (`client-id`,
  `private-key`, `permission-contents: write`)
  and `1password/load-secrets-action` (no `with:` inputs: its `env` carries `OP_SERVICE_ACCOUNT_TOKEN` and the `op://` references, and its outputs, one per
  reference's variable name, carry the values; a major that changes outputs to environment
  variables by default breaks the deploy).
