# Merging

From an open pull request to a merged release. What CI runs is in `open-pr.md`; this file holds
the steps around a merge.

## Previewing a branch's release

`node scripts/stamp-changelog.mjs --dry-run` is exact only on `main`. It walks
`git rev-list --first-parent HEAD` back to the newest tag and makes every commit on that walk a
release of its own, and it reads each fragment as the commit that added it left it, never from the
working tree. Run on a branch, it differs from the merge in each of these ways:

- An uncommitted fragment shows nothing, and a fragment edited by a later commit shows its first
  text.
- Each of the branch's commits is a release of its own, oldest first, with its version computed
  from `VERSION` at that commit, so the versions run ahead of the one the merge mints. A merge of
  `main` into the branch is one more such release.
- A commit that added no fragment gets a `### Changed` bullet made from its subject. The merge has
  one section, holding every fragment the branch added, and gets a bullet from its PR title only
  when the branch added none.

For an exact preview, stamp a scratch merge of the committed branch into a fresh `main`, as the
release workflow will see it. From the repository root:

```bash
git fetch origin
git worktree add --detach ../hopover-preview origin/main
git -C ../hopover-preview merge --no-ff --no-edit <branch>
node ../hopover-preview/scripts/stamp-changelog.mjs --dry-run
git worktree remove --force ../hopover-preview
```

It prints one section, with the version the merge mints if no other PR merges first. It needs the
network, to fetch the tags it counts from; with no fragment, its bullet is the scratch merge's
`Merge branch` subject, not the PR title. A merge on `main` still waiting for its stamp shows as a
section of its own, and a merge that conflicts means the branch needs `main` first.

## Before merging

- **Bound every wait on checks.** A check can stay `pending` in `gh pr checks` after its job
  finished, so `gh pr checks --watch` can hang. When the run reads `completed` and one check is
  still pending, read the job directly (`gh api repos/jwh3times/hopover/actions/jobs/<id>`): merge
  when it has a `conclusion` of success and the PR's `mergeStateStatus` is `CLEAN`.
- **`BLOCKED` with every check green is usually a new CodeQL alert.** The `main` ruleset blocks a
  merge on any new alert (errors and warnings, or medium security severity and up), and neither
  `gh pr view` nor GraphQL says why. Query the PR's head ref:
  `gh api "repos/jwh3times/hopover/code-scanning/alerts?ref=refs/pull/<N>/head&state=open"`. A job
  with no `permissions:` of its own, in a workflow with no top-level block, raises
  `actions/missing-workflow-permissions`; every workflow sets one, so a new workflow needs it too.
- **No open alert either: check that CodeQL ran on the head at all.** The ruleset also waits for an
  analysis that never started, which [A missing CodeQL run](#a-missing-codeql-run) tells apart from
  a pending or failed one.
- **CodeQL judges data by its key's name, test fixtures included.** A Python test fixture that
  read a list from a JSON key named `SecretNames` and wrote it back to a file raised a high
  `py/clear-text-storage-sensitive-data` alert, though the values were only variable names, and
  the PR stayed blocked until the fixture wrote its JSON from a literal list. In tests, build
  fixture JSON from literals; don't read a value out of a `Secret*`, `password` or `token`-named
  key and write it to a file. Code meets it too: `linux/backup.py` wrote `hopover.json`'s
  `includesPasswordsAndKeys`, a true-or-false flag, from a parameter named `passwords_and_keys`
  and a call to `has_secrets()`, and raised the same alert, until both were renamed
  (`keys_included`, `carries_keys`). A flag's name says what it holds without `password` or
  `secret` in it.

### A missing CodeQL run

CodeQL runs from the repository's default setup, so no workflow file here starts it, and
sometimes it never starts for a push. The four CI jobs pass, no alert is open, and the PR still
can't merge. Once CI has finished on the head, read these (`<N>` is the PR):

```bash
gh pr view <N> --json headRefOid,isCrossRepository
gh api repos/jwh3times/hopover/compare/main...<headRefOid> --jq .behind_by
gh api repos/jwh3times/hopover/code-scanning/default-setup --jq .state
gh api "repos/jwh3times/hopover/actions/runs?head_sha=<headRefOid>" --jq '.workflow_runs[] | "\(.path) \(.status) \(.conclusion)"'
gh api "repos/jwh3times/hopover/code-scanning/analyses?ref=refs/pull/<N>/head" --jq '.[] | "\(.commit_sha) \(.category)"'
```

On the `head` ref, an analysis counts only when its `commit_sha` is the head's: an earlier commit's
doesn't. Read the analyses again with `refs/pull/<N>/merge` before calling them missing; one there
carries the test merge's sha, not the head's. The run to look for is
`dynamic/github-code-scanning/codeql`:

| The head has | It is | Do |
| --- | --- | --- |
| that run, not `completed` | a pending scan | Wait, with a bound. |
| that run, `completed` without `success` | a failed scan | Read its log. A new commit isn't the fix. |
| that run, `success`, and an open alert | an alert | Report it and stop. A fix changes the branch, and only the user may dismiss it. |
| no such run, and no analysis on either ref | a missing run | The steps below. |

The `CodeQL` check only hints at a missing run: it was absent on #160, and neutral with the title
"3 configurations not found" on #161. A neutral check doesn't read as red, so don't take it for a
pass.

For a missing run, when `isCrossRepository` is `false` and default setup is `configured`, try one of
these, once:

- **Behind `main`** (`behind_by` above 0): catch the branch up (`gh pr update-branch <N>`), which it
  needs anyway. That started the scan on #161.
- **Up to date** (`behind_by` 0): stop and ask the user to approve an empty commit on the branch.
  Here an approval to merge doesn't cover it. On #160 one (`git commit --allow-empty`, then a plain
  push) started the scan.

