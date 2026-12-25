#!/usr/bin/env bash
# Tests for cloud-setup.sh. No network and no root: it installs into a
# scratch prefix, from a stub `curl` that serves made-up release archives.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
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

# release <tool> <version>: a release archive holding a tool that prints
# its version.
dl="$work/dl"
mkdir -p "$dl"
release() {
  local tool="$1" version="$2" dir="$work/build/$1-$2"
  mkdir -p "$dir"
  printf '#!/bin/sh\necho "%s %s"\n' "$tool" "$version" >"$dir/$tool"
  chmod +x "$dir/$tool"
  tar -czf "$dl/${tool}_${version}_linux_amd64.tar.gz" -C "$dir" "$tool"
}
sha_of() { sha256sum "$1" | cut -d ' ' -f 1; }

# pin <actionlint version> <actionlint sha> <trufflehog version>: write the
# two files the script reads its versions from.
clone="$work/above/dev-standards"
mkdir -p "$clone/.github/workflows" "$clone/scripts"
cp "$here/cloud-setup.sh" "$clone/scripts/cloud-setup.sh"
pin() {
  printf 'env:\n  ACTIONLINT_VERSION: %s\n  ACTIONLINT_SHA256: %s\n' "$1" "$2" \
    >"$clone/.github/workflows/ci.yml"
  printf 'TRUFFLEHOG_IMAGE="trufflesecurity/trufflehog:%s"\n' "$3" >"$clone/scripts/pr-checks.sh"
}

release actionlint 9.9.9
release actionlint 9.9.10
release trufflehog 8.8.8
(cd "$dl" && sha256sum trufflehog_8.8.8_linux_amd64.tar.gz >trufflehog_8.8.8_checksums.txt)
pin 9.9.9 "$(sha_of "$dl/actionlint_9.9.9_linux_amd64.tar.gz")" 8.8.8

# Stubs: curl copies the file a URL names out of $dl, apt-get only records
# that it ran, and shellcheck is "installed".
bin="$work/bin"
mkdir -p "$bin"
cat >"$bin/curl" <<STUB
#!/bin/sh
out=
for arg in "\$@"; do
  if [ "\$prev" = -o ]; then out=\$arg; fi
  prev=\$arg
done
echo "\$arg" >>"$work/urls"
cp "$dl/\${arg##*/}" "\$out"
STUB
printf '#!/bin/sh\necho "$@" >>"%s/apt"\n' "$work" >"$bin/apt-get"
printf '#!/bin/sh\necho "version: 0.0.0"\n' >"$bin/shellcheck"
printf '#!/bin/sh\necho x86_64\n' >"$bin/uname"
chmod +x "$bin"/*
export PATH="$bin:/usr/bin:/bin"
export CLOUD_SETUP_PREFIX="$work/prefix"
unset CLAUDE_PROJECT_DIR CLAUDE_CODE_REMOTE
prefix="$CLOUD_SETUP_PREFIX"
urls() { if [ -e "$work/urls" ]; then wc -l <"$work/urls"; else echo 0; fi; }

cd "$clone"
expect 0 "session: does nothing outside a cloud session" scripts/cloud-setup.sh --session
check "session: printed nothing" test ! -s "$work/out"
check "session: fetched nothing" test "$(urls)" = 0
check "session: installed nothing" test ! -e "$prefix"

# The environment's setup script starts in the folder above the clone.
cd "$work/above"
expect 0 "setup: installs from the folder above the clone" dev-standards/scripts/cloud-setup.sh
check "setup: actionlint is the pinned version" test "$("$prefix/bin/actionlint" --version)" = "actionlint 9.9.9"
check "setup: trufflehog is the pinned version" test "$("$prefix/bin/trufflehog" --version)" = "trufflehog 8.8.8"
check "setup: actionlint is a link into bin" test -L "$prefix/bin/actionlint"
check "setup: fetched the pinned releases" grep -q "/v9.9.9/actionlint_9.9.9_linux_amd64.tar.gz" "$work/urls"
check "setup: fetched trufflehog's checksums" grep -q "/v8.8.8/trufflehog_8.8.8_checksums.txt" "$work/urls"
check "setup: left apt alone, shellcheck is there" test ! -e "$work/apt"

before="$(urls)"
expect 0 "again: runs clean" dev-standards/scripts/cloud-setup.sh
check "again: fetched nothing" test "$(urls)" = "$before"
CLAUDE_CODE_REMOTE=true expect 0 "session: runs in a cloud session" dev-standards/scripts/cloud-setup.sh --session
check "session: says it is ready" grep -q "ready after" "$work/out"
check "session: fetched nothing" test "$(urls)" = "$before"

pin 9.9.10 "$(sha_of "$dl/actionlint_9.9.10_linux_amd64.tar.gz")" 8.8.8
expect 0 "bump: a new pin installs" dev-standards/scripts/cloud-setup.sh
check "bump: actionlint moved to the new pin" test "$("$prefix/bin/actionlint" --version)" = "actionlint 9.9.10"

release actionlint 9.9.11
pin 9.9.11 "$(sha_of "$dl/actionlint_9.9.9_linux_amd64.tar.gz")" 8.8.8
expect 1 "checksum: a mismatch fails the setup script" dev-standards/scripts/cloud-setup.sh
check "checksum: the failed step is named" grep -q "FAILED: actionlint" "$work/out"
check "checksum: the other steps still ran" grep -q "trufflehog: already installed" "$work/out"
check "checksum: the unverified binary isn't linked" test "$("$prefix/bin/actionlint" --version)" = "actionlint 9.9.10"
CLAUDE_CODE_REMOTE=true expect 0 "checksum: the session hook still exits 0" dev-standards/scripts/cloud-setup.sh --session
check "checksum: the hook names the failed step" grep -q "failed: actionlint" "$work/out"

# No clone: the script alone, in an empty folder.
mkdir -p "$work/alone/x/scripts" "$work/empty"
cp "$here/cloud-setup.sh" "$work/alone/x/scripts/cloud-setup.sh"
cd "$work/empty"
before="$(urls)"
expect 0 "no clone: still succeeds" "$work/alone/x/scripts/cloud-setup.sh"
check "no clone: leaves the pinned tools to the hook" grep -q "wait for the session hook" "$work/out"
check "no clone: fetched nothing" test "$(urls)" = "$before"

expect 2 "unknown option" "$work/alone/x/scripts/cloud-setup.sh" --nope

# The hook is registered for cloud sessions.
settings="$here/../.claude/settings.json"
check "settings: the hook runs the script with --session" grep -q 'scripts/cloud-setup.sh --session' "$settings"
check "settings: on startup and resume" grep -q '"matcher": "startup|resume"' "$settings"
check "settings: with a 600 s timeout" grep -q '"timeout": 600' "$settings"

if [ "$fails" = 0 ]; then echo "all passed"; else
  echo "$fails failed"
  exit 1
fi
