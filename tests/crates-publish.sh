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
export CRATES_PUBLISH_TEST_DOWNLOAD_URL="http://127.0.0.1:${port}/dl"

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
# SHIM_DIFF=trouble makes diff exit 2, SHIM_DIFF=silent makes it exit 1 without
# a word: the comparison machinery failing rather than finding a difference.
cat >"$scratch/shims/diff" <<SHIM
#!/usr/bin/env bash
case "\${SHIM_DIFF:-}" in
  trouble) exit 2 ;;
  silent) exit 1 ;;
esac
exec "$(command -v diff)" "\$@"
SHIM
chmod +x "$scratch/shims/cargo" "$scratch/shims/sleep" "$scratch/shims/diff"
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

# publish_variant <crate> <unchanged|source|manifest|orig|extra|missing|mode>:
# "publishes" the crate the last run packaged, as crates.io would hold it from
# another commit: with a commit sha in .cargo_vcs_info.json and another
# Cargo.lock. "source" also edits src/lib.rs, "manifest" Cargo.toml, "extra"
# adds src/extra.rs, "missing" removes src/lib.rs and "mode" makes src/lib.rs
# executable. The file is served for download and the index lists its checksum.
publish_variant() {
  local crate="$1" variant="$2" dir="$scratch/variant"
  local name="${crate}-0.1.0" built
  built="$("$real_cargo" metadata --no-deps --format-version 1 --manifest-path "$ws/Cargo.toml" |
    jq -r .target_directory)/package/${name}.crate"
  rm -rf "$dir"
  mkdir -p "$dir" "$www/dl/$crate"
  tar -xzpf "$built" -C "$dir"
  echo '{"git":{"sha1":"0123456789abcdef"}}' >"$dir/$name/.cargo_vcs_info.json"
  echo '# another commit' >>"$dir/$name/Cargo.lock"
  case "$variant" in
    source) echo '// changed without a bump' >>"$dir/$name/src/lib.rs" ;;
    manifest) echo '# changed' >>"$dir/$name/Cargo.toml" ;;
    orig) echo '# changed' >>"$dir/$name/Cargo.toml.orig" ;;
    extra) echo '// added' >"$dir/$name/src/extra.rs" ;;
    missing) rm "$dir/$name/src/lib.rs" ;;
    mode) chmod 755 "$dir/$name/src/lib.rs" ;;
  esac
  tar -czf "$www/dl/$crate/$name.crate" -C "$dir" "$name"
  index_entry "$crate" "$(sha256sum "$www/dl/$crate/$name.crate" | cut -d' ' -f1)"
}

unpublish() {
  rm -f "$www/index/${1:0:2}/${1:2:2}/$1"
  rm -rf "${www:?}/dl/$1"
}

