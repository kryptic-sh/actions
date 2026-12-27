#!/usr/bin/env bash
# Publish a Cargo workspace's crates to crates.io in dependency order.
#
# Inputs arrive through the environment (set by action.yml):
#   INPUT_TOKEN              crates.io API token (required unless a dry run)
#   INPUT_DRY_RUN            "true" rehearses: packages and checks, publishes nothing
#   INPUT_CRATES             optional whitespace-separated publish order
#   INPUT_WORKING_DIRECTORY  directory holding the workspace (default ".")
#   INPUT_INDEX_WAIT         seconds to wait for the sparse index to list an
#                            upload (default 3600)
#   INPUT_VERIFY             "false" passes --no-verify to cargo publish
#                            (default "true")
#
# Test hooks, not part of the interface: CRATES_PUBLISH_TEST_INDEX_URL and
# CRATES_PUBLISH_TEST_API_URL, and CRATES_PUBLISH_TEST_DOWNLOAD_URL for the
# .crate files, point the crates.io queries at a local server.
# Only http://127.0.0.1 and http://localhost are honoured.
#
# Needs Linux: GNU date, bash 4 and cargo 1.90 or later (several -p to package
# and publish).
set -euo pipefail

# shellcheck source=lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

# The token is read once and dropped from the environment, so nothing but the
# real `cargo publish` ever sees it.
token=${INPUT_TOKEN:-}
unset INPUT_TOKEN

readonly USER_AGENT='kryptic-sh-actions (https://github.com/kryptic-sh/actions)'

# test_url <variable> <default>: the variable's value if it is a local URL.
test_url() {
  local value="${!1:-}"
  if [ -z "$value" ]; then
    printf '%s' "$2"
    return
  fi
  if ! [[ "$value" =~ ^http://(127\.0\.0\.1|localhost)(:[0-9]+)?(/|$) ]]; then
    echo "::error::${1} must be an http://127.0.0.1 or http://localhost URL, got '${value}'" >&2
    exit 1
  fi
  echo "::warning::${1} is set: crates.io queries go to ${value}. This is for tests only." >&2
  printf '%s' "$value"
}
INDEX_URL=$(test_url CRATES_PUBLISH_TEST_INDEX_URL https://index.crates.io)
API_URL=$(test_url CRATES_PUBLISH_TEST_API_URL https://crates.io/api/v1/crates)
DOWNLOAD_URL=$(test_url CRATES_PUBLISH_TEST_DOWNLOAD_URL https://static.crates.io/crates)
readonly INDEX_URL API_URL DOWNLOAD_URL
# The most this run sleeps on 429s, all crates together. The limit is the
# account's, so a release in another repository takes slots while this one
# waits, about one a minute for a large workspace: a small release may have to
# wait until that one is done, however many 429s that takes. It is for the whole
# run, not each crate, so the waits of many crates together stay within it. It
# leaves room in a 120-minute job for the builds, while a job with a shorter
# timeout is cut off first.
readonly RATE_LIMIT_MAX_WAIT_SECS=5400
# The most added, at random, to each 429 wait, so two runs that were refused
# together do not keep asking at the same second.
readonly RATE_LIMIT_JITTER_SECS=30
# Wait when a 429 carries no parsable timestamp: the "updates to existing
# crates" bucket refills about once a minute, so this is generous on purpose.
readonly FALLBACK_WAIT_SECS=660
# How often to ask the sparse index whether it lists a version just published.
# The wait itself is the index-wait input, validated below.
readonly INDEX_POLL_SECS=15
# Retries of an upload crates.io answered with a server error, and the wait
# before each.
readonly SERVER_ERROR_RETRIES=3
readonly SERVER_ERROR_WAIT_SECS=60
# Asks of the crates.io API, INDEX_POLL_SECS apart, whether an upload that
# failed landed anyway, while the API answers neither 200 nor 404.
readonly LANDED_CHECKS=4
# Retries of a publish whose dependency, uploaded a moment ago, cargo's resolver
# does not see yet, and the wait before each. The sparse index sits behind a CDN
# that caches a file for its max-age, so the index can list a version cargo
# still misses after the wait for it is over.
readonly LAG_RETRIES=12
readonly LAG_RETRY_SECS=60

dry_run=${INPUT_DRY_RUN:-false}
case "$dry_run" in
  true | false) ;;
  *)
    echo "::error::dry-run must be 'true' or 'false', got '${dry_run}'"
    exit 1
    ;;
esac

verify=${INPUT_VERIFY:-true}
case "$verify" in
  true) verify_args=() ;;
  false) verify_args=(--no-verify) ;;
  *)
    echo "::error::verify must be 'true' or 'false', got '${verify}'"
    exit 1
    ;;
