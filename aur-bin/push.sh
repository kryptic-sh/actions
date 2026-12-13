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

fail() {
  echo "::error::$*"
  exit 1
}

# The key is read once and dropped from the environment, so no child process
# inherits it, and it is never printed.
key=${INPUT_SSH_KEY:-}
unset INPUT_SSH_KEY

dry_run=${INPUT_DRY_RUN:-false}
directory=${AUR_DIRECTORY:-}
pkgname=${AUR_PKGNAME:-}
pkgver=${AUR_PKGVER:-}
pkgrel=${AUR_PKGREL:-}
files=${AUR_FILES:-}
remote="ssh://aur@aur.archlinux.org/${pkgname}.git"

set_output() {
  if [ -n "${GITHUB_OUTPUT:-}" ]; then
    printf '%s=%s\n' "$1" "$2" >>"$GITHUB_OUTPUT"
  fi
}

case "$dry_run" in
  true)
    echo "Dry run: pushing nothing."
    set_output pushed false
    exit 0
    ;;
  false) ;;
  *) fail "dry-run must be 'true' or 'false', got '${dry_run}'" ;;
esac

[ -d "$directory" ] || fail "AUR_DIRECTORY '${directory}' is not a directory"
[ -n "$pkgname" ] && [ -n "$pkgver" ] && [ -n "$pkgrel" ] ||
  fail "AUR_PKGNAME, AUR_PKGVER and AUR_PKGREL must be set"
[ -n "$key" ] || fail "ssh-key is empty; pass the AUR account's private key"
[[ "$key" == -----BEGIN\ * ]] || fail "ssh-key is not a private key in PEM or OpenSSH format"

# Checksums from a test server must never reach the real AUR.
if [ -n "${AUR_BIN_TEST_BASE_URL:-}" ] && [ -z "${AUR_BIN_TEST_REMOTE:-}" ]; then
  fail "AUR_BIN_TEST_BASE_URL is set, so the checksums did not come from the release; refusing to push to the AUR"
fi

if [ -n "${AUR_BIN_TEST_REMOTE:-}" ]; then
  [[ "$AUR_BIN_TEST_REMOTE" == /* && -d "$AUR_BIN_TEST_REMOTE" ]] ||
    fail "AUR_BIN_TEST_REMOTE must be the absolute path of a directory, got '${AUR_BIN_TEST_REMOTE}'"
  echo "::warning::AUR_BIN_TEST_REMOTE is set: pushing to ${AUR_BIN_TEST_REMOTE}. This is for tests only."
  remote=$AUR_BIN_TEST_REMOTE
fi

# mktemp -d makes a directory only this user can enter.
scratch=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/aur-bin-push.XXXXXX")
trap 'rm -rf -- "$scratch"' EXIT
(
  umask 077
  printf '%s\n' "$key" >"$scratch/key"
)
chmod 600 "$scratch/key"
cp "$here/known_hosts" "$scratch/known_hosts"
chmod 600 "$scratch/known_hosts"

# Assigned HERE, from absolute paths, not in an `env:` block with `~`: a `~` in
# an env value is never expanded. git runs this through `sh -c`, tilde
# expansion does not apply to the result of a parameter expansion, and ssh does
# not expand `~` in a `-o` value either, so the pin below would go unread and
# StrictHostKeyChecking=yes would fail with "No ED25519 host key is known".
# That is how buffr's v0.14.7 AUR publish broke.
#
# The paths are quoted, for the shell git runs this through.
#
# -F /dev/null and GlobalKnownHostsFile keep the runner's own ssh configuration
# and host keys out of it: only the pinned AUR host keys count.
export GIT_SSH_COMMAND="ssh -F /dev/null -i '$scratch/key' -o IdentitiesOnly=yes -o BatchMode=yes -o StrictHostKeyChecking=yes -o UserKnownHostsFile='$scratch/known_hosts' -o GlobalKnownHostsFile=/dev/null"

git clone --quiet -- "$remote" "$scratch/repo"
cd "$scratch/repo"
to_add=(PKGBUILD .SRCINFO)
# Unquoted on purpose: whitespace-separated names.
for file in $files; do
  to_add+=("$file")
done
for file in "${to_add[@]}"; do
  cp "$directory/$file" .
done
# -f: the AUR repositories' .gitignore excludes everything but a short list.
git add -f -- "${to_add[@]}"
if git diff --cached --quiet; then
  echo "Nothing to push: ${pkgname} is already up to date."
  set_output pushed false
  exit 0
fi
git -c user.name=kryptic-sh-ci -c user.email=ci@kryptic.sh commit --quiet -m "${pkgname} ${pkgver}-${pkgrel}"
# The AUR accepts master only.
git push --quiet origin HEAD:master
echo "Pushed ${pkgname} ${pkgver}-${pkgrel}"
set_output pushed true