reset_shims() {
  rm -f "$scratch/publish-calls" "$scratch/sleeps" "$scratch/limited-$core" "$scratch/limited-$app"
  rm -rf "$www/index" "$www/dl"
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

# 4. A version already on crates.io with another checksum is compared with the
#    published .crate, in a real run and a dry run alike.
# 4a. The published .crate cannot be fetched: nothing to compare, so fail.
index_entry "$core" deadbeef
expect_fail "checksum mismatch, no download" "could not be compared" \
  INPUT_DRY_RUN=false INPUT_TOKEN=fake
expect_fail "checksum mismatch, no download, dry run" "could not be compared" \
  INPUT_DRY_RUN=true
unpublish "$core"

# 4b. Same code as the published crate, other commit (.cargo_vcs_info.json and
#     Cargo.lock differ), version not bumped: skipped with a notice. A dry run
#     rehearses only the crate still to publish.
# The dependent is the published one: the stand-in crates.io cannot serve the
# fixture's core to a dry-run dependent resolving it.
publish_variant "$app" unchanged
run_script INPUT_DRY_RUN=true || fail "dry run with an unchanged published crate"
grep -qF "::notice::${app}@0.1.0 is on crates.io and differs only in .cargo_vcs_info.json and Cargo.lock" "$out" ||
  fail "dry run did not say the published crate is unchanged"
[ "$(output_of order)" = "$core $app" ] || fail "order is '$(output_of order)' with a published crate"
grep -qF "Uploading ${app} v0.1.0" "$out" && fail "dry run rehearsed the published ${app}" || true
grep -qF "Uploading ${core} v0.1.0" "$out" || fail "dry run did not rehearse ${core}"
[ "$(output_of rehearsed)" = "$core" ] || fail "rehearsed is '$(output_of rehearsed)', want '$core'"
echo "ok: dry run skips an unchanged published crate"
unpublish "$app"
publish_variant "$core" unchanged
rm -f "$scratch/publish-calls" "$scratch/sleeps" "$scratch/limited-$core" "$scratch/limited-$app"
run_script INPUT_DRY_RUN=false INPUT_TOKEN=fake || fail "real run with an unchanged published crate"
grep -qF "::notice::${core}@0.1.0 is on crates.io and differs only in .cargo_vcs_info.json and Cargo.lock" "$out" ||
  fail "real run did not say the published crate is unchanged"
grep -qF "::notice::${core}@0.1.0 already on crates.io and verified, skipping" "$out" || fail "real run did not skip ${core}"
[ "$(output_of published)" = "$app" ] || fail "published is '$(output_of published)', want '$app'"
grep -qxF "$core" "$scratch/publish-calls" && fail "real run published the unchanged ${core}" || true
echo "ok: real run skips an unchanged published crate"
unpublish "$app"

# 4c. Sources changed, version not bumped, and a crate not yet on crates.io
#     (a release candidate): both modes fail, naming the files.
msg_for() { # <crate> <files>
  echo "::error::${1}@0.1.0 is already on crates.io, but this tree's sources differ from that upload (version not bumped?): ${2}."
}
check_changed() { # <variant> <files>
  publish_variant "$core" "$1"
  rm -f "$scratch/publish-calls"
  expect_fail "changed ${1}, dry run" "$(msg_for "$core" "$2")" INPUT_DRY_RUN=true
  expect_fail "changed ${1}, real run" "$(msg_for "$core" "$2")" INPUT_DRY_RUN=false INPUT_TOKEN=fake
  [ ! -e "$scratch/publish-calls" ] || fail "a changed ${1} was published against"
}
check_changed source "src/lib.rs"
check_changed manifest "Cargo.toml"
grep -qF "Cargo.toml can also differ when packaged by another cargo version" "$out" ||
  fail "a Cargo.toml difference did not carry the cargo version note"
check_changed orig "Cargo.toml.orig"
grep -qF "Cargo.toml can also differ" "$out" && fail "a Cargo.toml.orig difference carried the Cargo.toml note" || true
check_changed extra "src/extra.rs (only in published)"
check_changed missing "src/lib.rs (only in local)"
check_changed mode "src/lib.rs (mode 755 published, 644 here)"
unpublish "$core"
publish_variant "$app" source
expect_fail "changed dependent, real run" "::error::${app}@0.1.0 is already on crates.io, but this tree's sources differ" \
  INPUT_DRY_RUN=false INPUT_TOKEN=fake
unpublish "$app"

# 4c2. The comparison itself failing is never "unchanged": a download that is
#      not the indexed checksum, a corrupt archive and a diff that breaks all
#      fail, in both modes.
publish_variant "$core" unchanged
index_entry "$core" "$(printf 'not the crate' | sha256sum | cut -d' ' -f1)"
expect_fail "download does not match the index" "does not match the index checksum" INPUT_DRY_RUN=true
expect_fail "download does not match the index, real run" "does not match the index checksum" \
  INPUT_DRY_RUN=false INPUT_TOKEN=fake
echo 'not a gzip' >"$www/dl/$core/${core}-0.1.0.crate"
index_entry "$core" "$(sha256sum "$www/dl/$core/${core}-0.1.0.crate" | cut -d' ' -f1)"
expect_fail "corrupt download" "could not be compared" INPUT_DRY_RUN=true
expect_fail "corrupt download, real run" "could not be compared" INPUT_DRY_RUN=false INPUT_TOKEN=fake
publish_variant "$core" unchanged
for mode in trouble silent; do
  expect_fail "diff ${mode}" "could not be compared" INPUT_DRY_RUN=true SHIM_DIFF=$mode
  expect_fail "diff ${mode}, real run" "could not be compared" INPUT_DRY_RUN=false INPUT_TOKEN=fake SHIM_DIFF=$mode
done
unpublish "$core"

# 4c3. Between cuts: every crate is published, so the dry run only warns about
#      a changed one, naming it and the file, and passes. A real run still fails.
publish_variant "$core" source
publish_variant "$app" unchanged
run_script INPUT_DRY_RUN=true || fail "dry run with every crate published and one changed"
grep -qF "::warning::${core}@0.1.0 is already on crates.io, but this tree's sources differ from that upload (version not bumped?): src/lib.rs." "$out" ||
  fail "dry run did not warn about the changed ${core}"
grep -qF "::error::" "$out" && fail "dry run between cuts reported an error" || true
[ -z "$(output_of rehearsed)" ] || fail "rehearsed is '$(output_of rehearsed)' between cuts"
expect_fail "changed crate between cuts, real run" "$(msg_for "$core" "src/lib.rs")" \
  INPUT_DRY_RUN=false INPUT_TOKEN=fake
unpublish "$core"
unpublish "$app"

# 4d. Every crate published and unchanged: the dry run succeeds with nothing
#     rehearsed, and still lists them in order.
publish_variant "$core" unchanged
publish_variant "$app" unchanged
run_script INPUT_DRY_RUN=true || fail "dry run with every crate published"
[ "$(output_of order)" = "$core $app" ] || fail "order is '$(output_of order)' with every crate published"
grep -qF "Dry run: nothing published." "$out" || fail "dry run with every crate published did not finish"
[ -z "$(output_of rehearsed)" ] || fail "rehearsed is '$(output_of rehearsed)' with every crate published"
echo "ok: dry run with everything published"
unpublish "$core"
unpublish "$app"
rm -f "$scratch/publish-calls" "$scratch/sleeps" "$scratch/limited-$core" "$scratch/limited-$app"

# 5. A real run needs a token.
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
