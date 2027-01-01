# Open PR

## Fast checks

- Repo root: `uv sync --frozen`, only when `pyproject.toml` or `uv.lock` changed (it installs the
  pinned ruff and shellcheck the next entries run).
- Repo root: `uv run ruff format --check .`, only when a `*.py` file or `pyproject.toml` changed,
  fixed by `uv run ruff format .`.
- Repo root: `uv run ruff check .`, only when a `*.py` file or `pyproject.toml` changed.
- Repo root: `uv run shellcheck hopover.sh linux/restore-linux.sh linux/bootstrap.sh linux/tests/check-hopover-sh.sh .github/build-release-zip.sh`,
  then `for f in hopover.sh linux/restore-linux.sh linux/bootstrap.sh linux/tests/check-hopover-sh.sh .github/build-release-zip.sh; do bash -n "$f"; done`,
  only when a `*.sh` file changed.
- Repo root: `uv run python -m unittest discover -s linux/tests`, only when `linux/`, `catalog/`,
  `tests/api-cases.json`, `tests/ready-cases.json` or `ui/index.html` changed
  (`linux/tests/test_api.py` runs the API cases against the Linux page server and checks the page's
  string table; its server tests skip on Windows, and CI's `linux` job runs them;
  `linux/tests/test_ready.py` runs the Ready check's shared cases, and
  `linux/tests/test_restore_linux.py` reads the catalog).
- Repo root: `uv run --isolated --no-project --python 3.10 python -m unittest discover -s linux/tests`,
  with the same condition: the unit tests on the 3.10 floor, without touching the project's venv.
- Repo root, from a native PowerShell prompt:
  `powershell -NoProfile -File tests/Invoke-PowerShellChecks.ps1`, only when a `*.ps1`
  or `*.psd1` file, `linux/backup.py`, `catalog/`, `tests/api-cases.json`, `tests/ready-cases.json`
  or `ui/` changed (parse, PSScriptAnalyzer and Pester in Windows PowerShell 5.1;
  `tests/Backup.Tests.ps1` opens a Backup with `linux/backup.py`, so it needs `uv` on `PATH`,
  `tests/Api.Tests.ps1` runs the API cases and checks the page's string table,
  `tests/Ready.Tests.ps1` runs the Ready check's shared cases, `tests/Plan.Tests.ps1` reads the
  catalog, and `tests/Icons.Tests.ps1` checks the mark in `ui/`).
- Repo root, from the same prompt: `pwsh -NoProfile -File tests/Invoke-PowerShellChecks.ps1`,
  with the same condition, in PowerShell 7. If either run cannot find `Get-FileHash`, follow
  [Windows module discovery](test-proof.md#windows-module-discovery) before retrying.
- Repo root: `node --test tests/page/`, only when a `*.ps1` file, `ui/` or `tests/page/` changed
  (the page in headless Microsoft Edge against a scratch `Hopover.ps1` started in Windows
  PowerShell 5.1; it skips without Edge, and on a failure leaves a screenshot, the page's text and
  the server's side, `<name>-server` with `state.json`, the jobs' records and events, the copy
  markers, `todo.json` and the logs, in `HOPOVER_PAGE_ARTIFACTS`, default `%TEMP%\hopover-page`).
- Repo root: `node scripts/sync-agents.mjs --check`, fixed by `node scripts/sync-agents.mjs`,
  committing both sides.
- Repo root: `node scripts/check-skills.mjs`, fixed by re-running the install commands in the
  `shared-skills` block of `AGENTS.md`.
- Repo root: `node scripts/lint-agent-neutrality.mjs`.
- Repo root: `node scripts/check-docs.mjs`.
- Repo root: `node --test "scripts/*.test.mjs"`, only when `scripts/` changed.
- Repo root: `npm ci --prefix site --ignore-scripts`, `npm run typecheck --prefix site`, then
  `node --test site/` when `site/`, `.github/workflows/site.yml` or `.github/workflows/ci.yml`
  changed. The fixture release goes through Vite and a credential-free prebuilt dry run.
- Repo root: `node --test .github/`, only when `.github/release-app-key*.mjs` changed (the release
  App key script).

The PowerShell entries need Windows for 5.1, and PSScriptAnalyzer 1.25.0 and Pester 6.2.0
installed in each edition (`tests/Invoke-PowerShellChecks.ps1`). CI runs every entry: the `windows`
job the two PowerShell ones and then the page test (on the Node in `.nvmrc`, uploading its
screenshots, page text and server side as the `hopover-page` artifact on a failure), the `linux` job the uv, ruff, shellcheck and unittest ones, and the
`agents` job the repo-root scripts on every run, the script tests and the website tests included. The `changelog` job runs
the `Changelog check` on every pull request, Dependabot's included. The one CI-only check is the
`linux` job's `Release zip` step, which builds and checks a release zip from the commit with
`.github/build-release-zip.sh` (it downloads the pinned `7zr.exe`).

The `Main branch rules` ruleset on `main` requires a PR (merge commits only, review threads
resolved), the `windows`, `linux`, `agents` and `changelog` checks passing on a branch up to date
with `main`, and CodeQL code scanning (`gh api repos/jwh3times/hopover/rules/branches/main`).
