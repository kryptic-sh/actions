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
real_curl=$(command -v curl)
# Far more real publishes than any case needs: the shim refuses past it, so a
# publish.sh that never gives up fails the case instead of hanging the suite.
max_publish_calls=1000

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

# Shims. A real `cargo publish` (not --dry-run) is recorded in publish-calls,
# and every `cargo publish` in publish-args. A real publish fails with a 429
# once per crate, then "publishes" by writing the crate into the fake index.
# SHIM_MODE changes that:
#   many-429             fails with a 429 MANY_429S times per crate, then
#                        publishes
#   always-429           keeps failing with 429s
#   app-always-429       like many-429 for core; the app keeps failing with 429s
#   past-429             keeps failing with 429s whose timestamp has passed
#   untimed-429          keeps failing with 429s that carry no timestamp
#   build-error          fails with a compiler error that merely contains ":429:"
#   server-error         fails with a 503 once per crate, then publishes
#   server-error-always  fails with a 503 every time
#   server-landed        publishes (index and API) and then fails with a 503
#   server-landed-no-index  lands in the API only (never in the index), then 503
#   server-late          fails with a 503 and lands only at the first sleep after
#                        (the sleep shim writes the API and the index)
#   server-late-exists   fails with a 503 without landing; the upload commits
#                        meanwhile, so the retry is refused as a duplicate
#   no-index             succeeds without ever listing the crate in the index
#   lag                  the app first fails as its dependency (core) is not
#                        resolvable, then publishes; no 429s
#   lag-always           the app always fails that way
#   lag-unnamed          like lag, with an error that names no crate
#   lag-external         like lag, naming a crate that is not in the workspace
#   lag-unindexed        like lag, and core vanishes from the index
#   lag-later            core (first in order) fails naming app, which comes
#                        after it
# The curl shim makes the API answer 503 while $scratch/api-down exists (the
# sleep shim removes it at the first sleep) or $scratch/api-down-always does.
# Every other cargo call is the real cargo, and any call that is not a real
# publish must not see the token.
cat >"$scratch/shims/cargo" <<SHIM
#!/usr/bin/env bash
if [ "\${1:-}" = publish ]; then
  echo "\$*" >>"$scratch/publish-args"
