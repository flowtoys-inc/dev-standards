#!/usr/bin/env bash
# The PR checks, run on your own machine: the PR title must be a
# Conventional Commit, and TruffleHog scans the branch's commits for
# secrets. It does what .github/workflows/pr-checks.yml does, without a
# billed runner minute, for private repos that leave that workflow off.
#
# Run it from inside the repo you're about to push:
#
#   path/to/dev-standards/scripts/pr-checks.sh                 # title + scan
#   path/to/dev-standards/scripts/pr-checks.sh --title "fix: …"
#   path/to/dev-standards/scripts/pr-checks.sh --install-hook  # scan on every push
#
# The title is --title, else the open PR's title (through gh), else the
# newest commit's subject. The scan covers the commits on HEAD that the
# base branch doesn't have. It needs `trufflehog` on PATH (for example
# `brew install trufflehog`), or a running Docker, which then runs the
# image pinned below.
set -euo pipefail

# Keep in step with the action pinned in .github/workflows/pr-checks.yml.
TRUFFLEHOG_IMAGE="trufflesecurity/trufflehog:3.100.1"
TYPES="feat|fix|perf|refactor|docs|test|build|ci|chore|revert"

title=""
base=""
check_title=1
check_scan=1
install_hook=0

usage() {
  sed -n '2,17p' "$0" | sed 's/^# \{0,1\}//'
  echo
  echo "Options: --title <text>  --base <ref>  --no-title  --no-scan  --install-hook"
}

while [ $# -gt 0 ]; do
  case "$1" in
    --title) title="${2:?--title needs a value}"; shift 2 ;;
    --base) base="${2:?--base needs a value}"; shift 2 ;;
    --no-title) check_title=0; shift ;;
    --no-scan) check_scan=0; shift ;;
    --install-hook) install_hook=1; shift ;;
    -h | --help) usage; exit 0 ;;
    *) echo "pr-checks: unknown option: $1" >&2; exit 2 ;;
  esac
done

root="$(git rev-parse --show-toplevel)"
cd "$root"

if [ "$install_hook" = 1 ]; then
  self="$(cd "$(dirname "$0")" && pwd)/$(basename "$0")"
  hook="$(git rev-parse --git-path hooks/pre-push)"
  if [ -e "$hook" ] && ! grep -q "pr-checks.sh" "$hook"; then
    echo "pr-checks: $hook already exists; add this line to it yourself:" >&2
    echo "  \"$self\" --no-title" >&2
    exit 1
  fi
  mkdir -p "$(dirname "$hook")"
  printf '#!/bin/sh\n# Secret scan before every push (dev-standards scripts/pr-checks.sh).\nexec "%s" --no-title\n' "$self" >"$hook"
  chmod +x "$hook"
  echo "pr-checks: installed $hook"
  exit 0
fi

failed=0

if [ "$check_title" = 1 ]; then
  if [ -z "$title" ] && command -v gh >/dev/null 2>&1; then
    title="$(gh pr view --json title --jq .title 2>/dev/null || true)"
  fi
  if [ -z "$title" ]; then
    title="$(git log -1 --format=%s)"
  fi
  if grep -Eq "^($TYPES)(\([^()]+\))?!?: [^ ]" <<<"$title"; then
    echo "pr-checks: title ok: $title"
  else
    echo "pr-checks: not a Conventional Commit title: $title" >&2
    echo "  expected <type>(<optional scope>): <subject>, type one of: ${TYPES//|/, }" >&2
    failed=1
  fi
fi

if [ "$check_scan" = 1 ]; then
  if [ -z "$base" ]; then
    base="$(git symbolic-ref -q --short refs/remotes/origin/HEAD || true)"
  fi
  if [ -z "$base" ]; then
    for candidate in origin/main origin/master; do
      if git rev-parse -q --verify "$candidate" >/dev/null; then
        base="$candidate"
        break
      fi
    done
  fi
  if [ -z "$base" ]; then
    echo "pr-checks: can't find the base branch; pass --base <ref>" >&2
    exit 2
  fi
  since="$(git merge-base "$base" HEAD)"
  count="$(git rev-list --count "$since..HEAD")"
  if [ "$count" = 0 ]; then
    echo "pr-checks: no commits beyond $base, nothing to scan"
  else
    # verified = a live credential; unknown = could not be checked, still wants eyes.
    args=(--since-commit "$since" --branch HEAD "--results=verified,unknown" --fail --no-update)
    scan=0
    if command -v trufflehog >/dev/null 2>&1; then
      trufflehog git "file://$root" "${args[@]}" || scan=$?
    elif command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1; then
      # A plain clone, so the scan also works from a linked worktree,
      # whose .git is a file pointing outside the mounted folder.
      tmp="$(mktemp -d)"
      trap 'rm -rf "$tmp"' EXIT
      git clone -q --no-hardlinks "$root" "$tmp/repo"
      git -C "$tmp/repo" checkout -q --detach "$(git rev-parse HEAD)"
      docker run --rm -v "$tmp/repo:/repo:ro" "$TRUFFLEHOG_IMAGE" \
        git file:///repo "${args[@]}" || scan=$?
    else
      echo "pr-checks: no trufflehog on PATH and no running Docker; install one (brew install trufflehog)" >&2
      exit 2
    fi
    if [ "$scan" = 0 ]; then
      echo "pr-checks: secret scan ok ($count commits since $base)"
    else
      echo "pr-checks: secret scan failed (trufflehog exit $scan)" >&2
      failed=1
    fi
  fi
fi

exit "$failed"
