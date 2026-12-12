#!/usr/bin/env bash
# Runs crates-publish/publish.sh against the fixture workspace with crates.io
# replaced by a local server, and `cargo publish` and `sleep` by shims, so the
# ordering, checksum and rate-limit logic run without touching the network.
set -euo pipefail

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
script="$root/crates-publish/publish.sh"
core=kryptic-actions-fixture-core
app=kryptic-actions-fixture-app
private=kryptic-actions-fixture-private

scratch=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/crates-publish-test.XXXXXX")
server_pid=""
cleanup() {
  if [ -n "$server_pid" ]; then
    kill "$server_pid" 2>/dev/null || true
  fi
  rm -rf -- "$scratch"
}
trap cleanup EXIT

# A copy, so cargo's target directory and package files stay out of the repo.
ws="$scratch/workspace"
cp -r "$root/tests/fixtures/crates/workspace" "$ws"
# The fixture's lockfile must be tracked: the cases before the lockfile-less
# one run with it, and a missing one would make that case vacuous.
[ -f "$ws/Cargo.lock" ] || { echo "FAIL: the fixture has no Cargo.lock (is it gitignored?)"; exit 1; }
mkdir -p "$scratch/www" "$scratch/shims"
www="$scratch/www"
out="$scratch/out.log"
gh_out="$scratch/github_output"
real_cargo=$(command -v cargo)

port=$(python3 -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')
python3 -m http.server "$port" --bind 127.0.0.1 --directory "$www" >"$scratch/server.log" 2>&1 &
server_pid=$!
for _ in $(seq 50); do
  curl -fsS -o /dev/null "http://127.0.0.1:${port}/" 2>/dev/null && break
  sleep 0.1
done
export CRATES_PUBLISH_TEST_INDEX_URL="http://127.0.0.1:${port}/index"
export CRATES_PUBLISH_TEST_API_URL="http://127.0.0.1:${port}/api"

# Shims. A real `cargo publish` (not --dry-run) is recorded in publish-calls.
# It fails with a 429 once per crate, then "publishes" by writing the crate into
# the fake index. SHIM_MODE=always-429 keeps failing with 429s;
# SHIM_MODE=build-error fails with a compiler error that merely contains
# ":429:". Every other cargo call is the real cargo, and any call that is not a
# real publish must not see the token.
cat >"$scratch/shims/cargo" <<SHIM
#!/usr/bin/env bash
if [ "\${1:-}" = publish ] && [[ " \$* " != *" --dry-run "* ]]; then
  crate=\$3
  echo "\$crate" >>"$scratch/publish-calls"
  if [ "\${SHIM_MODE:-}" = build-error ]; then
    echo "error[E0308]: mismatched types --> src/lib.rs:429:5" >&2
    exit 101
  fi
  if [ "\${SHIM_MODE:-}" = always-429 ] || [ ! -e "$scratch/limited-\$crate" ]; then
    : >"$scratch/limited-\$crate"
    stamp=\$(date -u -d '+120 seconds' '+%a, %d %b %Y %H:%M:%S GMT')
    echo "error: failed to publish: 429 Too Many Requests: try again after \$stamp and see https://crates.io/docs/rate-limits for more information" >&2
    exit 101
  fi
  path="$www/index/\${crate:0:2}/\${crate:2:2}"
  mkdir -p "\$path"
  printf '{"name":"%s","vers":"0.1.0","cksum":"published-by-shim"}\n' "\$crate" >"\$path/\$crate"
  exit 0
fi
if [ -n "\${CARGO_REGISTRY_TOKEN:-}" ] || [ -n "\${INPUT_TOKEN:-}" ]; then
  echo "\$*" >>"$scratch/token-leaks"
fi
exec "$real_cargo" "\$@"
SHIM
cat >"$scratch/shims/sleep" <<SHIM
#!/usr/bin/env bash
echo "\$1" >>"$scratch/sleeps"
SHIM
chmod +x "$scratch/shims/cargo" "$scratch/shims/sleep"
export PATH="$scratch/shims:$PATH"

fail() {
  echo "FAIL: $1"
  cat "$out"
  exit 1
}

# run_script <env assignments...>: runs publish.sh in the fixture, output in
# $out, step outputs in $gh_out.
run_script() {
  : >"$gh_out"
  env GITHUB_OUTPUT="$gh_out" INPUT_WORKING_DIRECTORY="$ws" "$@" bash "$script" >"$out" 2>&1
}

output_of() {
  grep "^$1=" "$gh_out" | tail -1 | cut -d= -f2-
}

expect_fail() {
  local what="$1" fragment="$2"
  shift 2
  if run_script "$@"; then
    fail "${what}: expected failure"
  fi
  grep -qF -- "$fragment" "$out" || fail "${what}: failed, but without '${fragment}'"
  echo "ok: ${what}"
}

index_entry() { # <crate> <cksum> [yanked]
  local path="$www/index/${1:0:2}/${1:2:2}"
  mkdir -p "$path"
  printf '{"name":"%s","vers":"0.1.0","cksum":"%s","yanked":%s}\n' "$1" "$2" "${3:-false}" >"$path/$1"
}

# The checksum of the .crate the last run packaged.
packaged_sum() {
  sha256sum "$("$real_cargo" metadata --no-deps --format-version 1 --manifest-path "$ws/Cargo.toml" |
    jq -r .target_directory)/package/${1}-0.1.0.crate" | cut -d' ' -f1
}