esac

index_wait=${INPUT_INDEX_WAIT:-3600}
# At most six digits: a longer number overflows the shell's integer tests, which
# would turn the wait into an endless loop.
if ! [[ "$index_wait" =~ ^[0-9]{1,6}$ ]]; then
  echo "::error::index-wait must be a whole number of seconds, at most 999999, got '${index_wait}'"
  exit 1
fi
readonly INDEX_WAIT_SECS=$index_wait

cd "${INPUT_WORKING_DIRECTORY:-.}"

workdir=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/crates-publish.XXXXXX")
trap 'rm -rf -- "$workdir"' EXIT

set_output() {
  if [ -n "${GITHUB_OUTPUT:-}" ]; then
    printf '%s=%s\n' "$1" "$2" >>"$GITHUB_OUTPUT"
  fi
}

# Always leave the outputs defined, even when we fail early.
set_output published ""
set_output order ""
set_output rehearsed ""

if [ "$dry_run" = false ] && [ -z "$token" ]; then
  echo "::error::token is required unless dry-run is true"
  exit 1
fi

# --- Which crates, in which order -------------------------------------------

cargo metadata --no-deps --format-version 1 >"$workdir/metadata.json"

# Publishable members: `publish = false` (an empty list) and registry-restricted
# members are out. One "name version" line each.
jq -r '.packages[]
  | select(.publish == null or (.publish | index("crates-io")))
  | "\(.name) \(.version)"' "$workdir/metadata.json" | LC_ALL=C sort >"$workdir/members"

if [ ! -s "$workdir/members" ]; then
  echo "::error::no publishable workspace members"
  exit 1
fi

# Internal dependency edges, "dependency dependent": path dependencies on
# members, normal and build kinds. Dev-dependencies are left out on purpose:
# cargo strips only the path-only ones from the published manifest, but a
# member and its test helper often depend on each other that way, and counting
# those edges would report a cycle that does not exist for publishing. A
# dependency by registry that happens to share a member's name is not an edge.
# Every member also gets a self edge so tsort lists isolated ones.
jq -r --rawfile members "$workdir/members" '
  ($members | split("\n") | map(select(. != "") | split(" ")[0])) as $names
  | .packages[]
  | select(.name as $n | $names | index($n))
  | .name as $dependent
  | ($dependent + " " + $dependent),
    (.dependencies[]
      | select(.path != null)
      | select(.kind == null or .kind == "build")
      | select(.name as $d | $names | index($d))
      | "\(.name) \($dependent)")' "$workdir/metadata.json" | LC_ALL=C sort -u >"$workdir/edges"

if ! tsort "$workdir/edges" >"$workdir/order" 2>"$workdir/tsort.err"; then
  echo "::error::the workspace's crates depend on each other in a cycle"
  cat "$workdir/tsort.err"
  exit 1
fi

declare -A version_of=()
while read -r name version; do
  version_of[$name]=$version
done <"$workdir/members"

if [ -n "${INPUT_CRATES:-}" ]; then
  # An explicit list is trusted for membership and completeness, but not for
  # order: a crate listed before one of its own dependencies cannot publish.
  # Any whitespace separates names, newlines included (a YAML block scalar).
  read -r -d '' -a order <<<"$INPUT_CRATES" || true
  if [ "${#order[@]}" -eq 0 ]; then
    echo "::error::crates is set but names no crate"
    exit 1
  fi
  declare -A position=()
  for i in "${!order[@]}"; do
    crate=${order[$i]}
    if [ -z "${version_of[$crate]:-}" ]; then
      echo "::error::crates lists '${crate}', which is not a publishable workspace member"
      exit 1
    fi
    if [ -n "${position[$crate]:-}" ]; then
      echo "::error::crates lists '${crate}' twice"
      exit 1
    fi
    position[$crate]=$i
  done
  while read -r dep dependent; do
    [ "$dep" = "$dependent" ] && continue
    if [ -n "${position[$dep]:-}" ] && [ -n "${position[$dependent]:-}" ] &&
      [ "${position[$dep]}" -gt "${position[$dependent]}" ]; then
      echo "::error::crates lists '${dependent}' before '${dep}', which it depends on"
      exit 1
    fi
  done <"$workdir/edges"
