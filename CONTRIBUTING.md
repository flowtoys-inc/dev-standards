# Contributing to flowtoys repositories

This is the short version of the rules in [`CLAUDE.md`](CLAUDE.md), for
anyone working on a flowtoys-inc repo, with or without an AI assistant.
Each repo's own README says how to build and test it.

## Making a change

1. **Branch** off the default branch, named `feat/…`, `fix/…`, `docs/…`,
   `chore/…`, `ci/…` or `build/…`. Never push straight to the default
   branch.
2. **Open a pull request** with a [Conventional Commit](https://www.conventionalcommits.org/)
   title, for example `fix: keep brightness after a power cycle`. Allowed
   types are `feat`, `fix`, `perf`, `refactor`, `docs`, `test`, `build`,
   `ci`, `chore` and `revert`. Add `!` for a breaking change, as in
   `feat!: …`.
3. **Wait for CI to go green.** GitHub won't block a red PR on our plan,
   so check before merging.
4. **Squash-merge.** The PR title becomes the commit message, and
   release-please uses it to pick the next version and write the
   changelog.

## Releases

Most repos use release-please, which keeps a release PR open. Merging it
updates `CHANGELOG.md`, tags `vX.Y.Z` and publishes a GitHub Release. A
repo with its own release scheme describes it in its docs; follow that
instead.

- With release-please, never edit the changelog or version files, or
  create version tags, by hand.
- Never move, delete or reuse a published release tag.
- Before releasing, check that the README matches what ships, and that
  every hardware-facing change in the changelog was tested on a real
  device.
- The release is done when users can get it, not when it's tagged. Follow
  the repo's `brain/RELEASING.md` to the end.

## Before you push

- Run the repo's formatter, linter and tests. The README lists the
  commands.
- Add or update tests with every change. Fixing a bug starts with a test
  that fails.
- For firmware that touches LEDs, motion, radio, battery, flash or
  timing, test on a real device. Say in the PR what you flashed and what
  you saw.
- Never commit secrets. In a private repo nothing on GitHub scans for
  them or checks the PR title, so run
  [`scripts/pr-checks.sh`](README.md#pr-checks-on-your-own-machine)
  before each push. Public repos are scanned on every PR.

## CI costs real money

Private repos share 2,000 GitHub Actions minutes a month, and a macOS
minute counts as about ten. A workflow change needs an estimate of its
minutes in the PR. Ask before adding macOS or Windows jobs.

## Hardware repos

- Use the KiCad version pinned in the README.
- Tag each board revision that goes to fab.
- Commit fab outputs only for tagged revisions, or attach them to the
  GitHub Release.
- Keep binaries in plain git. Git LFS is only for files over a few MB
  that you regenerate under the same name.
