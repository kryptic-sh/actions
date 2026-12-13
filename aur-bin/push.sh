#!/usr/bin/env bash
# Pushes the rendered PKGBUILD and .SRCINFO to the package's AUR repository,
# or does nothing when they are what the AUR already has.
#
# Inputs arrive through the environment (set by action.yml, from build.sh's
# outputs and the action's inputs):
#   INPUT_SSH_KEY      private key of an AUR account that maintains the package
#   INPUT_DRY_RUN      "true" pushes nothing
#   AUR_DIRECTORY      the directory build.sh rendered into
#   AUR_PKGNAME        the package; its repository is
#                      ssh://aur@aur.archlinux.org/<pkgname>.git
#   AUR_PKGVER         the version, for the commit message
#   AUR_PKGREL         the release number, for the commit message
#   AUR_FILES          whitespace-separated files in that directory, besides
#                      PKGBUILD and .SRCINFO, that belong in the repository
#   GITHUB_OUTPUT      where the outputs are written, when set
#
# Test hook, not part of the interface: AUR_BIN_TEST_REMOTE, the absolute path
# of a local git repository, replaces the AUR as the remote. A real push with
# build.sh's AUR_BIN_TEST_BASE_URL set is refused.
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
directory=${AUR_DIRECTORY:-}
pkgname=${AUR_PKGNAME:-}
pkgver=${AUR_PKGVER:-}
pkgrel=${AUR_PKGREL:-}
files=${AUR_FILES:-}

finish_if_dry_run "$dry_run"

[ -d "$directory" ] || fail "AUR_DIRECTORY '${directory}' is not a directory"
[ -n "$pkgname" ] && [ -n "$pkgver" ] && [ -n "$pkgrel" ] ||
  fail "AUR_PKGNAME, AUR_PKGVER and AUR_PKGREL must be set"
check_ssh_key "the AUR account's private key"

# Checksums from a test server must never reach the real AUR.
if [ -n "${AUR_BIN_TEST_BASE_URL:-}" ] && [ -z "${AUR_BIN_TEST_REMOTE:-}" ]; then
  fail "AUR_BIN_TEST_BASE_URL is set, so the checksums did not come from the release; refusing to push to the AUR"
fi
resolve_remote AUR_BIN_TEST_REMOTE "${AUR_BIN_TEST_REMOTE:-}" "ssh://aur@aur.archlinux.org/${pkgname}.git"

# Unquoted on purpose: whitespace-separated names.
# shellcheck disable=SC2086
# The AUR accepts master only.
ssh_push aur-bin "$here/known_hosts" "$directory" master "${pkgname} ${pkgver}-${pkgrel}" \
  "$pkgname" PKGBUILD .SRCINFO $files
