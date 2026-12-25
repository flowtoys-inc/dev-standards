#!/usr/bin/env bash
# Gets a Claude Code cloud session (claude.ai/code) ready to run this
# repo's checks: actionlint, shellcheck and the script tests from
# .github/workflows/ci.yml, plus the TruffleHog that scripts/pr-checks.sh
# scans with. brain/cloud-sessions.md has the environment settings.
#
#   scripts/cloud-setup.sh            # the cloud environment's setup script
#   scripts/cloud-setup.sh --session  # the SessionStart hook (.claude/settings.json)
#
# Versions come from the files that pin them, so there is one place to
# bump: actionlint and its SHA-256 from ci.yml, TruffleHog from
# pr-checks.sh. shellcheck is pinned nowhere (CI uses the runner image's),
# so it comes from apt. Every step skips what is already done. Tools are
# linked into /usr/local/bin, which a non-login shell has on PATH. It
# needs no secret.
#
# With no argument it looks for the clone beside itself, in
# $CLAUDE_PROJECT_DIR, in the current folder and one level below it. With
# no clone it installs only shellcheck, and the hook does the rest. It
# exits 1 if a step failed.
#
# With --session it does nothing unless CLAUDE_CODE_REMOTE is true, and it
# always exits 0: a failed step is named and the session still starts.
set -euo pipefail

# Where tools go. Tests point this at a scratch folder.
PREFIX="${CLOUD_SETUP_PREFIX:-/usr/local}"
BIN="$PREFIX/bin"
STORE="$PREFIX/lib/cloud-setup"

mode=setup
case "${1:-}" in
  "") ;;
  --session) mode=session ;;
  -h | --help)
    sed -n '2,23p' "$0" | sed 's/^# \{0,1\}//'
    exit 0
    ;;
  *)
    echo "cloud-setup: unknown option: $1" >&2
    exit 2
    ;;
esac

if [ "$mode" = session ] && [ "${CLAUDE_CODE_REMOTE:-}" != "true" ]; then
  exit 0
fi

log() { echo "cloud-setup: $*"; }

is_clone() {
  [ -n "$1" ] && [ -f "$1/.github/workflows/ci.yml" ] && [ -f "$1/scripts/pr-checks.sh" ] &&
    [ -f "$1/scripts/cloud-setup.sh" ]
}

find_clone() {
  local dir self
  self="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." 2>/dev/null && pwd)" || self=""
  for dir in "$self" "${CLAUDE_PROJECT_DIR:-}" "$PWD" "$PWD"/*/; do
    dir="${dir%/}"
    if is_clone "$dir"; then
      echo "$dir"
      return 0
    fi
  done
  return 1
}

# as_root <command...>: this runs as root in a cloud session.
as_root() {
  if [ "$(id -u)" = 0 ]; then "$@"; else sudo -n "$@"; fi
}

fetch() { # fetch <url> <file>
  curl -fsSL --retry 3 --connect-timeout 20 --max-time 300 -o "$2" "$1"
}

require_amd64() {
  local arch
  arch="$(uname -m)"
  if [ "$arch" != x86_64 ]; then
    echo "the pinned download is for linux_amd64, and this is $arch" >&2
    return 1
  fi
}

# link_tool <name> <version> <file>: keep the binary under its version and
# point $BIN/<name> at it.
link_tool() {
  local name="$1" version="$2" file="$3" dir="$STORE/$1-$2"
  mkdir -p "$dir" "$BIN"
  install -m 0755 "$file" "$dir/$name"
  ln -sfn "$dir/$name" "$BIN/$name"
}

# has_version <name> <version>: the linked tool is this version and runs.
has_version() {
  [ "$(readlink "$BIN/$1" 2>/dev/null)" = "$STORE/$1-$2/$1" ] && "$BIN/$1" --version >/dev/null 2>&1
}

install_shellcheck() {
  if command -v shellcheck >/dev/null 2>&1; then
    log "shellcheck: already installed ($(shellcheck --version | sed -n 's/^version: //p'))"
    return 0
  fi
  export DEBIAN_FRONTEND=noninteractive
  # A third-party apt source that fails to refresh must not stop this.
  as_root apt-get update -qq || log "shellcheck: apt-get update reported errors; trying the install anyway"
  as_root apt-get install -y -qq --no-install-recommends shellcheck >/dev/null
  log "shellcheck: installed $(shellcheck --version | sed -n 's/^version: //p') from apt"
}

install_actionlint() {
  local ci="$clone/.github/workflows/ci.yml" version sha archive tmp
  version="$(sed -n 's/^ *ACTIONLINT_VERSION: *//p' "$ci" | head -n 1)"
  sha="$(sed -n 's/^ *ACTIONLINT_SHA256: *//p' "$ci" | head -n 1)"
  if [ -z "$version" ] || [ -z "$sha" ]; then
    echo "no ACTIONLINT_VERSION or ACTIONLINT_SHA256 in $ci" >&2
    return 1
  fi
  if has_version actionlint "$version"; then
    log "actionlint: already installed ($version)"
    return 0
  fi
  require_amd64
  archive="actionlint_${version}_linux_amd64.tar.gz"
  tmp="$(mktemp -d)"
  fetch "https://github.com/rhysd/actionlint/releases/download/v${version}/${archive}" "$tmp/$archive"
  (cd "$tmp" && echo "$sha  $archive" | sha256sum -c - >/dev/null)
  tar -xzf "$tmp/$archive" -C "$tmp" actionlint
  link_tool actionlint "$version" "$tmp/actionlint"
  rm -rf "$tmp"
  log "actionlint: installed $version"
}