reset_shims() {
  rm -f "$scratch/publish-calls" "$scratch/sleeps" "$scratch/limited-$core" "$scratch/limited-$app"
  rm -rf "$www/index"
}

# 1. Dependency order, with the dev-dependency cycle and the publish = false
#    member left out. Alphabetical order would put the app first.
run_script INPUT_DRY_RUN=true || fail "dry run on the fixture"
[ "$(output_of order)" = "$core $app" ] || fail "order is '$(output_of order)', want '$core $app'"
[ -z "$(output_of published)" ] || fail "a dry run reported published crates"
[ "$(output_of rehearsed)" = "$core $app" ] || fail "rehearsed is '$(output_of rehearsed)', want '$core $app'"
# The shim records every real publish: a dry run must not have asked for one.
[ ! -e "$scratch/publish-calls" ] || fail "a dry run called cargo publish"
grep -qF "Dry run: nothing published." "$out" || fail "dry run did not finish"
echo "ok: default order is dependency order"

# 2. An explicit list in the right order is taken as given.
run_script INPUT_DRY_RUN=true "INPUT_CRATES=$core $app" || fail "explicit correct order"
[ "$(output_of order)" = "$core $app" ] || fail "explicit order not kept"
echo "ok: explicit order"

# 3. Explicit lists that cannot publish.
expect_fail "reversed explicit order" "lists '$app' before '$core'" \
  INPUT_DRY_RUN=true "INPUT_CRATES=$app $core"
expect_fail "unpublishable crate" "'$private', which is not a publishable workspace member" \
  INPUT_DRY_RUN=true "INPUT_CRATES=$core $private"
expect_fail "duplicate crate" "lists '$core' twice" \
  INPUT_DRY_RUN=true "INPUT_CRATES=$core $core $app"

# 4. A version already on crates.io with another checksum: a real run fails,
#    a dry run has nothing to rehearse for it (the next commit packages another
#    .crate for the same version) and passes with a notice.
index_entry "$core" deadbeef
expect_fail "checksum mismatch" "already on crates.io with checksum deadbeef" \
  INPUT_DRY_RUN=false INPUT_TOKEN=fake
rm "$www/index/${core:0:2}/${core:2:2}/$core"
index_entry "$app" deadbeef
expect_fail "checksum mismatch of a dependent" "already on crates.io with checksum deadbeef" \
  INPUT_DRY_RUN=false INPUT_TOKEN=fake
run_script INPUT_DRY_RUN=true || fail "dry run with a published version"
grep -qF "::notice::${app} 0.1.0 is already on crates.io; a dry run cannot rehearse it, a real run would skip it only if the checksum matches" "$out" ||
  fail "dry run did not say the published version was left out"
