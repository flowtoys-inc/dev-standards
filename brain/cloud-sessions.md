# Claude Code cloud sessions

How a [Claude Code cloud session](https://code.claude.com/docs/en/claude-code-on-the-web)
(claude.ai/code) gets ready to run this repo's checks, what it can't do,
and what was measured.

## The checks

These are the steps of the `actionlint` job in
[`.github/workflows/ci.yml`](../.github/workflows/ci.yml), plus the tests
for the setup script itself. All of them run in a cloud session.

| Check | Command | Needs |
|---|---|---|
| Workflow lint | `actionlint` | actionlint, at the version and SHA-256 `ci.yml` pins; shellcheck, which it runs over `run:` blocks |
| Shell lint | `shellcheck scripts/*.sh` | shellcheck |
| PR-check tests | `scripts/test-pr-checks.sh` | git |
| Cloud-setup tests | `scripts/test-cloud-setup.sh` | nothing extra; CI doesn't run it yet |
| PR title and secret scan | `git fetch origin main:refs/remotes/origin/main`, then `scripts/pr-checks.sh --title "<the PR title>"` | TruffleHog, at the version `scripts/pr-checks.sh` pins; the base branch, which a session's clone may lack |

## Environment settings

Create one environment for this repo in the cloud environment menu:

| Setting | Value |
|---|---|
| Name | `dev-standards` |
| Network access | **Limited**, with **Allow package managers** ticked |
| Allowed domains | none |
| Environment variables | none |
| Secrets | none |
| Setup script | the one below |

No extra domain is needed: apt (`archive.ubuntu.com`,
`security.ubuntu.com`) and the release downloads (`github.com`,
`release-assets.githubusercontent.com`) are in the default list.

Setup script, to paste:

```bash
#!/bin/bash
# dev-standards: find the clone and run its scripts/cloud-setup.sh.
# It usually starts in the folder above the clone. It always exits 0, so
# a failed install never keeps a session from starting; the SessionStart
# hook retries.
for dir in "$PWD/dev-standards" "$PWD"; do
  if [ -x "$dir/scripts/cloud-setup.sh" ]; then
    "$dir/scripts/cloud-setup.sh" || echo "cloud-setup failed; the session hook retries"
    break
  fi
done
exit 0
```

The setup script is a head start, not a requirement. In any other
environment with the default network, the hook below does the same work
at the first session start.

## How a session gets ready

1. **A new container:** the environment's setup script runs as root after
   the clone, and calls `scripts/cloud-setup.sh`. The result is cached.
2. **Every session start and resume:** the `SessionStart` hook in
   [`.claude/settings.json`](../.claude/settings.json) runs
   `scripts/cloud-setup.sh --session`. It installs whatever is missing,
   for example after a branch bumps a pin, and takes about a second when
   nothing is. It does nothing outside a cloud session
   (`CLAUDE_CODE_REMOTE` isn't `true`), and it always exits 0: a failed
   step is named in its output and the session still starts.

What `scripts/cloud-setup.sh` installs:

| Tool | Version from | Source | Verified against |
|---|---|---|---|
| shellcheck | not pinned; CI uses the runner image's | apt | apt's signatures |
| actionlint | `ACTIONLINT_VERSION` in `ci.yml` | its GitHub release | `ACTIONLINT_SHA256` in `ci.yml` |
| TruffleHog | `TRUFFLEHOG_IMAGE` in `scripts/pr-checks.sh` | its GitHub release | the release's own checksum list; the repo pins none |

- Binaries are kept in `/usr/local/lib/cloud-setup/<tool>-<version>/` and
  linked into `/usr/local/bin`, so a non-login shell finds them.
- Bump a version in the file that pins it. The script holds no second
  copy, and installs the new one at the next session start.
- It doesn't copy the rules to `~/.claude/CLAUDE.md`: this repo's own
  `CLAUDE.md` is the rules, and a session in the clone loads it. A copy
  of `main` would also contradict a branch that edits them.
- With no clone in reach it installs only shellcheck and leaves the
  pinned tools to the hook.

## What a cloud session can't do

- **Run the reusable workflows.** `actionlint` checks their syntax, not
  their behaviour. A change to `pr-checks.yml`, `rust-ci.yml` or
  `release-please.yml` is only proven by a run on GitHub.
- **Match the CI runner exactly.** CI runs on `ubuntu-26.04` with that
  image's shellcheck. The session is Ubuntu 24.04 with shellcheck 0.9.0
  from apt, so the two can disagree. Check CI before merging.
- **Use Docker.** The daemon isn't running, so the Docker fallback in
  `scripts/pr-checks.sh` can't be tried. Its test stubs it.
- **Read the PR title through `gh`.** `gh pr view` needs GraphQL, which a
  session's GitHub access refuses, so `scripts/pr-checks.sh` falls back
  to the newest commit's subject. Pass `--title`.
- **Find the base branch without a fetch.** A session started on a branch
  other than `main` clones only that branch: there is no `origin/main`
  and no `origin/HEAD`. `scripts/pr-checks.sh` then stops with "can't
  find the base branch" before it scans. Fetch it first:
  `git fetch origin main:refs/remotes/origin/main`.
- **Verify a found credential.** TruffleHog checks a finding against the
  service it belongs to, and Limited network refuses most hosts. Expect
  such a finding to be reported as unknown. Not observed: no scan here
  has found anything.
- **Merge, release or change settings.** Those need a person's go-ahead,
  as `CLAUDE.md` says.

The repo needs no hardware, no macOS and no secrets, so nothing is lost
there.

## Observed

2026-12-25, in a cloud session on Ubuntu 24.04.5, x86-64, 4 CPUs, as root,
Limited network with package managers:

| What | Result |
|---|---|
| `scripts/cloud-setup.sh` from nothing | 10.9 s the first time, 7.2 s after removing the tools and running again |
| `scripts/cloud-setup.sh` with everything installed | 1.1 to 1.4 s |
| `scripts/cloud-setup.sh --session` with everything installed | 1.1 to 1.3 s |
| Installed | shellcheck 0.9.0, actionlint 1.7.12, TruffleHog 3.100.1; 42 MB under `/usr/local/lib/cloud-setup` |
| `actionlint` | passed, under 0.1 s |
| `shellcheck scripts/*.sh` | passed, 0.3 s |
| `scripts/test-pr-checks.sh` | all 27 passed, 0.3 s |
| `scripts/test-cloud-setup.sh` | all 31 passed, 0.4 s |
| `scripts/pr-checks.sh --title …` | title ok, secret scan ok |

The same day, a new session in the `dev-standards` environment, started
on this branch:

| What | Result |
|---|---|
| Tools at session start | all three already installed and linked; the environment's setup script had run |
| `SessionStart:startup` hook | fired, "ready after 0s", nothing to install |
| `scripts/cloud-setup.sh` | 0.8 s |
| `actionlint`, `shellcheck scripts/*.sh` | passed |
| `scripts/test-pr-checks.sh`, `scripts/test-cloud-setup.sh` | 27 and 31 passed |
| `scripts/pr-checks.sh --title …` | exit 2 at first: no `origin/main` in the clone. After `git fetch origin main:refs/remotes/origin/main` (0.5 s): title ok, scan ok, 2 commits, 0 findings, 1.6 s |

- **Hosts the proxy refused:** none that the script or a check asked for.
  At session start it refused the hosts of several MCP connector plugins
  that the account has installed. This repo uses none of them.
- **shellcheck versions disagree.** For install functions that were only
  called through another function's `"$@"`, 0.9.0 here reported SC2317,
  and the newer shellcheck on the `ubuntu-26.04` runner reported SC2329
  instead, which failed CI on the first push while the session's run
  passed. `scripts/cloud-setup.sh` now calls those functions by name, and
  both versions pass.
- **The container already had** git, curl, jq, tar and `gh`. It had no
  shellcheck, actionlint or TruffleHog.
