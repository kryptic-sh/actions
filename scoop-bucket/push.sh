#!/usr/bin/env bash
# Pushes the rendered manifest to bucket/<name>.json of the Scoop bucket, or
# does nothing when it is what the bucket already has.
#
# Inputs arrive through the environment (set by action.yml, from build.sh's
# outputs and the action's inputs):
#   INPUT_SSH_KEY      private key with write access to the bucket (a deploy key)
#   INPUT_DRY_RUN      "true" pushes nothing
#   SCOOP_DIRECTORY    the directory build.sh rendered into
#   SCOOP_NAME         the manifest's name
#   SCOOP_VERSION      the version, for the commit message
#   GITHUB_OUTPUT      where the outputs are written, when set
#
# Test hook, not part of the interface: SCOOP_BUCKET_TEST_REMOTE, the absolute
# path of a local git repository, replaces the bucket as the remote. A real
# push with build.sh's test hook set (SCOOP_BUCKET_TEST_BASE_URL) is refused.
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
directory=${SCOOP_DIRECTORY:-}
name=${SCOOP_NAME:-}
version=${SCOOP_VERSION:-}

finish_if_dry_run "$dry_run"

[ -d "$directory" ] || fail "SCOOP_DIRECTORY '${directory}' is not a directory"
[ -n "$name" ] && [ -n "$version" ] || fail "SCOOP_NAME and SCOOP_VERSION must be set"
[ -f "$directory/bucket/$name.json" ] || fail "${directory}/bucket/${name}.json is not a file"
check_ssh_key "a deploy key with write access to the bucket"

# Checksums from a test server must never reach the real bucket.
if [ -z "${SCOOP_BUCKET_TEST_REMOTE:-}" ]; then
  [ -z "${SCOOP_BUCKET_TEST_BASE_URL:-}" ] ||
    fail "SCOOP_BUCKET_TEST_BASE_URL is set, so the checksums did not come from the release; refusing to push to the bucket"
fi
resolve_remote SCOOP_BUCKET_TEST_REMOTE "${SCOOP_BUCKET_TEST_REMOTE:-}" "git@github.com:kryptic-sh/scoop-bucket.git"

ssh_push scoop-bucket "$here/known_hosts" "$directory" main "${name} ${version}" \
  "$name" "bucket/$name.json"