fi
if [ "\${1:-}" = publish ] && [[ " \$* " != *" --dry-run "* ]]; then
  crate=\$3
  echo "\$crate" >>"$scratch/publish-calls"
  if [ "\$(wc -l <"$scratch/publish-calls")" -gt $max_publish_calls ]; then
    echo "error: test shim: more than $max_publish_calls publish calls, the script is not giving up" >&2
    exit 101
  fi
  first=true
  [ -e "$scratch/limited-\$crate" ] && first=false
  : >"$scratch/limited-\$crate"
  path="$www/index/\${crate:0:2}/\${crate:2:2}"
  index_it() {
    mkdir -p "\$path"
    printf '{"name":"%s","vers":"0.1.0","cksum":"published-by-shim"}\n' "\$crate" >"\$path/\$crate"
  }
  many_429() {
    echo x >>"$scratch/attempts-\$crate"
    [ "\$(wc -l <"$scratch/attempts-\$crate")" -gt "\$MANY_429S" ] || rate_limit
  }
  rate_limit() {
    stamp=\$(date -u -d "\${1:-+120 seconds}" '+%a, %d %b %Y %H:%M:%S GMT')
    echo "error: failed to publish: 429 Too Many Requests: try again after \$stamp and see https://crates.io/docs/rate-limits for more information" >&2
    exit 101
  }
  server_error() {
    echo "error: failed to publish to registry at https://crates.io: the remote server responded with an error (status 503 Service Unavailable): upstream" >&2
    exit 101
  }
  lag() {
    printf "\$1" "\${2:-}" >&2
    exit 101
  }
  land_later() {
    echo "\$crate" >"$scratch/land-after-sleep"
  }
  case "\${SHIM_MODE:-}" in
    build-error)
      echo "error[E0308]: mismatched types --> src/lib.rs:429:5" >&2
      exit 101
      ;;
    many-429) many_429 ;;
    always-429) rate_limit ;;
    app-always-429)
      [ "\$crate" = "$app" ] && rate_limit
      many_429
      ;;
    past-429) rate_limit '-1 hour' ;;
    untimed-429)
      echo "error: failed to publish: 429 Too Many Requests" >&2
      exit 101
      ;;
    "") [ "\$first" = true ] && rate_limit ;;
    server-error) [ "\$first" = true ] && server_error ;;
    server-error-always) server_error ;;
    server-landed)
      index_it
      mkdir -p "$www/api/\$crate"
      : >"$www/api/\$crate/0.1.0"
      server_error
      ;;
    server-landed-no-index)
      mkdir -p "$www/api/\$crate"
      : >"$www/api/\$crate/0.1.0"
      server_error
      ;;
    server-late)
      if [ "\$first" = true ]; then
        land_later
        server_error
      fi
      ;;
    server-late-exists)
      [ "\$first" = true ] && server_error
      index_it
      mkdir -p "$www/api/\$crate"
      : >"$www/api/\$crate/0.1.0"
      echo "error: failed to publish to registry: crate version \\\`0.1.0\\\` is already uploaded" >&2
      exit 101
      ;;
    no-index) exit 0 ;;
    lag) [ "\$crate" = "$app" ] && [ "\$first" = true ] && lag 'error: no matching package named \`%s\` found\n' "$core" ;;
    lag-always) [ "\$crate" = "$app" ] && lag 'error: failed to select a version for the requirement \`%s = "^0.1.0"\`\n' "$core" ;;
    lag-unnamed) [ "\$crate" = "$app" ] && [ "\$first" = true ] && lag 'error: no matching package named (name withheld)\n' ;;
    lag-external) [ "\$crate" = "$app" ] && [ "\$first" = true ] && lag 'error: no matching package named \`%s\` found\n' serde-not-ours ;;
    lag-later) [ "\$crate" = "$core" ] && [ "\$first" = true ] && lag 'error: no matching package named \`%s\` found\n' "$app" ;;
    lag-unindexed)
      if [ "\$crate" = "$app" ] && [ "\$first" = true ]; then
        rm -f "$www/index/kr/yp/$core"
        lag 'error: no matching package named \`%s\` found\n' "$core"
      fi
      ;;
  esac
  index_it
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
rm -f "$scratch/api-down"
if [ -e "$scratch/land-after-sleep" ]; then
  crate=\$(cat "$scratch/land-after-sleep")
  rm -f "$scratch/land-after-sleep"
  mkdir -p "$www/api/\$crate" "$www/index/\${crate:0:2}/\${crate:2:2}"
  : >"$www/api/\$crate/0.1.0"
  printf '{"name":"%s","vers":"0.1.0","cksum":"published-by-shim"}\n' "\$crate" >"$www/index/\${crate:0:2}/\${crate:2:2}/\$crate"
fi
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
# Records the arguments of every curl call, to check what the index requests
# send.
cat >"$scratch/shims/curl" <<SHIM
#!/usr/bin/env bash
echo "\$*" >>"$scratch/curl-calls"
if [[ "\$*" == *"/api/"* ]] && { [ -e "$scratch/api-down" ] || [ -e "$scratch/api-down-always" ]; }; then
  printf 503
  exit 0
fi
exec "$real_curl" "\$@"
SHIM
chmod +x "$scratch/shims/cargo" "$scratch/shims/sleep" "$scratch/shims/diff" "$scratch/shims/curl"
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
  rm -f "$scratch/publish-calls" "$scratch/publish-args" "$scratch/sleeps" "$scratch/curl-calls" \
    "$scratch/limited-$core" "$scratch/limited-$app" \
    "$scratch/attempts-$core" "$scratch/attempts-$app" "$scratch/api-down" "$scratch/api-down-always" "$scratch/land-after-sleep"
  rm -rf "$www/index" "$www/dl" "$www/api"
}

# The crate is on the index, at another version only.
index_other_version() {
  local path="$www/index/${1:0:2}/${1:2:2}"
  mkdir -p "$path"
  printf '{"name":"%s","vers":"0.0.9","cksum":"older","yanked":false}\n' "$1" >"$path/$1"
}

# real_run <env assignments...>: a real publish run with a token.
real_run() {
  run_script INPUT_DRY_RUN=false INPUT_TOKEN=fake "$@"
}

