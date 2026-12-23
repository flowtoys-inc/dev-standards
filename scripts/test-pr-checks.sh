#!/usr/bin/env bash
# Tests for pr-checks.sh. No network: the scan runs against a stub
# `trufflehog` that records its arguments and exits as told.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
checks="$here/pr-checks.sh"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
fails=0

ok() { echo "ok   $1"; }
bad() {
  echo "FAIL $1"
  fails=$((fails + 1))
}

# expect <exit code> <name> <command...>
expect() {
  local want="$1" name="$2" got=0
  shift 2
  "$@" >"$work/out" 2>&1 || got=$?
  if [ "$got" = "$want" ]; then ok "$name"; else
    bad "$name (exit $got, wanted $want)"
    sed 's/^/     /' "$work/out"
  fi
}

# check <name> <command...>: passes when the command succeeds
check() {
  local name="$1"
  shift
  if "$@"; then ok "$name"; else bad "$name"; fi
}

# A repo with a base branch and two commits beyond it.
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid
export GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid
repo="$work/repo"
git init -q -b main "$repo"
cd "$repo"
git commit -q --allow-empty -m "chore: start"
base_sha="$(git rev-parse HEAD)"
git update-ref refs/remotes/origin/main "$base_sha"
git switch -q -c feat/x
git commit -q --allow-empty -m "feat: one"
git commit -q --allow-empty -m "not conventional"

# Stub trufflehog, and no gh, so the title falls back to the commit subject.
bin="$work/bin"
mkdir -p "$bin"
cat >"$bin/trufflehog" <<EOF
#!/bin/sh
echo "\$@" >"$work/args"
exit "\${STUB_EXIT:-0}"
EOF
chmod +x "$bin/trufflehog"
# Only git from wherever it lives, so a real trufflehog or gh beside it stays out.
tools="$work/tools"
mkdir -p "$tools"
ln -s "$(command -v git)" "$tools/git"
export PATH="$bin:$tools:/usr/bin:/bin"

t() { "$checks" --no-scan --title "$1"; }
expect 0 "title: plain type" t "fix: keep brightness after a power cycle"
expect 0 "title: scope" t "build(deps): bump the actions group"
expect 0 "title: breaking" t "feat!: drop the old packet"
expect 0 "title: scope and breaking" t "feat(radio)!: new sync packet"
expect 1 "title: no type" t "Keep brightness after a power cycle"
expect 1 "title: unknown type" t "feature: add a thing"
expect 1 "title: no space after colon" t "fix:thing"
expect 1 "title: empty subject" t "fix: "
expect 1 "title: capitalised type" t "Fix: thing"
expect 1 "title: falls back to the newest commit subject" "$checks" --no-scan

expect 0 "scan: clean" "$checks" --no-title
if grep -q -- "--since-commit $base_sha" "$work/args" &&
  grep -q -- "--results=verified,unknown" "$work/args" &&
  grep -q -- "--fail" "$work/args" &&
  grep -q -- "file://" "$work/args"; then
  ok "scan: covers the commits since the base, verified and unknown"
else
  bad "scan: wrong arguments: $(cat "$work/args")"
fi
STUB_EXIT=183 expect 1 "scan: a finding fails" "$checks" --no-title
expect 1 "scan runs even when the title fails" "$checks" --title "bad title"
check "scan: ran after a bad title" test -s "$work/args"

rm -f "$work/args"
git switch -q main
expect 0 "scan: nothing beyond the base" "$checks" --no-title
check "scan: skipped with no new commits" test ! -e "$work/args"
git switch -q feat/x

expect 0 "scan: --base overrides" "$checks" --no-title --base HEAD~1
check "scan: --base sets the start" grep -q -- "--since-commit $(git rev-parse HEAD~1)" "$work/args"

expect 0 "hook: installs" "$checks" --install-hook
hook="$repo/.git/hooks/pre-push"
check "hook: is executable" test -x "$hook"
check "hook: runs the scan only" grep -q -- "--no-title" "$hook"
expect 0 "hook: reinstall is fine" "$checks" --install-hook
STUB_EXIT=183 expect 1 "hook: a finding blocks the push" "$hook"
printf '#!/bin/sh\nexit 0\n' >"$hook"
expect 1 "hook: won't overwrite someone else's" "$checks" --install-hook

expect 2 "unknown option" "$checks" --nope

# No trufflehog, and a Docker that isn't running.
printf '#!/bin/sh\nexit 1\n' >"$tools/docker"
chmod +x "$tools/docker"
PATH="$tools:/usr/bin:/bin" expect 2 "no scanner available" "$checks" --no-title

if [ "$fails" = 0 ]; then echo "all passed"; else
  echo "$fails failed"
  exit 1
fi