else
  mapfile -t order <"$workdir/order"
fi

echo "Publish order:"
for crate in "${order[@]}"; do
  echo "  ${crate}@${version_of[$crate]}"
done
set_output order "${order[*]}"

declare -A order_pos=()
for i in "${!order[@]}"; do
  order_pos[${order[$i]}]=$i
done

# --- Helpers ----------------------------------------------------------------

# Fetches a crate's sparse index file into "$workdir/index_<crate>" and prints
# the HTTP status, 200 or 404; anything else is an error. The request carries
# `Cache-Control: no-cache`, which asks the CDN in front of the index not to
# serve a cached copy; whether index.crates.io honours it is not verified.
index_fetch() {
  local crate="$1" code
  # A failed curl prints 000 (or nothing), which the case below refuses.
  code=$(curl -sS --retry 3 -A "$USER_AGENT" -H 'Cache-Control: no-cache' \
    -o "$workdir/index_$crate" -w '%{http_code}' "${INDEX_URL}/$(index_path "$crate")") || true
  case "$code" in
    200 | 404) printf '%s' "$code" ;;
    *)
      echo "::error::crates.io index answered ${code} for ${crate}" >&2
      return 1
      ;;
  esac
}

# Prints "<checksum> <yanked>" (yanked is true or false) for crate@version from
# the sparse index, or nothing when the crate or that version is not published.
# Anything but a 200 or a 404 from the index is an error, not "not published".
# Callers assign the output first (`entry=$(...)`) so that error stops the run:
# a failure inside `read <<<"$(...)"` or `[ -z "$(...)" ]` would be swallowed
# and read as "not published".
published_cksum() {
  local crate="$1" version="$2" code
  code=$(index_fetch "$crate") || return 1
  [ "$code" = 200 ] || return 0
  jq -r --arg v "$version" 'select(.vers == $v) | "\(.cksum) \(.yanked // false)"' "$workdir/index_$crate"
}

# Prints "yes" when the crate has any version on the sparse index, "no" when
# the index does not know it. Callers assign the output first, as for
# published_cksum.
index_has_crate() {
  local code
  code=$(index_fetch "$1") || return 1
  if [ "$code" = 200 ]; then echo yes; else echo no; fi
}

