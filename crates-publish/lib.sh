#!/usr/bin/env bash
# Pure helpers for publish.sh, kept apart so tests/crates-publish.sh can source
# and check them without running a publish.

# Sparse index path for a crate name. The index lowercases names.
index_path() {
  local n
  n=$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]')
  case ${#n} in
    1) echo "1/$n" ;;
    2) echo "2/$n" ;;
    3) echo "3/${n:0:1}/$n" ;;
    *) echo "${n:0:2}/${n:2:2}/$n" ;;
  esac
}

# Success when a `cargo publish` log shows crates.io rate limiting us. Only the
# HTTP status text counts: a bare "429" also matches a source line such as
# `src/lib.rs:429:5` in a build error.
is_rate_limited() {
  grep -qiE 'status 429|429 Too Many Requests' "$1"
}

# Prints "<seconds> <timestamp>" to wait out a 429, from the RFC 1123 timestamp
# in the log; prints nothing when there is none. The stamp is matched exactly
# (up to "GMT") so the text that follows it, which contains a period, is not
# swept into what `date -d` must parse.
rate_limit_wait() {
  local stamp target secs
  stamp=$(grep -oE 'try again after [A-Za-z]{3}, [0-9]{1,2} [A-Za-z]{3} [0-9]{4} [0-9]{2}:[0-9]{2}:[0-9]{2} GMT' "$1" |
    head -1 | sed 's/^try again after //' || true)
  [ -n "$stamp" ] || return 0
  target=$(date -d "$stamp" +%s 2>/dev/null) || return 0
  secs=$((target - $(date +%s) + 15))
  # A floor for a stamp already in the past, never a cap: asking before the
  # time the server named is only refused again, after another package and
  # verify build.
  [ "$secs" -lt 15 ] && secs=15
  printf '%s %s\n' "$secs" "$stamp"
}

# Success when a `cargo publish` log shows crates.io failing on its side: a
# 5xx status from the upload endpoint, or its "Application Error" page. As for
# 429, only the status text counts, not a bare number.
is_server_error() {
  grep -qE 'status 5[0-9]{2}|Application Error' "$1"
}

# Success when a `cargo publish` log shows cargo's resolver not finding a
# dependency: the shape a crate just uploaded, and not yet visible to cargo,
# takes for its dependents.
is_resolver_lag() {
  grep -qE 'no matching package named|failed to select a version for the requirement' "$1"
}

# Prints the dependency crate name cargo's resolver error in the log names
# ("no matching package named `foo` found", "failed to select a version for the
# requirement `foo = ...`"), or nothing when it names none.
resolver_lag_dependency() {
  local tick='`'
  sed -nE "s/.*(no matching package named|failed to select a version for the requirement) ${tick}([^${tick} =]+).*/\\2/p" "$1" | head -1
}

# Success when a `cargo publish` log shows crates.io refusing the version as one
# it already holds.
is_already_uploaded() {
  grep -qiE 'already (uploaded|exists)' "$1"
}