install_trufflehog() {
  local checks="$clone/scripts/pr-checks.sh" version archive sums tmp
  version="$(sed -n 's/^TRUFFLEHOG_IMAGE="trufflesecurity\/trufflehog:\([^"]*\)"/\1/p' "$checks" | head -n 1)"
  if [ -z "$version" ]; then
    echo "no TRUFFLEHOG_IMAGE version in $checks" >&2
    return 1
  fi
  if has_version trufflehog "$version"; then
    log "trufflehog: already installed ($version)"
    return 0
  fi
  require_amd64
  archive="trufflehog_${version}_linux_amd64.tar.gz"
  sums="trufflehog_${version}_checksums.txt"
  tmp="$(mktemp -d)"
  fetch "https://github.com/trufflesecurity/trufflehog/releases/download/v${version}/${archive}" "$tmp/$archive"
  # The repo pins no checksum for TruffleHog, so use the release's own list.
  fetch "https://github.com/trufflesecurity/trufflehog/releases/download/v${version}/${sums}" "$tmp/$sums"
  (cd "$tmp" && grep " $archive\$" "$sums" | sha256sum -c - >/dev/null)
  tar -xzf "$tmp/$archive" -C "$tmp" trufflehog
  link_tool trufflehog "$version" "$tmp/trufflehog"
  rm -rf "$tmp"
  log "trufflehog: installed $version"
}

failed=()

# step <name>: run that install with errexit on, and note a failure instead
# of stopping. The functions are called by name here, not through "$@":
# that is how shellcheck sees that they are used.
step() {
  local name="$1" status=0
  set +e
  (
    set -e
    case "$name" in
      shellcheck) install_shellcheck ;;
      actionlint) install_actionlint ;;
      trufflehog) install_trufflehog ;;
    esac
  )
  status=$?
  set -e
  if [ "$status" != 0 ]; then
    log "FAILED: $name (exit $status)"
    failed+=("$name")
  fi
}

clone="$(find_clone || true)"

step shellcheck
if [ -n "$clone" ]; then
  step actionlint
  step trufflehog
else
  log "no clone of this repo here: actionlint and trufflehog wait for the session hook"
fi

# This repo's own CLAUDE.md is the flowtoys-inc dev-standards, and a session
# in the clone loads it, so nothing is copied to ~/.claude/CLAUDE.md.

if [ "${#failed[@]}" = 0 ]; then
  log "ready after ${SECONDS}s"
  exit 0
fi
log "not ready after ${SECONDS}s; failed: ${failed[*]}. Run scripts/cloud-setup.sh again to retry."
if [ "$mode" = session ]; then exit 0; fi
exit 1
