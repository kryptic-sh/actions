#!/usr/bin/env bash
# Pushes the rendered formula to Formula/<name>.rb of the Homebrew tap, or does
# nothing when it is what the tap already has.
#
# Inputs arrive through the environment (set by action.yml, from build.sh's
# outputs and the action's inputs):
#   INPUT_SSH_KEY      private key with write access to the tap (a deploy key)
#   INPUT_DRY_RUN      "true" pushes nothing
#   BREW_DIRECTORY     the directory build.sh rendered into
#   BREW_NAME          the formula's name
#   BREW_VERSION       the version, for the commit message
#   GITHUB_OUTPUT      where the outputs are written, when set
#
# Test hook, not part of the interface: BREW_TAP_TEST_REMOTE, the absolute path
# of a local git repository, replaces the tap as the remote. A real push with
# either of build.sh's test hooks set (BREW_TAP_TEST_BASE_URL,
# BREW_TAP_TEST_BREW) is refused.
set -euo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=../lib/ssh-push.sh
source "$here/../lib/ssh-push.sh"

fail() {
  echo "::error::$*"
  exit 1
}

load_ssh_key

dry_run=${INPUT_DRY_RUN:-false}
directory=${BREW_DIRECTORY:-}
name=${BREW_NAME:-}
version=${BREW_VERSION:-}

finish_if_dry_run "$dry_run"

[ -d "$directory" ] || fail "BREW_DIRECTORY '${directory}' is not a directory"
[ -n "$name" ] && [ -n "$version" ] || fail "BREW_NAME and BREW_VERSION must be set"
[ -f "$directory/Formula/$name.rb" ] || fail "${directory}/Formula/${name}.rb is not a file"
check_ssh_key "a deploy key with write access to the tap"

# Checksums from a test server, or a formula nothing styled, must never reach
# the real tap.
if [ -z "${BREW_TAP_TEST_REMOTE:-}" ]; then
  [ -z "${BREW_TAP_TEST_BASE_URL:-}" ] ||
    fail "BREW_TAP_TEST_BASE_URL is set, so the checksums did not come from the release; refusing to push to the tap"
  [ -z "${BREW_TAP_TEST_BREW:-}" ] ||
    fail "BREW_TAP_TEST_BREW is set, so brew style did not run; refusing to push to the tap"
fi
resolve_remote BREW_TAP_TEST_REMOTE "${BREW_TAP_TEST_REMOTE:-}" "git@github.com:kryptic-sh/homebrew-tap.git"

ssh_push brew-tap "$here/known_hosts" "$directory" main "${name} ${version}" \
  "$name" "Formula/$name.rb"