# Downloads crate@version from crates.io, checks it against the index checksum
# $4, and prints the differences from the local .crate $3 on one line, joined
# with "; ": files whose contents differ, files only in one of them and files
# whose mode differs (diff alone ignores modes). The two files cargo regenerates
# per commit (.cargo_vcs_info.json, Cargo.lock; the crate root's only) are left
# out. Prints nothing when the crates are the same. Fails, printing nothing,
# when any step of the comparison fails: the download, the checksum, an unpack,
# or diff itself. Callers assign the output first.
differing_files() {
  local crate="$1" version="$2" local_crate="$3" remote="$4"
  local name="${crate}-${version}" dir="$workdir/compare_$1"
  local published="$dir/published/$name" local_tree="$dir/local/$name"
  local file mode path status=0
  mkdir -p "$dir/published" "$dir/local" || return 1
  curl -fsSL --retry 3 -A "$USER_AGENT" -o "$dir/published.crate" \
    "${DOWNLOAD_URL}/${crate}/${name}.crate" || return 1
  if [ "$(sha256sum "$dir/published.crate" | cut -d' ' -f1)" != "$remote" ]; then
    echo "::error::the ${crate}@${version} downloaded from crates.io does not match the index checksum ${remote}" >&2
    return 1
  fi
  # -p keeps the modes the archives carry, whatever the umask.
  tar -xzpf "$dir/published.crate" -C "$dir/published" || return 1
  tar -xzpf "$local_crate" -C "$dir/local" || return 1
  [ -d "$published" ] && [ -d "$local_tree" ] || return 1
  for file in .cargo_vcs_info.json Cargo.lock; do
    rm -f -- "$published/$file" "$local_tree/$file" || return 1
  done
  # diff exits 0 for the same and 1 for a difference; anything else, or a
  # status that disagrees with what it printed, is trouble, not an answer.
  diff -rq "$published" "$local_tree" >"$dir/diff.txt" || status=$?
  case "$status:$([ -s "$dir/diff.txt" ] && echo some || echo none)" in
    0:none | 1:some) ;;
    *) return 1 ;;
  esac
  # "Files <p>/a and <l>/a differ" becomes "a"; "Only in <p>/d: f" becomes
  # "d/f (only in published)".
  sed -E \
    -e "s#^Files ${published}/(.*) and ${local_tree}/.* differ\$#\\1#" \
    -e "s#^Only in ${published}/?(.*): (.*)\$#\\1/\\2 (only in published)#" \
    -e "s#^Only in ${local_tree}/?(.*): (.*)\$#\\1/\\2 (only in local)#" \
    -e 's#^/##' "$dir/diff.txt" >"$dir/report.txt" || return 1
  # Modes of the files both have.
  (cd "$published" && find . -type f -printf '%m %P\n') >"$dir/modes.txt" || return 1
  while IFS=' ' read -r mode path; do
    [ -f "$local_tree/$path" ] || continue
    if [ "$(stat -c %a "$local_tree/$path")" != "$mode" ]; then
      echo "${path} (mode ${mode} published, $(stat -c %a "$local_tree/$path") here)" >>"$dir/report.txt"
    fi
  done <"$dir/modes.txt"
  paste -sd ';' "$dir/report.txt" | sed 's/;/; /g' || return 1
  rm -rf -- "$dir"
}

# Prints what the crates.io API says of crate@version: "yes" (200), "no" (404)
# or "unknown" for any other answer or none (a 5xx, a 403, no connection). The
# API and the index can disagree while the index lags.
api_version_state() {
  local code
  code=$(curl -sS --retry 3 -A "$USER_AGENT" -o /dev/null -w '%{http_code}' \
    "${API_URL}/$1/$2" 2>/dev/null) || true
  case "$code" in
    200) echo yes ;;
    404) echo no ;;
    *) echo unknown ;;
  esac
}

# Success when the crates.io API lists crate@version; an answer that is not a
# plain yes counts as no.
api_has_version() {
  [ "$(api_version_state "$1" "$2")" = yes ]
}

# After a failed upload: did crate@version land anyway? Asks the API until it
# answers yes or no, for up to LANDED_CHECKS asks. Prints a notice and waits
# for the index on yes (returns 0), returns 1 on no, and returns 2 with an error
# when the API never gave an answer, or the index never lists the version: an
# upload is never repeated on a guess. Callers run it on the left of `||`, where
# errexit is off inside it, so every step that can fail returns explicitly.
check_landed() {
  local crate="$1" version="$2" i state
  for ((i = 0; i < LANDED_CHECKS; i++)); do
    state=$(api_version_state "$crate" "$version")
    case "$state" in
      yes)
        echo "::notice::${crate}@${version} landed on crates.io despite the failure"
        wait_for_index "$crate" "$version" || return 2
        return 0
        ;;
      no) return 1 ;;
    esac
    # No wait after the last ask.
    [ "$i" -lt $((LANDED_CHECKS - 1)) ] && sleep "$INDEX_POLL_SECS"
  done
  echo "::error::cannot tell whether ${crate}@${version} landed on crates.io: the API gave no answer after ${LANDED_CHECKS} asks, and uploading again could fail on a version that exists"
  return 2
}

# Waits until the sparse index lists crate@version, so dependents resolve it.
wait_for_index() {
  local crate="$1" version="$2" waited=0
  local entry
  while :; do
    # An index error fails the wait; check_landed calls this with errexit off.
    entry=$(published_cksum "$crate" "$version") || return 1
    [ -z "$entry" ] || return 0
    if [ "$waited" -ge "$INDEX_WAIT_SECS" ]; then
      echo "::error::${crate}@${version} is still not in the sparse index after ${INDEX_WAIT_SECS}s"
      return 1
    fi
    sleep "$INDEX_POLL_SECS"
    waited=$((waited + INDEX_POLL_SECS))
  done
}