Then wait for fresh checks on the new head, CI and CodeQL both: the old head's results don't carry
over. Each retry worked once, so neither is certain. If the new head has no run either, stop and
report it: don't go on to the other retry, and never get past the block with `--admin` or by
changing the ruleset or the CodeQL setup. If default setup isn't `configured`, stop and report that
too.

A PR from a fork (`isCrossRepository` is `true`) is a different case: default setup never analyzes
one, so neither step starts a scan. Follow the `land` skill's step for a `blocked` fork PR.

## Merging several PRs

- **Independent PRs can merge in any order.** Each branch writes its own
  `changelog.d/<branch-slug>.md` fragment ([ADR 0001](../adr/0001-stamp-changelog-on-tag.md)).
  The release workflow names the version and updates `CHANGELOG.md`.
- **Merge stacked PRs parent first.** Once the parent lands, retarget the child to `main` if needed.
  Run `gh pr view <n> --json baseRefName,closingIssuesReferences,body`. Check that the base is
  `main` and that every issue the child should close appears in `closingIssuesReferences`.
  If a link is missing despite a correct closing keyword, update any stale stack note in the
  PR body that still describes the old base or pending parent. Run the same query again and
  verify the link before merging.
- **Wait for the stamp before updating the next branch.** About a minute after each merge, the
  release workflow's `tag` job pushes a `chore(release): v<x.y.z> [skip ci]` commit that moves
  `main` again. Updating earlier can cost a second branch update and CI run.