[ "$(output_of order)" = "$core $app" ] || fail "order is '$(output_of order)' with a published crate"
# The crate still to publish is rehearsed; the published one is not.
grep -qF "Uploading ${core} v0.1.0" "$out" || fail "dry run did not rehearse ${core}"
grep -qF "Uploading ${app} " "$out" && fail "dry run rehearsed the published ${app}" || true
[ "$(output_of rehearsed)" = "$core" ] || fail "rehearsed is '$(output_of rehearsed)', want '$core'"
echo "ok: dry run leaves a published version out"

# 4b. Every crate published with other checksums: the dry run succeeds with
#     nothing rehearsed, and still lists them in order.
index_entry "$core" deadbeef
run_script INPUT_DRY_RUN=true || fail "dry run with every crate published"
[ "$(output_of order)" = "$core $app" ] || fail "order is '$(output_of order)' with every crate published"
grep -qF "Dry run: nothing published." "$out" || fail "dry run with every crate published did not finish"
[ -z "$(output_of rehearsed)" ] || fail "rehearsed is '$(output_of rehearsed)' with every crate published"
echo "ok: dry run with everything published"

# 5. A real run needs a token.
rm "$www/index/${core:0:2}/${core:2:2}/$core" "$www/index/${app:0:2}/${app:2:2}/$app"
expect_fail "missing token" "token is required" INPUT_DRY_RUN=false

# 6. A real run: the 429 is waited out for the server's timestamp (about 120s
#    plus the margin, not the flat fallback), each crate is published, and the
#    index is consulted before the dependent goes.
run_script INPUT_DRY_RUN=false INPUT_TOKEN=fake || fail "real run"
[ "$(output_of published)" = "$core $app" ] || fail "published is '$(output_of published)'"
[ "$(sed -n 1p "$scratch/publish-calls")" = "$core" ] || fail "core was not attempted first"
[ "$(wc -l <"$scratch/publish-calls")" -eq 4 ] || fail "want 4 publish calls (a 429 and a success each)"
while read -r secs; do
  { [ "$secs" -ge 100 ] && [ "$secs" -le 140 ]; } || fail "slept ${secs}s, want the timestamp's ~135s"
done <"$scratch/sleeps"
[ "$(wc -l <"$scratch/sleeps")" -eq 2 ] || fail "want one sleep per 429"
echo "ok: real run retries 429 by timestamp and publishes in order"

# 7. A re-run when everything is up with this tree's checksum skips it all.
rm "$scratch/publish-calls"
for crate in "$core" "$app"; do
  index_entry "$crate" "$(packaged_sum "$crate")"
done
run_script INPUT_DRY_RUN=false INPUT_TOKEN=fake || fail "re-run"
[ -z "$(output_of rehearsed)" ] || fail "a real run reported rehearsed crates"
[ -z "$(output_of published)" ] || fail "re-run published '$(output_of published)'"
[ ! -e "$scratch/publish-calls" ] || fail "re-run called cargo publish"
grep -qF "${core}@0.1.0 is on crates.io and matches this tree" "$out" || fail "re-run did not verify"
echo "ok: re-run skips what matches"

# 8. A yanked version fails the preflight even when its checksum matches.
index_entry "$core" "$(packaged_sum "$core")" true
expect_fail "yanked version" "version 0.1.0 of $core is yanked on crates.io; cut a new version" \
  INPUT_DRY_RUN=true
rm -f "$scratch/publish-calls"
expect_fail "yanked version, real run" "version 0.1.0 of $core is yanked on crates.io; cut a new version" \
  INPUT_DRY_RUN=false INPUT_TOKEN=fake
[ ! -e "$scratch/publish-calls" ] || fail "a yanked version was published against"
# It stopped at the yanked guard: nothing was packaged, and the run did not get
# as far as the publish loop's verified fallback.
grep -qF "Packaging" "$out" && fail "a yanked version was packaged" || true
grep -qF "preflight did not verify" "$out" && fail "a yanked version reached the publish loop" || true

# 9. A newline-separated list (a YAML block scalar) names every crate, and a
#    list of only whitespace is refused.
reset_shims
run_script INPUT_DRY_RUN=true "INPUT_CRATES=$core
$app" || fail "newline-separated crates"
[ "$(output_of order)" = "$core $app" ] || fail "newline list gave '$(output_of order)'"
echo "ok: newline-separated crates"
expect_fail "whitespace-only crates" "names no crate" INPUT_DRY_RUN=true "INPUT_CRATES=
  "