# Seconds slept on 429s so far, across every crate of this run.
rate_waited=0

# Publishes one crate. Three failures are retried, each with its own bound:
#   - a 429, after the wait the server names plus a random delay, until the
#     run's waits would pass RATE_LIMIT_MAX_WAIT_SECS;
#   - a server error (5xx, "Application Error"). The upload may still commit
#     after the error, so the API is asked whether it landed (which counts as
#     published) right away and again after the wait, before the upload is
#     repeated; an upload refused as already existing after such an error is
#     the same question. An API that does not answer is waited out, never read
#     as "not landed";
#   - cargo's resolver not finding a dependency, which is a crate uploaded
#     moments ago and not yet visible to cargo: wait for the dependency's
#     entry in the index, then retry.
# Anything else fails at once.
publish_crate() {
  local crate="$1" version="$2" log="$workdir/publish_$1.log"
  local server_errors=0 lags=0 wait_info wait_secs jitter reason dep landed recheck=false
  while :; do
    if [ "$recheck" = true ]; then
      recheck=false
      landed=0
      check_landed "$crate" "$version" || landed=$?
      case "$landed" in
        0) return 0 ;;
        2) return 1 ;;
      esac
    fi
    if CARGO_REGISTRY_TOKEN="$token" cargo publish -p "$crate" --locked ${verify_args[@]+"${verify_args[@]}"} 2>&1 | tee "$log"; then
      wait_for_index "$crate" "$version"
      return 0
    fi
    if is_rate_limited "$log"; then
      wait_info=$(rate_limit_wait "$log")
      jitter=$((RANDOM % (RATE_LIMIT_JITTER_SECS + 1)))
      if [ -n "$wait_info" ]; then
        wait_secs=$((${wait_info%% *} + jitter))
        reason="until ${wait_info#* }"
      else
        wait_secs=$((FALLBACK_WAIT_SECS + jitter))
        reason="no parsable timestamp"
      fi
      # A wait that would end past the limit is never started.
      if [ $((rate_waited + wait_secs)) -gt "$RATE_LIMIT_MAX_WAIT_SECS" ]; then
        echo "::error::publish failed for ${crate}: still rate limited after waiting ${rate_waited}s in this run, and the next wait of ${wait_secs}s would pass the ${RATE_LIMIT_MAX_WAIT_SECS}s limit"
        return 1
      fi
      echo "::warning::rate limited publishing ${crate}, sleeping ${wait_secs}s (${reason}, ${jitter}s of it random)"
      sleep "$wait_secs"
      rate_waited=$((rate_waited + wait_secs))
    elif is_server_error "$log"; then
      landed=0
      check_landed "$crate" "$version" || landed=$?
      case "$landed" in
        0) return 0 ;;
        2) return 1 ;;
      esac
      server_errors=$((server_errors + 1))
      if [ "$server_errors" -gt "$SERVER_ERROR_RETRIES" ]; then
        echo "::error::publish failed for ${crate} after ${SERVER_ERROR_RETRIES} server-error retries"
        return 1
      fi
      echo "::warning::crates.io server error publishing ${crate}, retrying in ${SERVER_ERROR_WAIT_SECS}s (${server_errors}/${SERVER_ERROR_RETRIES})"
      sleep "$SERVER_ERROR_WAIT_SECS"
      recheck=true
    elif [ "$server_errors" -gt 0 ] && is_already_uploaded "$log"; then
      # An earlier attempt's upload committed after its error: crates.io now
      # refuses ours as a duplicate. That is a success once the API says so.
      landed=0
      check_landed "$crate" "$version" || landed=$?
      case "$landed" in
        0) return 0 ;;
        2) return 1 ;;
      esac
      echo "::error::publish failed for ${crate}: crates.io says the version exists, but its API does not list ${crate}@${version}"
      return 1
    elif is_resolver_lag "$log"; then
      dep=$(resolver_lag_dependency "$log")
      # Only a dependency this run publishes or has verified, one before this
      # crate in the order, is worth waiting for: another would only delay a
      # real error until the index wait is spent.
      if [ -n "$dep" ] && [ -z "${version_of[$dep]:-}" ]; then
        echo "::error::publish failed for ${crate}: cargo cannot resolve '${dep}', which is not a workspace crate"
        return 1
      fi
      if [ -n "$dep" ] && { [ -z "${order_pos[$dep]:-}" ] || [ "${order_pos[$dep]}" -ge "${order_pos[$crate]}" ]; }; then
        echo "::error::publish failed for ${crate}: cargo cannot resolve '${dep}', which this run does not publish before ${crate}"
        return 1
      fi
      lags=$((lags + 1))
      if [ "$lags" -gt "$LAG_RETRIES" ]; then
        echo "::error::publish failed for ${crate}: its dependencies are still not resolvable after ${LAG_RETRIES} retries"
        return 1
      fi
      if [ -n "$dep" ]; then
        echo "::warning::${crate}'s dependency ${dep} is not resolvable yet, waiting for ${dep}@${version_of[$dep]} in the index (${lags}/${LAG_RETRIES})"
        wait_for_index "$dep" "${version_of[$dep]}"
      else
        echo "::warning::${crate}'s dependencies are not resolvable yet, retrying in ${LAG_RETRY_SECS}s (${lags}/${LAG_RETRIES})"
      fi
      # The index can list a version before cargo's resolver, which reads
      # through a cache, sees it.
      sleep "$LAG_RETRY_SECS"
    else
      echo "::error::publish failed for ${crate} (not a rate limit, a server error or a resolver lag)"
      return 1
    fi
  done
}