# calls_of <crate>: how many real publishes the shim was asked for.
calls_of() {
  grep -cxF "$1" "$scratch/publish-calls" || true
}

# sleeps_are <count> <seconds>: exactly <count> sleeps, all of <seconds>.
sleeps_are() {
  [ "$(wc -l <"$scratch/sleeps")" -eq "$1" ] && [ "$(sort -u "$scratch/sleeps")" = "$2" ]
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
# The app is on crates.io at another version, as after a bump: a crate not on
# crates.io at its version, which crates.io already knows, makes a release
# candidate.
index_other_version "$app"
check_changed source "src/lib.rs"
grep -qF "::notice::release candidate: ${app}@0.1.0 is not on crates.io, though other versions of ${app} are" "$out" ||
  fail "the release candidate notice did not name ${app}"
check_changed manifest "Cargo.toml"
grep -qF "Cargo.toml can also differ when packaged by another cargo version" "$out" ||
  fail "a Cargo.toml difference did not carry the cargo version note"
check_changed orig "Cargo.toml.orig"
grep -qF "Cargo.toml can also differ" "$out" && fail "a Cargo.toml.orig difference carried the Cargo.toml note" || true
check_changed extra "src/extra.rs (only in published)"
check_changed missing "src/lib.rs (only in local)"
check_changed mode "src/lib.rs (mode 755 published, 644 here)"
unpublish "$core"
unpublish "$app"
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

# 4c4. Between cuts with a crate added since: core is published and changed,
#      app is new to crates.io. The new crate does not make a release
#      candidate, so the dry run warns and passes, and does not rehearse app (it
#      would resolve core from crates.io, the old code). A real run still fails.
publish_variant "$core" source
rm -f "$scratch/publish-calls"
run_script INPUT_DRY_RUN=true || fail "dry run with a new crate between cuts"
grep -qF "${app}@0.1.0 is not on crates.io yet (a new crate)" "$out" || fail "the new crate was not told apart"
grep -qF "::warning::${core}@0.1.0 is already on crates.io, but this tree's sources differ from that upload (version not bumped?): src/lib.rs." "$out" ||
  fail "dry run did not warn about the changed ${core}"
grep -qF "::error::" "$out" && fail "a new crate turned the dry run between cuts into an error" || true
grep -qF "::notice::${app} is not rehearsed while ${core} changed since" "$out" || fail "the new crate's rehearsal was not skipped with a notice"
grep -qF "Uploading ${app}" "$out" && fail "the new crate was rehearsed against the old ${core}" || true
grep -qF "release candidate" "$out" && fail "a new crate made a release candidate" || true
[ -z "$(output_of rehearsed)" ] || fail "rehearsed is '$(output_of rehearsed)' with the rehearsal skipped"
grep -qF "Dry run: nothing published." "$out" || fail "dry run with a new crate did not finish"
expect_fail "changed crate with a new crate, real run" "$(msg_for "$core" "src/lib.rs")" \
  INPUT_DRY_RUN=false INPUT_TOKEN=fake
[ ! -e "$scratch/publish-calls" ] || fail "a changed ${core} was published against"
echo "ok: a new crate between cuts neither fails nor is rehearsed against stale code"
unpublish "$core"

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
  { [ "$secs" -ge 100 ] && [ "$secs" -le 170 ]; } ||
    fail "slept ${secs}s, want the timestamp's ~135s and up to 30s more"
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

# 11. Rate limits are waited out by time, not by a number of attempts.
reset_shims
real_run SHIM_MODE=many-429 MANY_429S=8 || fail "real run with 8 429s per crate"
[ "$(output_of published)" = "$core $app" ] || fail "published is '$(output_of published)' after many 429s"
[ "$(calls_of "$core")" -eq 9 ] || fail "want 8 429s and then a success for ${core}"
[ "$(calls_of "$app")" -eq 9 ] || fail "want 8 429s and then a success for ${app}"
echo "ok: many 429s and then success"

# The seconds slept in all, and the longest sleep.
slept_total() { awk '{ total += $1 } END { print total + 0 }' "$scratch/sleeps"; }
longest_sleep() { sort -n "$scratch/sleeps" | tail -1; }

# gave_up_at_the_limit: the waits fill the limit without passing it (one more
# would have), there is no sleep after the last attempt, and the error says how
# long was waited.
gave_up_at_the_limit() {
  local total
  total=$(slept_total)
  [ "$total" -le 5400 ] || fail "slept ${total}s, past the 5400s limit"
  [ "$total" -gt $((5400 - 170)) ] || fail "gave up after only ${total}s of the 5400s limit"
  grep -qF "still rate limited after waiting ${total}s in this run" "$out" ||
    fail "the error does not say that it waited ${total}s"
}

# 11-i. Rate limited for good: the run ends at the limit.
reset_shims
expect_fail "always rate limited" "would pass the 5400s limit" INPUT_DRY_RUN=false INPUT_TOKEN=fake SHIM_MODE=always-429
gave_up_at_the_limit
[ "$(calls_of "$core")" -eq $(($(wc -l <"$scratch/sleeps") + 1)) ] || fail "want a sleep between attempts only, not after the last"

# 11-ii. The limit is for the whole run: what one crate waited counts against
#        the next.
reset_shims
expect_fail "rate limited across crates" "publish failed for ${app}: still rate limited" \
  INPUT_DRY_RUN=false INPUT_TOKEN=fake SHIM_MODE=app-always-429 MANY_429S=20
[ "$(calls_of "$core")" -eq 21 ] || fail "want ${core} published after 20 429s"
gave_up_at_the_limit

# 11-iii. A timestamp in the past waits the 15s floor plus the random delay:
#         every wait is within 15..45s, and they spread over that range.
reset_shims
expect_fail "429 with a past timestamp" "would pass the 5400s limit" INPUT_DRY_RUN=false INPUT_TOKEN=fake SHIM_MODE=past-429
shortest=$(sort -n "$scratch/sleeps" | head -1)
longest=$(longest_sleep)
{ [ "$shortest" -ge 15 ] && [ "$longest" -le 45 ]; } || fail "waits of ${shortest}..${longest}s, want 15..45s"
# Over a hundred random waits, missing either end by 6s is all but impossible.
{ [ "$shortest" -le 20 ] && [ "$longest" -ge 40 ]; } || fail "waits of only ${shortest}..${longest}s: no random delay up to 30s"
[ "$(slept_total)" -le 5400 ] || fail "slept past the limit on past timestamps"

# 11-iv. No timestamp waits the fallback plus the random delay.
reset_shims
expect_fail "429 without a timestamp" "would pass the 5400s limit" INPUT_DRY_RUN=false INPUT_TOKEN=fake SHIM_MODE=untimed-429
while read -r secs; do
  { [ "$secs" -ge 660 ] && [ "$secs" -le 690 ]; } || fail "slept ${secs}s without a timestamp, want 660..690s"
done <"$scratch/sleeps"
[ "$(sort -u "$scratch/sleeps" | wc -l)" -gt 1 ] || fail "every wait without a timestamp is the same: no random delay"
{ [ "$(slept_total)" -le 5400 ] && [ "$(slept_total)" -gt $((5400 - 690)) ]; } || fail "slept $(slept_total)s in all without a timestamp"
echo "ok: rate limit waits are bounded and jittered"

# 11a. A server error is retried, after a wait.
reset_shims
real_run SHIM_MODE=server-error || fail "real run with a server error"
[ "$(output_of published)" = "$core $app" ] || fail "published is '$(output_of published)' after a server error"
[ "$(wc -l <"$scratch/publish-calls")" -eq 4 ] || fail "want 4 publish calls (a 503 and a success each)"
sleeps_are 2 60 || fail "want one 60s sleep per server error"
grep -qF "::warning::crates.io server error publishing ${core}, retrying in 60s (1/3)" "$out" || fail "no server-error warning"
echo "ok: server error retried"

# 11b. A server error after the upload landed is a success, not a retry.
reset_shims
real_run SHIM_MODE=server-landed || fail "real run where the upload landed despite a server error"
[ "$(output_of published)" = "$core $app" ] || fail "published is '$(output_of published)' after a landed upload"
[ "$(wc -l <"$scratch/publish-calls")" -eq 2 ] || fail "a landed upload was uploaded again"
[ ! -e "$scratch/sleeps" ] || fail "a landed upload slept"
grep -qF "::notice::${core}@0.1.0 landed on crates.io despite the failure" "$out" || fail "no landed notice"
echo "ok: landed despite a server error"

# 11b1. Landed in the API, never in the index: the wait for the index runs out
#       and fails the run, however the check was called.
reset_shims
expect_fail "landed but never indexed" "${core}@0.1.0 is still not in the sparse index after 30s" \
  INPUT_DRY_RUN=false INPUT_TOKEN=fake SHIM_MODE=server-landed-no-index INPUT_INDEX_WAIT=30
[ "$(calls_of "$core")" -eq 1 ] || fail "${core} was uploaded again"
[ -z "$(output_of published)" ] || fail "an unindexed crate counted as published: '$(output_of published)'"
sleeps_are 2 15 || fail "want two index polls of 15s"

# 11b2. The upload commits only after the error: the API says no right away and
#       yes after the wait, and that is one upload and a success, not a retry.
reset_shims
real_run SHIM_MODE=server-late || fail "real run where the upload landed after the check"
[ "$(output_of published)" = "$core $app" ] || fail "published is '$(output_of published)' after a late landing"
[ "$(wc -l <"$scratch/publish-calls")" -eq 2 ] || fail "a late landing was uploaded again"
sleeps_are 2 60 || fail "want one 60s wait per crate, then the check that finds it"
grep -qF "::notice::${core}@0.1.0 landed on crates.io despite the failure" "$out" || fail "no late landing notice"
echo "ok: landed after the immediate check"

# 11b3. The upload commits while the retry is on its way: crates.io refuses it
#       as a duplicate. After a server error that is a success once the API
#       lists the version.
reset_shims
real_run SHIM_MODE=server-late-exists || fail "real run where the retry was refused as a duplicate"
[ "$(output_of published)" = "$core $app" ] || fail "published is '$(output_of published)' after a duplicate refusal"
[ "$(wc -l <"$scratch/publish-calls")" -eq 4 ] || fail "want an upload and a retry per crate"
grep -qF "::notice::${core}@0.1.0 landed on crates.io despite the failure" "$out" || fail "no duplicate-refusal notice"
echo "ok: duplicate refusal after a server error"

# 11b4. The API does not answer: that is never "not landed". It is asked again,
#       and the upload is repeated only on a plain 404.
reset_shims
: >"$scratch/api-down"
real_run SHIM_MODE=server-error || fail "real run with the API down for a moment"
[ "$(output_of published)" = "$core $app" ] || fail "published is '$(output_of published)' with the API down"
[ "$(sed -n 1p "$scratch/sleeps")" = 15 ] || fail "the first wait was '$(sed -n 1p "$scratch/sleeps")', want an ask again after 15s, before any retry"
[ "$(wc -l <"$scratch/publish-calls")" -eq 4 ] || fail "want an upload and a retry per crate"
reset_shims
: >"$scratch/api-down-always"
expect_fail "API never answers" "cannot tell whether ${core}@0.1.0 landed on crates.io" \
  INPUT_DRY_RUN=false INPUT_TOKEN=fake SHIM_MODE=server-error
[ "$(calls_of "$core")" -eq 1 ] || fail "${core} was uploaded again without knowing whether it landed"
sleeps_are 3 15 || fail "want 4 asks with 3 waits of 15s between them"
echo "ok: an API that does not answer is waited out"

# 11c. A server error on every attempt gives up after the retries.
reset_shims
expect_fail "always a server error" "after 3 server-error retries" INPUT_DRY_RUN=false INPUT_TOKEN=fake SHIM_MODE=server-error-always
[ "$(wc -l <"$scratch/publish-calls")" -eq 4 ] || fail "want 4 attempts (the upload and 3 retries)"
sleeps_are 3 60 || fail "want a sleep before each server-error retry"

# 11d. A dependency uploaded but not yet visible to cargo: wait for it in the
#      index, then retry.
reset_shims
real_run SHIM_MODE=lag || fail "real run with a resolver lag"
[ "$(output_of published)" = "$core $app" ] || fail "published is '$(output_of published)' after a lag"
[ "$(calls_of "$app")" -eq 2 ] || fail "want ${app} published at the second attempt"
sleeps_are 1 60 || fail "want one 60s sleep for the lag"
grep -qF "::warning::${app}'s dependency ${core} is not resolvable yet, waiting for ${core}@0.1.0 in the index (1/12)" "$out" ||
  fail "no lag warning naming the dependency"
echo "ok: resolver lag retried"

# 11e. The dependency never becomes resolvable: bounded.
reset_shims
expect_fail "resolver lag for good" "its dependencies are still not resolvable after 12 retries" \
  INPUT_DRY_RUN=false INPUT_TOKEN=fake SHIM_MODE=lag-always
[ "$(calls_of "$app")" -eq 13 ] || fail "want 13 attempts (the upload and 12 retries), got $(calls_of "$app")"
sleeps_are 12 60 || fail "want a sleep before each lag retry"

# 11f. An error that names no dependency is retried too, without an index wait.
reset_shims
real_run SHIM_MODE=lag-unnamed || fail "real run with an unnamed lag"
[ "$(calls_of "$app")" -eq 2 ] || fail "want ${app} retried once"
grep -qF "::warning::${app}'s dependencies are not resolvable yet, retrying in 60s (1/12)" "$out" || fail "no unnamed lag warning"

# 11g. A dependency that is not ours is a real error, not a lag.
reset_shims
expect_fail "resolver error for a foreign crate" "cargo cannot resolve 'serde-not-ours', which is not a workspace crate" \
  INPUT_DRY_RUN=false INPUT_TOKEN=fake SHIM_MODE=lag-external
[ "$(calls_of "$app")" -eq 1 ] || fail "a foreign crate's resolver error was retried"
[ ! -e "$scratch/sleeps" ] || fail "a foreign crate's resolver error slept"

# 11h. The wait is for the named dependency's index entry, bounded by index-wait:
#      core vanished from the index, so the retry never comes.
reset_shims
expect_fail "lag, dependency not in the index" "${core}@0.1.0 is still not in the sparse index after 30s" \
  INPUT_DRY_RUN=false INPUT_TOKEN=fake SHIM_MODE=lag-unindexed INPUT_INDEX_WAIT=30
[ "$(calls_of "$app")" -eq 1 ] || fail "${app} was retried before ${core} was in the index"
sleeps_are 2 15 || fail "want two index polls of 15s"

# 11h2. A dependency that this run does not publish before the crate is no use
#       waiting for: core fails naming app, which comes after it.
reset_shims
expect_fail "resolver error for a later crate" "cargo cannot resolve '${app}', which this run does not publish before ${core}" \
  INPUT_DRY_RUN=false INPUT_TOKEN=fake SHIM_MODE=lag-later
[ "$(calls_of "$core")" -eq 1 ] || fail "a later crate's resolver error was retried"
[ ! -e "$scratch/sleeps" ] || fail "a later crate's resolver error waited"

# 11i. index-wait: an upload the index never lists fails once the wait is used
#      up, by the input and by default, and a bad value is refused.
reset_shims
expect_fail "index never lists the upload" "${core}@0.1.0 is still not in the sparse index after 30s" \
  INPUT_DRY_RUN=false INPUT_TOKEN=fake SHIM_MODE=no-index INPUT_INDEX_WAIT=30
[ "$(calls_of "$core")" -eq 1 ] || fail "want ${core} published once"
sleeps_are 2 15 || fail "want two index polls of 15s for index-wait=30"
# Every index request asks past the CDN's cache.
index_requests=$(grep -c "/index/" "$scratch/curl-calls")
no_cache_requests=$(grep "/index/" "$scratch/curl-calls" | grep -c 'Cache-Control: no-cache')
{ [ "$index_requests" -gt 0 ] && [ "$index_requests" -eq "$no_cache_requests" ]; } ||
  fail "${no_cache_requests} of ${index_requests} index requests sent Cache-Control: no-cache"
reset_shims
expect_fail "index never lists the upload, default wait" "${core}@0.1.0 is still not in the sparse index after 3600s" \
  INPUT_DRY_RUN=false INPUT_TOKEN=fake SHIM_MODE=no-index
expect_fail "bad index-wait" "index-wait must be a whole number of seconds, at most 999999, got '1h'" INPUT_DRY_RUN=true INPUT_INDEX_WAIT=1h
# Past six digits the shell's integer tests overflow and the wait would never
# end.
expect_fail "huge index-wait" "at most 999999, got '99999999999999999999'" INPUT_DRY_RUN=true INPUT_INDEX_WAIT=99999999999999999999
expect_fail "too long index-wait" "at most 999999, got '1000000'" INPUT_DRY_RUN=true INPUT_INDEX_WAIT=1000000
run_script INPUT_DRY_RUN=true INPUT_INDEX_WAIT=999999 || fail "the largest index-wait was refused"
echo "ok: index-wait"

# 11j. verify=false passes --no-verify to every cargo publish, a dry run
#      included; the default passes it to none.
reset_shims
real_run || fail "real run, default verify"
[ -s "$scratch/publish-args" ] || fail "no cargo publish was recorded"
grep -qF -- "--no-verify" "$scratch/publish-args" && fail "cargo publish got --no-verify by default" || true
reset_shims
run_script INPUT_DRY_RUN=true || fail "dry run, default verify"
grep -qF "publish --dry-run" "$scratch/publish-args" || fail "the dry run's cargo publish was not recorded"
grep -qF -- "--no-verify" "$scratch/publish-args" && fail "the dry run's cargo publish got --no-verify by default" || true
reset_shims
real_run INPUT_VERIFY=false || fail "real run, verify false"
[ -s "$scratch/publish-args" ] || fail "no cargo publish was recorded"
[ "$(grep -c -- "--no-verify" "$scratch/publish-args")" -eq "$(wc -l <"$scratch/publish-args")" ] ||
  fail "a cargo publish ran without --no-verify: $(cat "$scratch/publish-args")"
reset_shims
run_script INPUT_DRY_RUN=true INPUT_VERIFY=false || fail "dry run, verify false"
grep -qF "publish --dry-run" "$scratch/publish-args" || fail "the dry run's cargo publish was not recorded"
[ "$(grep -c -- "--no-verify" "$scratch/publish-args")" -eq "$(wc -l <"$scratch/publish-args")" ] ||
  fail "the dry run's cargo publish ran without --no-verify: $(cat "$scratch/publish-args")"
expect_fail "bad verify" "verify must be 'true' or 'false', got 'maybe'" INPUT_DRY_RUN=true INPUT_VERIFY=maybe
echo "ok: verify"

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

# 17. The log classifiers and the resolver error's crate name.
log="$scratch/classify.log"
tick='`'
printf '%s\n' "error: no matching package named ${tick}foo-bar${tick} found" "location searched: crates.io index" >"$log"
is_resolver_lag "$log" || fail "a 'no matching package' log is not a resolver lag"
[ "$(resolver_lag_dependency "$log")" = foo-bar ] || fail "dependency is '$(resolver_lag_dependency "$log")', want foo-bar"
echo "error: failed to select a version for the requirement ${tick}foo_bar = \"^0.1.0\"${tick}" >"$log"
is_resolver_lag "$log" || fail "a 'failed to select a version' log is not a resolver lag"
[ "$(resolver_lag_dependency "$log")" = foo_bar ] || fail "dependency is '$(resolver_lag_dependency "$log")', want foo_bar"
echo 'error[E0308]: mismatched types --> src/lib.rs:503:5' >"$log"
is_resolver_lag "$log" && fail "a build error is a resolver lag"
[ -z "$(resolver_lag_dependency "$log")" ] || fail "a build error names a dependency"
is_server_error "$log" && fail "a source line :503: is a server error"
echo 'the remote server responded with an error (status 502 Bad Gateway): x' >"$log"
is_server_error "$log" || fail "a 502 is not a server error"
echo '<h1>Application Error</h1>' >"$log"
is_server_error "$log" || fail "the Application Error page is not a server error"
echo "error: crate version ${tick}0.1.0${tick} is already uploaded" >"$log"
is_already_uploaded "$log" || fail "a duplicate refusal is not recognised"
echo 'error[E0308]: mismatched types --> src/lib.rs:429:5' >"$log"
is_already_uploaded "$log" && fail "a build error is a duplicate refusal"
echo "ok: log classifiers"

echo "crates-publish: all cases passed"