# 10. A compiler error that contains ":429:" is not a rate limit: no retry.
reset_shims
expect_fail "build error with :429:" "not a rate limit" INPUT_DRY_RUN=false INPUT_TOKEN=fake SHIM_MODE=build-error
[ "$(wc -l <"$scratch/publish-calls")" -eq 1 ] || fail "a build error was retried"
[ ! -e "$scratch/sleeps" ] || fail "a build error slept"

# 11. Rate limited on every attempt: all attempts are made, and there is no
#     sleep after the last one.
reset_shims
expect_fail "always rate limited" "after 6 attempts" INPUT_DRY_RUN=false INPUT_TOKEN=fake SHIM_MODE=always-429
[ "$(wc -l <"$scratch/publish-calls")" -eq 6 ] || fail "want 6 attempts"
[ "$(wc -l <"$scratch/sleeps")" -eq 5 ] || fail "want a sleep between attempts only, not after the last"

# 12. The token reaches `cargo publish` and nothing else.
[ ! -e "$scratch/token-leaks" ] || fail "cargo saw the token outside publish: $(cat "$scratch/token-leaks")"
echo "ok: token not seen outside publish"

# 13. The test URLs are honoured for local servers only.
expect_fail "non-local test URL" "must be an http://127.0.0.1 or http://localhost URL" \
  INPUT_DRY_RUN=true CRATES_PUBLISH_TEST_INDEX_URL=https://example.com
grep -qF "::warning::CRATES_PUBLISH_TEST_INDEX_URL is set" "$out" && fail "warned on a refused URL" || true
run_script INPUT_DRY_RUN=true || fail "dry run for the warning"
grep -qF "::warning::CRATES_PUBLISH_TEST_INDEX_URL is set" "$out" || fail "no warning for a test URL"
echo "ok: test URL warning"

# 13b. An index outage is an error, never "not published": a dry run against a
#      closed port must fail rather than go green.
expect_fail "index outage" "index answered" INPUT_DRY_RUN=true CRATES_PUBLISH_TEST_INDEX_URL=http://127.0.0.1:9
expect_fail "index outage, real run" "index answered" INPUT_DRY_RUN=false INPUT_TOKEN=fake CRATES_PUBLISH_TEST_INDEX_URL=http://127.0.0.1:9

# 14. No tracked Cargo.lock (libraries do not track one): --locked still works.
rm -f "$ws/Cargo.lock"
run_script INPUT_DRY_RUN=true || fail "dry run without a Cargo.lock"
echo "ok: no Cargo.lock"

# 15. A registry dependency that shares a member's name is not an ordering
#     edge: member "aaa" depends on a crates.io crate that is named like core.
#     As a path edge it would have to come after core; unordered it sorts first.
cp -r "$ws" "$scratch/shared-name"
mkdir -p "$scratch/shared-name/crates/aaa/src"
cat >"$scratch/shared-name/crates/aaa/Cargo.toml" <<EOF2
[package]
name = "kryptic-actions-fixture-aaa"
version = "0.1.0"
edition = "2024"
license = "MIT"
description = "Fixture crate for kryptic-sh/actions self-tests; never published."

[dependencies]
$core = "0.1.0"
EOF2
echo '' >"$scratch/shared-name/crates/aaa/src/lib.rs"
run_script INPUT_DRY_RUN=true "INPUT_WORKING_DIRECTORY=$scratch/shared-name" || true
[ "$(output_of order)" = "kryptic-actions-fixture-aaa $core $app" ] ||
  fail "registry dependency with a member's name changed the order to '$(output_of order)'"
echo "ok: registry dependency with a member's name is not an edge"

# 16. index_path, against the sparse index layout.
# shellcheck source=../crates-publish/lib.sh
. "$root/crates-publish/lib.sh"
for case in a:1/a ab:2/ab abc:3/a/abc AbCd:ab/cd/abcd kryptic-actions-fixture-core:kr/yp/kryptic-actions-fixture-core; do
  [ "$(index_path "${case%%:*}")" = "${case#*:}" ] || fail "index_path ${case%%:*} is $(index_path "${case%%:*}"), want ${case#*:}"
done
echo "ok: index_path"

echo "crates-publish: all cases passed"