# --- Package and preflight --------------------------------------------------

# One pass over the index decides both modes. A yanked version fails the run,
# as does an index error (hence `entry=$(...)` on its own line), and each
# crate's remote checksum is recorded for the comparison below.
declare -A remote_sum=()
yanked_found=0
bumped_crate=""
for crate in "${order[@]}"; do
  version=${version_of[$crate]}
  entry=$(published_cksum "$crate" "$version")
  read -r remote yanked <<<"$entry"
  if [ -z "$remote" ]; then
    known=$(index_has_crate "$crate")
    if [ "$known" = yes ]; then
      echo "${crate}@${version} is not on crates.io yet (the crate is, at other versions)"
      bumped_crate=${bumped_crate:-$crate}
    else
      echo "${crate}@${version} is not on crates.io yet (a new crate)"
    fi
  elif [ "$yanked" = true ]; then
    echo "::error::version ${version} of ${crate} is yanked on crates.io; cut a new version"
    yanked_found=1
  else
    remote_sum[$crate]=$remote
  fi
done
if [ "$yanked_found" -ne 0 ]; then
  exit 1
fi

# The packages the checksums below are taken from, in both modes: a dry run
# compares a published version against this tree just as a real run does.
# --no-verify: the build is the caller's CI, and `cargo publish` verifies again.
package_args=()
for crate in "${order[@]}"; do
  package_args+=(-p "$crate")
done
cargo package --locked --no-verify "${package_args[@]}"

target_dir=$(jq -r .target_directory "$workdir/metadata.json")

# A version already on crates.io is skipped, which is right for a re-run of the
# same tag and wrong when that upload is some other code (a version published
# earlier from another tree): the release would publish the other crates
# against it, permanently. So every crate already published at its version is
# checked against this tree. A checksum match is enough. A mismatch is not
# proof: cargo packs the commit sha (.cargo_vcs_info.json) and the workspace
# Cargo.lock into every .crate, so a crate whose version was not bumped never
# matches when packaged from a later commit. Then the published .crate is
# downloaded and compared file by file (contents and modes) with those two left
# out: only they differing means the crate is unchanged (skip), anything else
# means the sources changed without a version bump. Cargo.toml is compared as
# packaged, never normalised: a difference there, even one only another cargo
# version causes, counts as a change rather than risk skipping changed code.
#
# Versions are bumped only when a release is cut, so between cuts a published
# crate's sources normally differ. A changed crate fails a real run, and a dry
# run too when the commit is a release candidate: a crate already on crates.io
# (at another version) is not there at this one, so a bump has happened. A crate
# new to crates.io does not make it one, or adding a crate between cuts would
# fail every changed crate until the next bump. Otherwise the dry run only
# warns, or every push to the default branch would fail. A comparison that
# cannot be made fails in every case.
release_candidate=false
if [ -n "$bumped_crate" ]; then
  release_candidate=true
  echo "::notice::release candidate: ${bumped_crate}@${version_of[$bumped_crate]} is not on crates.io, though other versions of ${bumped_crate} are (a name taken earlier counts too)"