- **Bring the next branch up to date.** `main` requires this and the repository disables auto-merge.
  If the PR is `BEHIND`, run `gh pr update-branch <n>`. Recheck the required checks and
  `mergeStateStatus` as described [above](#before-merging). Once the PR is `CLEAN` and the
  checks pass, merge with `gh pr merge <n> --merge`.

## After the merge

**Find the release run by commit.** Select the `Release` run whose `headSha` is the merge commit
(`gh run list --workflow release.yml --json databaseId,headSha,status,conclusion`); right after a
merge, `--limit 1` can return the previous one. Its `tag` job stamps the merge's section into
`CHANGELOG.md`, deletes its fragment, builds and checks `hopover-<version>.zip` with the
`7zr.exe` the tag's `lib/7zip.json` pins (`.github/build-release-zip.sh`), pushes the stamp commit
as the release App's bot, tags the merge commit, creates the GitHub Release and attaches the zip.
Confirm with
`git tag --points-at <merge commit>`: the tag is on the merge, not on `main`'s new tip. Its `site`
job (`Website`, `.github/workflows/site.yml`) then builds the website from `main`'s `site/` for the
newest Release and deploys it as a Cloudflare Worker; it runs after every `tag` that succeeds, even
one that released nothing.

The Website job runs `cf build` with Vite and `cf deploy --prebuilt --dry-run` before
loading the Cloudflare credentials. Only the final `cf deploy --prebuilt` publishes.
For the first release after changing this pipeline, verify that both `https://hopover.dev`
and `https://www.hopover.dev` offer the new zip. Compare the response headers on the page
and a font with `site/_headers`. Check that the Worker still has only those two Custom
Domains and that workers.dev and preview URLs remain disabled. A dry run cannot verify live responses.

- **A run that ends "main moved during this run" is not a failure**: the run queued behind it
  releases both merges. Any other `tag` job that fails before its push leaves its merges untagged
  until a later run succeeds, so re-run it once the cause is fixed.
- **A `tag` job that fails at "Create GitHub Releases" has already pushed the tags and the stamp
  commit.** A re-run finds every merge tagged and skips that step, so it doesn't create the missing
  Release or attach its zip. Report which tags have no Release.
- **A run that fails building the zip has pushed nothing.** A `build-release-zip:` error, such as a
  downloaded `7zr.exe` whose SHA-256 isn't the pinned one, stops the run before any tag or stamp
  commit is pushed, so nothing is published.
- If **Load the release App's key from 1Password** fails, read that step's error.
  - A `5xx` server error can be temporary. The
    [first attempt at v0.31.1](https://github.com/jwh3times/hopover/actions/runs/51142660016/attempts/1)
    logged "Authenticated with Service account." before reporting `(502)`. Confirm that
    **Stamp the changelog and push the tags** was skipped and nothing was pushed. If you
    can't confirm that, stop and report it. Run `node .github/release-app-key.mjs check`
    where `op` can read the Hopover vault. Only if it passes, re-run the failed job once
    with `gh run rerun <id> --failed`. If the check or the re-run fails, stop and report it.
  - Without a server error, check for a missing `OP_SERVICE_ACCOUNT_TOKEN` in the `release`
    environment, a missing `op://Hopover/Release App/credential` item or a service account
    that can't read the Hopover vault.
- **A release App token that fails to mint** stops the run before the push. Check the
  `RELEASE_APP_CLIENT_ID` variable, the key at `op://Hopover/Release App/credential` and the
  App's installation on this repository. `node .github/release-app-key.mjs check` verifies that
  the stored key signs in as the App. Use the script's `store` command to save a new key.
- **A stamp push rejected with `GH013`** means a rule the App cannot bypass now applies to
  `main`. Its protection lives only in rulesets, with the App as the `Main branch rules`
  bypass actor.
- **If `site` fails, check whether Create GitHub Releases ran.** If it succeeded, the tag,
  stamp commit and Release are out, though the website may still offer the previous zip.
  If it was skipped, this run published no Release. Report the failure. Once the cause is
  fixed, the user can re-run the failed job or run `Website` by hand
  (`gh workflow run site.yml --ref main`) to deploy the newest Release.
- **Load the Cloudflare token from 1Password** uses the same action as the release key step.
  A `5xx` can happen here too, though none has been seen in this step. Leave any re-run of
  `site` to the user because it deploys the website. Without a server error, check the
  `op://Hopover/Cloudflare deploy/credential` and `account id` fields and the service account's
  access to the Hopover vault.
- A `site` job that ends with the notice "No OP_SERVICE_ACCOUNT_TOKEN in the site
  environment" passed and deployed nothing because the `site` environment lacks the 1Password
  service account's token. One that fails at "Build the site for the latest release" with
  "No SITE_URL variable" needs the site's address
  in the `site` environment's `SITE_URL`. One that fails at "Deploy to Cloudflare Workers" with
  an authentication error has a token without Account > Workers Scripts > Edit, or without
  Zone > Workers Routes > Edit on `hopover.dev`, which the Custom Domains need.
- **The stamp commit runs no workflow.** Its `[skip ci]` keeps CI and `Release` off it, so its
  CodeQL analysis is the only run it shows. The website deploys from the release run's `site` job,
  never from a push of its own.

## Release workflow

`release.yml`

## Deploys

none: a merge starts only the release workflow's own run, whose jobs cover the tag, the GitHub
Release and its zip (`tag`) and the website's deploy to its Cloudflare Worker (`site`).