fi
stale_published=()
verified=" "
mismatch=0
for crate in "${order[@]}"; do
  version=${version_of[$crate]}
  remote=${remote_sum[$crate]:-}
  [ -n "$remote" ] || continue
  local_crate="${target_dir}/package/${crate}-${version}.crate"
  local_sum=$(sha256sum "$local_crate" | cut -d' ' -f1)
  if [ "$remote" = "$local_sum" ]; then
    echo "${crate}@${version} is on crates.io and matches this tree"
    verified="${verified}${crate} "
    continue
  fi
  if ! differing=$(differing_files "$crate" "$version" "$local_crate" "$remote"); then
    echo "::error::${crate}@${version} is already on crates.io with checksum ${remote}, but this tree packages ${local_sum}, and the published crate could not be compared with it. Publishing the rest against it would be permanent."
    mismatch=1
  elif [ -z "$differing" ]; then
    echo "::notice::${crate}@${version} is on crates.io and differs only in .cargo_vcs_info.json and Cargo.lock (packed from another commit): unchanged, version not bumped"
    verified="${verified}${crate} "
  else
    detail="${crate}@${version} is already on crates.io, but this tree's sources differ from that upload (version not bumped?): ${differing}."
    if [[ "; ${differing}; " == *"; Cargo.toml; "* ]]; then
      detail="${detail} Cargo.toml can also differ when packaged by another cargo version."
    fi
    if [ "$dry_run" = true ] && [ "$release_candidate" = false ]; then
      echo "::warning::${detail} No published crate has been bumped yet, so this dry run passes; a release must bump it."
      stale_published+=("$crate")
    else
      echo "::error::${detail} Cut a new version instead."
      mismatch=1
    fi
  fi
done
if [ "$mismatch" -ne 0 ]; then
  exit 1
fi

# A dry run rehearses what a real run would upload: the crates not yet on
# crates.io. A published one was just compared and has nothing to upload. A
# dependent of it resolves it from crates.io, as cargo does. That is stale code
# when the published crate's sources have changed since (between cuts), so
# nothing is rehearsed then: a crate added since the last cut could fail on
# an API only this tree has. The workspace's own build and package checks cover
# it until the cut, whose dry run is a release candidate and rehearses it.
if [ "$dry_run" = true ]; then
  rehearse_args=()
  rehearsed=()
  for crate in "${order[@]}"; do
    if [ -n "${remote_sum[$crate]:-}" ]; then
      echo "::notice::${crate} ${version_of[$crate]} is already on crates.io; nothing to rehearse"
    elif [ "${#stale_published[@]}" -gt 0 ]; then
      echo "::notice::${crate} is not rehearsed while ${stale_published[*]} changed since the version on crates.io: a rehearsal resolves workspace dependencies from crates.io, not this tree"
    else
      rehearse_args+=(-p "$crate")
      rehearsed+=("$crate")
    fi
  done
  if [ "${#rehearse_args[@]}" -gt 0 ]; then
    # Builds and verifies each package as a real publish would, uploading
    # nothing.
    cargo publish --dry-run --locked ${verify_args[@]+"${verify_args[@]}"} "${rehearse_args[@]}"
    set_output rehearsed "${rehearsed[*]}"
  fi
  echo "Dry run: nothing published."
  exit 0
fi

# --- Publish ----------------------------------------------------------------

published=()
for crate in "${order[@]}"; do
  version=${version_of[$crate]}
  entry=$(published_cksum "$crate" "$version")
  if [ -z "$entry" ] && ! api_has_version "$crate" "$version"; then
    publish_crate "$crate" "$version"
    published+=("$crate")
    # Rewritten per crate so a failure later still reports what went out.
    set_output published "${published[*]}"
    continue
  fi
  # Skip only what the preflight saw in the index and matched: a version this
  # run did not check could be other code.
  case "$verified" in
    *" ${crate} "*)
      echo "::notice::${crate}@${version} already on crates.io and verified, skipping"
      ;;
    *)
      echo "::error::${crate}@${version} exists on crates.io but the preflight did not verify it against the index; re-run once the index has caught up"
      exit 1
      ;;
  esac
done
