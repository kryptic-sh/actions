#!/usr/bin/env bash
# Checks rust-checks' scripts and action.yml with no toolchain and no network:
# the tool list tools.sh hands install-action (and the versions it takes from
# the check actions), the clippy runs clippy.sh makes and the commands run.sh
# runs, with the fmt-alias, feature inputs, nextest-args and clippy-targets it
# takes or refuses, against a `cargo` stand-in, the verdict verdict.sh reaches
# from step outcomes,
# that the action gates every check on its setup and reads it in that verdict,
# passes those inputs to run.sh, and that its setup steps are rust-setup's, line
# for line but for the lines allowed to differ. The checks themselves run on a
# fixture in the CI self-tests.
set -euo pipefail

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
yml="$root/rust-checks/action.yml"

scratch=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/rust-checks-test.XXXXXX")
trap 'rm -rf -- "$scratch"' EXIT
out="$scratch/out.log"
gh_out="$scratch/github_output"
calls="$scratch/calls.log"

fail() {
  echo "FAIL: $1"
  cat "$out"
  if [ -s "$calls" ]; then
    echo "-- calls:"
    cat "$calls"
  fi
  exit 1
}

# default_of <action directory>: the `version` default in its action.yml,
# read here independently of tools.sh.
default_of() {
  awk '/^  version:$/ { on = 1 } on && /^    default: / { gsub(/\047/, "", $2); print $2; exit }' \
    "$root/$1/action.yml"
}

# tools <script> [VAR=value...]: runs tools.sh, output in $out and $gh_out.
tools() {
  local script=$1
  shift
  : >"$gh_out"
  env INPUT_NEXTEST_VERSION=0.9.152 "$@" GITHUB_OUTPUT="$gh_out" bash "$script" >"$out" 2>&1
}

tools "$root/rust-checks/tools.sh" || fail "the default tool list was refused"
[ "$(cat "$gh_out")" = "tools=cargo-nextest@0.9.152" ] || fail "nextest alone: wrong list $(cat "$gh_out")"
echo "ok: nextest alone by default"

tools "$root/rust-checks/tools.sh" INPUT_AUDIT=true INPUT_DENY=true INPUT_MACHETE=true \
  || fail "the full tool list was refused"
want="tools=cargo-nextest@0.9.152,cargo-audit@$(default_of cargo-audit),cargo-deny@$(default_of cargo-deny),cargo-machete@$(default_of machete)"
[ "$(cat "$gh_out")" = "$want" ] || fail "every tool: wrong list $(cat "$gh_out"), want $want"
echo "ok: each check's tool at its own action's default"

tools "$root/rust-checks/tools.sh" INPUT_DENY=true || fail "deny alone was refused"
[ "$(cat "$gh_out")" = "tools=cargo-nextest@0.9.152,cargo-deny@$(default_of cargo-deny)" ] \
  || fail "deny alone: wrong list $(cat "$gh_out")"
# Only `true` turns a check on.
tools "$root/rust-checks/tools.sh" INPUT_AUDIT=false INPUT_DENY=yes INPUT_MACHETE= || fail "off checks were refused"
[ "$(cat "$gh_out")" = "tools=cargo-nextest@0.9.152" ] || fail "off checks: wrong list $(cat "$gh_out")"
echo "ok: only the checks that are on add a tool"

for bad in latest 0.9 '' '0.9.152,cargo-deny@0.1.0'; do
  if tools "$root/rust-checks/tools.sh" INPUT_NEXTEST_VERSION="$bad"; then
    fail "nextest-version '$bad' was accepted"
  fi
  grep -qF 'no exact cargo-nextest version in the nextest-version input' "$out" \
    || fail "nextest-version '$bad': wrong message"
  [ ! -s "$gh_out" ] || fail "nextest-version '$bad' wrote an output"
done
echo "ok: an inexact nextest-version is refused"

# A version input wins over the action's default, is checked the same way, and
# is ignored while its check is off.
tools "$root/rust-checks/tools.sh" INPUT_DENY=true INPUT_DENY_VERSION=0.19.7 INPUT_AUDIT_VERSION=latest \
  || fail "deny-version was refused"
[ "$(cat "$gh_out")" = "tools=cargo-nextest@0.9.152,cargo-deny@0.19.7" ] || fail "deny-version: wrong list $(cat "$gh_out")"
tools "$root/rust-checks/tools.sh" INPUT_AUDIT=true INPUT_AUDIT_VERSION=0.22.2 INPUT_MACHETE=true \
  INPUT_MACHETE_VERSION=0.9.2 || fail "audit-version and machete-version were refused"
[ "$(cat "$gh_out")" = "tools=cargo-nextest@0.9.152,cargo-audit@0.22.2,cargo-machete@0.9.2" ] \
  || fail "audit-version and machete-version: wrong list $(cat "$gh_out")"
for check in audit deny machete; do
  upper=$(echo "$check" | tr '[:lower:]' '[:upper:]')
  if tools "$root/rust-checks/tools.sh" "INPUT_$upper=true" "INPUT_${upper}_VERSION=0.19"; then
    fail "an inexact $check-version was accepted"
  fi
  grep -qF "in the $check-version input" "$out" || fail "an inexact $check-version: wrong message"
  [ ! -s "$gh_out" ] || fail "an inexact $check-version wrote an output"
done
echo "ok: a version input wins over the default, and must be exact"

# A check action whose default cannot be read fails, naming its action.yml,
# rather than installing an unpinned tool.
tree="$scratch/tree"
mkdir -p "$tree/rust-checks" "$tree/lib" "$tree/cargo-deny"
cp "$root/rust-checks/tools.sh" "$tree/rust-checks/"
cp "$root/lib/pinned-version.sh" "$tree/lib/"
sed '/^  version:$/,/^  [a-z-]*:$/ s/^    default: .*$/    default: latest/' "$root/cargo-deny/action.yml" \
  >"$tree/cargo-deny/action.yml"
if tools "$tree/rust-checks/tools.sh" INPUT_DENY=true; then
  fail "an unreadable cargo-deny default was accepted"
fi
grep -qF "no exact cargo-deny version in the version default of $tree/cargo-deny/action.yml" "$out" \
  || fail "an unreadable default: wrong message"
[ ! -s "$gh_out" ] || fail "an unreadable default wrote an output"
echo "ok: an unreadable default is refused"

# clippy.sh against a cargo that logs each call and fails on FAIL_ON.
mkdir "$scratch/bin"
cat >"$scratch/bin/cargo" <<'SHIM'
#!/usr/bin/env bash
echo "args: $*" >>"$CALLS"
if [ -n "${FAIL_ON:-}" ] && [[ "$*" == *"$FAIL_ON"* ]]; then
  exit 1
fi
echo "stdin: $(cat)" >>"$CALLS"
SHIM
chmod +x "$scratch/bin/cargo"

# clippy <mode> <extra> <sets> [FAIL_ON] [targets]: runs clippy.sh with the
# stand-in; <mode> is empty, --feature-sets or --targets.
clippy() {
  : >"$calls"
  CALLS="$calls" PATH="$scratch/bin:$PATH" FAIL_ON=${4:-} INPUT_EXTRA_CLIPPY_ARGS=$2 \
    INPUT_FEATURE_SETS=$3 INPUT_CLIPPY_TARGETS=${5:-} \
    bash "$root/rust-checks/clippy.sh" ${1:+"$1"} </dev/null >"$out" 2>&1
}
args() { grep '^args: ' "$calls" || true; }
base='args: clippy --workspace --all-targets --locked'
pkgbase='args: clippy --all-targets --locked'

clippy '' '' '' || fail "a plain run failed"
[ "$(args)" = "$base -- -D warnings" ] || fail "a plain run: wrong call"
clippy '' $'--all-features\n--exclude  big' '' || fail "extra args failed"
[ "$(args)" = "$base --all-features --exclude big -- -D warnings" ] || fail "extra args: wrong call"
# The plain run never reads the feature sets.
clippy '' '' '--features a' || fail "a plain run with feature sets failed"
[ "$(args)" = "$base -- -D warnings" ] || fail "a plain run read the feature sets"
echo "ok: one run, with the extra arguments"

# Blank lines alone are no feature sets: no run, and a notice.
clippy --feature-sets '' $'\n  \n' || fail "blank feature sets failed"
[ -z "$(args)" ] || fail "blank feature sets ran clippy"
grep -qF '::notice::clippy-feature-sets has no non-blank line' "$out" || fail "blank feature sets: no notice"
echo "ok: blank feature sets run nothing"

sets=$'--features a\n\n  --no-default-features   --features b\n--features c'
clippy --feature-sets --all-features "$sets" || fail "three feature sets failed"
[ "$(args)" = "$(printf '%s\n' "$base --all-features --features a -- -D warnings" \
  "$base --all-features --no-default-features --features b -- -D warnings" \
  "$base --all-features --features c -- -D warnings")" ] || fail "three feature sets: wrong calls"
[ "$(grep -c '^stdin: $' "$calls")" -eq 3 ] || fail "cargo was handed some of the feature sets as stdin"
echo "ok: one run per feature set, in order, with no stdin passed on"

# A line selecting packages runs without --workspace, which would override the
# selection; one that does not keeps it, `--profile` included.
clippy --feature-sets '' $'-p infr-cli --features profile\n--package=a\n-pb\n--package c\n--profile dev' \
  || fail "package feature sets failed"
[ "$(args)" = "$(printf '%s\n' "$pkgbase -p infr-cli --features profile -- -D warnings" \
  "$pkgbase --package=a -- -D warnings" "$pkgbase -pb -- -D warnings" \
  "$pkgbase --package c -- -D warnings" "$base --profile dev -- -D warnings")" ] \
  || fail "package feature sets: wrong calls"
# Packages in the extra arguments apply to every run, the plain one too.
clippy '' '-p core' '' || fail "packages in the extra args failed"
[ "$(args)" = "$pkgbase -p core -- -D warnings" ] || fail "packages in the extra args: wrong call"
clippy --feature-sets '-p core' '--features a' || fail "packages in the extra args, with a set, failed"
[ "$(args)" = "$pkgbase -p core --features a -- -D warnings" ] || fail "packages in the extra args, with a set: wrong call"
echo "ok: selecting packages drops --workspace, and only then"

# A run whose arguments already name the workspace (`--workspace`, or its alias
# `--all`) is not given a second one, which cargo refuses.
clippy '' '--workspace --all-features' '' || fail "--workspace in the extra args failed"
[ "$(args)" = "$pkgbase --workspace --all-features -- -D warnings" ] || fail "--workspace in the extra args: wrong call"
clippy --feature-sets '' $'--workspace --features a\n--all\n--features b' || fail "--workspace in a feature set failed"
[ "$(args)" = "$(printf '%s\n' "$pkgbase --workspace --features a -- -D warnings" \
  "$pkgbase --all -- -D warnings" "$base --features b -- -D warnings")" ] \
  || fail "--workspace in a feature set: wrong calls"
echo "ok: a --workspace already given is not added again"

if clippy --feature-sets '' "$sets" 'features b'; then
  fail "a failing feature set passed"
fi
[ "$(args | wc -l)" -eq 3 ] || fail "a failing feature set stopped the runs after it"
grep -qxF '::error::clippy failed with: --no-default-features --features b' "$out" \
  || fail "a failing feature set was not named"
[ "$(grep -c '::error::' "$out")" -eq 1 ] || fail "a passing feature set was named as failed"
echo "ok: a failing feature set fails the step, after every set ran"

if clippy '' '' '' 'clippy'; then
  fail "a failing plain run passed"
fi
echo "ok: a failing plain run fails the step"

for case in 'extra-clippy-args|-- -W clippy::pedantic|' 'clippy-feature-sets||--features a
--features b -- -W x'; do
  name=${case%%|*}
  rest=${case#*|}
  if clippy --feature-sets "${rest%%|*}" "${rest#*|}"; then
    fail "a '--' in $name was accepted"
  fi
  grep -qF "::error::$name must not contain '--'" "$out" || fail "a '--' in $name: wrong message"
  [ -z "$(args)" ] || fail "a '--' in $name: cargo ran before the refusal"
done
echo "ok: a '--' in either input is refused before anything runs"

# --targets runs once per target triple, with extra-clippy-args, carrying on
# past a failed target and refusing invalid tokens before anything runs.
clippy --targets '' '' '' $' \n , \n ' || fail "blank clippy-targets failed"
[ -z "$(args)" ] || fail "blank clippy-targets ran clippy"
grep -qF '::notice::clippy-targets has no target' "$out" || fail "blank clippy-targets: no notice"
echo "ok: blank clippy-targets runs nothing"

targets=$'aarch64-apple-darwin, x86_64-pc-windows-msvc\n  x86_64-pc-windows-gnu'
clippy --targets --all-features '' '' "$targets" || fail "three clippy-targets failed"
[ "$(args)" = "$(printf '%s\n' "$base --all-features --target aarch64-apple-darwin -- -D warnings" \
  "$base --all-features --target x86_64-pc-windows-msvc -- -D warnings" \
  "$base --all-features --target x86_64-pc-windows-gnu -- -D warnings")" ] || fail "three clippy-targets: wrong calls"
[ "$(grep -c '^stdin: $' "$calls")" -eq 3 ] || fail "cargo was handed some of clippy-targets as stdin"
clippy --targets '-p core' '' '' 'aarch64-apple-darwin' || fail "clippy-targets with -p failed"
[ "$(args)" = "$pkgbase -p core --target aarch64-apple-darwin -- -D warnings" ] || fail "clippy-targets with -p: wrong call"
echo "ok: one run per target triple, with extra-clippy-args and no stdin passed on"

if clippy --targets '' '' 'windows-msvc' "$targets"; then
  fail "a failing target passed"
fi
[ "$(args | wc -l)" -eq 3 ] || fail "a failing target stopped the runs after it"
grep -qxF '::error::clippy failed for target: x86_64-pc-windows-msvc' "$out" \
  || fail "a failing target was not named"
[ "$(grep -c '::error::' "$out")" -eq 1 ] || fail "a passing target was named as failed"
echo "ok: a failing target fails the step, after every target ran"

# shellcheck disable=SC2016
for bad in '-p' '--target' '--' '_bad' 'a;b' '$(id)' 'a/b' 'a.b' 'caf'$'\xc3\xa9'; do
  if clippy --targets '' '' '' "aarch64-apple-darwin $bad"; then
    fail "clippy-targets '$bad' was accepted by clippy.sh"
  fi
  grep -qxF "::error::clippy-targets must be Rust target triples (ASCII letters, digits, '_' or '-', starting with a letter or digit) separated by commas or whitespace, not '$bad'" \
    "$out" || fail "clippy-targets '$bad': wrong message"
  [ -z "$(args)" ] || fail "clippy-targets '$bad': cargo ran before the refusal"
done
echo "ok: invalid clippy-targets tokens are refused by clippy.sh before anything runs"

# run.sh with the same stand-in: each check's command, with the feature inputs
# on all four and nextest-args on nextest alone.
# run_check <check> [VAR=value...]
run_check() {
  local check=$1
  shift
  : >"$calls"
  env CALLS="$calls" PATH="$scratch/bin:$PATH" "$@" bash "$root/rust-checks/run.sh" "$check" </dev/null >"$out" 2>&1
}

# each_check <label> <feature arguments> <nextest arguments> [VAR=value...]
each_check() {
  local label=$1 feat=$2 next=$3 check want
  shift 3
  for check in doc build nextest doc-tests; do
    run_check "$check" "$@" || fail "$label: $check failed"
    case "$check" in
      doc) want='args: doc --workspace --no-deps --locked --keep-going' ;;
      build) want='args: build --workspace --locked' ;;
      nextest) want='args: nextest run --workspace --locked' ;;
      doc-tests) want='args: test --doc --workspace --locked' ;;
    esac
    want="$want${feat:+ $feat}"
    [ "$check" != nextest ] || want="$want${next:+ $next}"
    [ "$(args)" = "$want" ] || fail "$label: $check: wrong call $(args), want $want"
  done
}

each_check "no inputs" '' ''
each_check "false booleans" '' '' INPUT_ALL_FEATURES=false INPUT_NO_DEFAULT_FEATURES=false
echo "ok: with no feature input, each check's command is unchanged"

each_check "a feature list" '--features a,my-crate/fuzzing,b_c,d-e.f+g,dep?/weak' '' \
  INPUT_FEATURES=$'a, my-crate/fuzzing\n b_c,,d-e.f+g dep?/weak'
each_check "all-features" '--all-features' '' INPUT_ALL_FEATURES=true
each_check "no-default-features" '--no-default-features' '' INPUT_NO_DEFAULT_FEATURES=true
each_check "no-default-features with features" '--no-default-features --features x' '' \
  INPUT_NO_DEFAULT_FEATURES=true INPUT_FEATURES=x
echo "ok: the feature inputs reach every check"

# What follows a `--` goes to the test binaries, so it is not checked.
each_check "nextest-args" '--all-features' '--no-fail-fast --retries 2 -- -p x' \
  INPUT_ALL_FEATURES=true INPUT_NEXTEST_ARGS=$'--no-fail-fast\n--retries  2 -- -p x'
echo "ok: nextest-args reach nextest alone"

# The fmt check is cargo fmt, or the alias fmt-alias names; neither takes the
# feature arguments.
run_check fmt INPUT_ALL_FEATURES=true || fail "fmt failed"
[ "$(args)" = 'args: fmt --all -- --check' ] || fail "fmt: wrong call $(args)"
for name in fmtv F fmt_v-2; do
  run_check fmt INPUT_ALL_FEATURES=true INPUT_FMT_ALIAS="$name" || fail "fmt-alias '$name' was refused"
  [ "$(args)" = "args: $name --check" ] || fail "fmt-alias '$name': wrong call $(args)"
  run_check --validate INPUT_FMT=true INPUT_FMT_ALIAS="$name" || fail "--validate refused fmt-alias '$name'"
done
if run_check fmt INPUT_FMT_ALIAS=fmtv FAIL_ON=fmtv; then
  fail "a failing fmt-alias run passed"
fi
echo "ok: fmt runs cargo fmt, or the fmt-alias, with no feature argument"

# shellcheck disable=SC2016 # a command substitution to refuse, not to run
for bad in '-V' '--config' '2fmt' '_fmt' 'fmtv --check' ' fmtv' 'a;b' '$(id)' 'a=b' 'a.b' 'caf'$'\xc3\xa9' $'fmtv\nx'; do
  for check in fmt --validate; do
    if run_check "$check" INPUT_FMT=true INPUT_FMT_ALIAS="$bad"; then
      fail "fmt-alias '$bad' was accepted by $check"
    fi
    grep -qF "::error::fmt-alias must be a cargo alias name (a letter, then letters, digits, '_' or '-'), not '" "$out" \
      || fail "fmt-alias '$bad': $check: wrong message"
    [ -z "$(args)" ] || fail "fmt-alias '$bad': $check: cargo ran before the refusal"
  done
done
echo "ok: a fmt-alias that is not a plain name is refused"

# cargo's own fmt, in any case, would pass without the repo's options.
for bad in fmt Fmt FMT; do
  for check in fmt --validate; do
    if run_check "$check" INPUT_FMT=true INPUT_FMT_ALIAS="$bad"; then
      fail "fmt-alias '$bad' was accepted by $check"
    fi
    grep -qxF "::error::fmt-alias must name the repo's own alias, not cargo's 'fmt'; leave it empty for plain cargo fmt" \
      "$out" || fail "fmt-alias '$bad': $check: wrong message"
    [ -z "$(args)" ] || fail "fmt-alias '$bad': $check: cargo ran before the refusal"
  done
done
echo "ok: cargo's own fmt is refused as the fmt-alias"

# While fmt is off the alias is not read, as a tool's version is not.
for off in false ''; do
  run_check --validate INPUT_FMT="$off" INPUT_FMT_ALIAS='a;b' || fail "fmt-alias was checked with fmt '$off'"
  [ -z "$(args)" ] || fail "--validate ran cargo"
done
echo "ok: fmt-alias is ignored while fmt is off"

run_check --validate INPUT_FEATURES=a INPUT_ALL_FEATURES=false INPUT_NEXTEST_ARGS=--no-fail-fast \
  || fail "--validate refused valid inputs"
[ -z "$(args)" ] || fail "--validate ran cargo"
if run_check build FAIL_ON=build; then
  fail "a failing build passed"
fi
if run_check clippy; then
  fail "an unknown check was accepted"
fi
grep -qF 'usage: run.sh' "$out" || fail "an unknown check: no usage"
[ -z "$(args)" ] || fail "an unknown check ran cargo"
echo "ok: --validate runs nothing, a failing check fails, an unknown one is refused"

# refused <label> <message> [VAR=value...]: --validate and every check refuse
# it, with the message, before cargo runs.
refused() {
  local label=$1 message=$2 check
  shift 2
  for check in --validate doc build nextest doc-tests; do
    if run_check "$check" "$@"; then
      fail "$label was accepted by $check"
    fi
    grep -qxF "::error::$message" "$out" || fail "$label: $check: wrong message"
    [ -z "$(args)" ] || fail "$label: $check: cargo ran before the refusal"
  done
}

# One is a command substitution, written literally: it must be refused, not run.
# shellcheck disable=SC2016
for bad in 'a;b' '--all-features' 'a/b/c' '$(id)' '/a' 'a/' 'a?' '?/a' 'a??/b' 'a/b?' 'caf'$'\xc3\xa9'; do
  refused "features '$bad'" \
    "features must be ASCII feature names (name, package/name or package?/name) separated by commas or whitespace, not '$bad'" \
    INPUT_FEATURES="ok, $bad"
done
refused "all-features 'yes'" "all-features must be 'true' or 'false', not 'yes'" INPUT_ALL_FEATURES=yes
refused "no-default-features 'True'" "no-default-features must be 'true' or 'false', not 'True'" \
  INPUT_NO_DEFAULT_FEATURES=True
refused "all-features with features" 'all-features turns on every feature: leave features empty with it' \
  INPUT_ALL_FEATURES=true INPUT_FEATURES=a
refused "all-features with no-default-features" \
  'all-features turns on every feature: leave no-default-features off with it' \
  INPUT_ALL_FEATURES=true INPUT_NO_DEFAULT_FEATURES=true
echo "ok: a feature input that is not a feature list or a boolean, or that all-features overrides, is refused"

for arg in -p -pcore --package --package=core --workspace --all --exclude --exclude=core --manifest-path \
  --manifest-path=x/Cargo.toml; do
  refused "nextest-args '$arg'" \
    "nextest-args must not change which packages run ('$arg'): every check runs over the workspace in working-directory" \
    INPUT_NEXTEST_ARGS="--no-fail-fast $arg core"
done
for arg in -F -Ffuzzing --features --features=fuzzing --all-features --no-default-features; do
  refused "nextest-args '$arg'" \
    "nextest-args must not select features ('$arg'): use the features, all-features and no-default-features inputs" \
    INPUT_NEXTEST_ARGS=$'--no-fail-fast\n'"$arg"
done
echo "ok: nextest-args selecting packages or features is refused"

# clippy-targets validation and normalization in run.sh --validate.
: >"$gh_out"
run_check --validate GITHUB_OUTPUT="$gh_out" \
  INPUT_CLIPPY_TARGETS=$'aarch64-apple-darwin, x86_64-pc-windows-msvc\n  x86_64-pc-windows-gnu' \
  || fail "--validate refused valid clippy-targets"
[ "$(cat "$gh_out")" = 'clippy-targets=aarch64-apple-darwin,x86_64-pc-windows-msvc,x86_64-pc-windows-gnu' ] \
  || fail "clippy-targets normalization: wrong output $(cat "$gh_out")"
: >"$gh_out"
run_check --validate GITHUB_OUTPUT="$gh_out" INPUT_CLIPPY_TARGETS=$' \n , ' \
  || fail "--validate refused blank clippy-targets"
[ "$(cat "$gh_out")" = 'clippy-targets=' ] \
  || fail "blank clippy-targets normalization: wrong output $(cat "$gh_out")"
# shellcheck disable=SC2016
for bad in '-p' '--target' '--' '_bad' 'a;b' '$(id)' 'a/b' 'a.b' 'caf'$'\xc3\xa9'; do
  refused "clippy-targets '$bad'" \
    "clippy-targets must be Rust target triples (ASCII letters, digits, '_' or '-', starting with a letter or digit) separated by commas or whitespace, not '$bad'" \
    INPUT_CLIPPY_TARGETS="aarch64-apple-darwin $bad"
done
echo "ok: clippy-targets is validated and normalized by run.sh"

# verdict.sh on synthetic outcomes.
verdict() {
  : >"$gh_out"
  SETUP_OUTCOMES=$1 OUTCOMES=$2 GITHUB_OUTPUT="$gh_out" bash "$root/rust-checks/verdict.sh" >"$out" 2>&1
}
setup_ok=$'pins=success\nresolve=success\nsync=skipped\ninstall=success\ntools=success\n'
passing=$'fmt=skipped\ndoc=success\nclippy=success\nbuild=success\ndoc-tests=skipped\n'
verdict "$setup_ok" "$passing" || fail "passing checks failed"
[ "$(cat "$gh_out")" = $'setup-step=\nfailed=' ] || fail "passing checks: wrong output"
grep -qF 'every check passed' "$out" || fail "passing checks: no verdict line"
echo "ok: success and skipped pass"

if verdict "$setup_ok" $'fmt=failure\ndoc=success\nclippy-feature-sets=failure\nclippy-targets=failure\nnextest=cancelled\ndoc-tests=success'; then
  fail "failing checks passed"
fi
[ "$(cat "$gh_out")" = $'setup-step=\nfailed=fmt clippy-feature-sets clippy-targets nextest' ] || fail "failing checks: wrong output"
grep -qxF '::error::rust-checks: failed: fmt clippy-feature-sets clippy-targets nextest' "$out" \
  || fail "failing checks: not named"
echo "ok: failed checks are named, in order"

# setup_fails <label> <setup outcomes> <step named>
setup_fails() {
  if verdict "$2" $'fmt=skipped\nclippy=skipped\nnextest=skipped\ndoc-tests=skipped'; then
    fail "$1 passed"
  fi
  grep -qxF "::error::rust-checks: setup failed at its '$3' step, so no check ran" "$out" \
    || fail "$1: wrong message"
  [ "$(cat "$gh_out")" = "$(printf 'setup-step=%s\nfailed=setup' "$3")" ] || fail "$1: wrong output"
}
setup_fails "a refused version" $'pins=failure\nresolve=skipped\nsync=skipped\ninstall=skipped\ntools=skipped' pins
setup_fails "a failed sync" $'pins=success\nresolve=success\nsync=failure\ninstall=skipped\ntools=skipped' sync
setup_fails "a failed toolchain install" $'pins=success\nresolve=success\nsync=success\ninstall=failure\ntools=skipped' install
setup_fails "a failed tool install" $'pins=success\nresolve=success\nsync=skipped\ninstall=success\ntools=failure' tools
setup_fails "no setup outcomes" '' unknown
echo "ok: a failed setup fails the verdict as 'setup', naming the step"

# With setup failed every check must be skipped; one that ran anyway, even one
# that passed, is named after `setup`.
setup_failed=$'pins=success\nresolve=success\nsync=skipped\ninstall=failure\ntools=skipped'
if verdict "$setup_failed" $'fmt=skipped\nclippy=success\nbuild=skipped\nnextest=failure'; then
  fail "checks that ran after a failed setup passed"
fi
[ "$(cat "$gh_out")" = $'setup-step=install\nfailed=setup clippy nextest' ] \
  || fail "checks that ran after a failed setup: wrong output"
grep -qxF '::error::rust-checks: clippy ran though setup failed' "$out" || fail "a check that ran after a failed setup: not named"
echo "ok: a check that ran after a failed setup is named"

# The action itself: every step's id, and whether it has continue-on-error.
steps=$(awk '
  function flush() { if (started) print (id == "" ? "-" : id), coe }
  /^    - / { flush(); started = 1; id = ""; coe = 0 }
  /^    - id: / { id = $3 }
  /^      id: / { id = $2 }
  /^      continue-on-error: true$/ { coe = 1 }
  END { flush() }
' "$yml")
# step_of <id>: that step's lines, from its `- id:` to the next step.
step_of() { awk -v id="$1" '/^    - / { on = ($0 == "    - id: " id) } on' "$yml"; }

# Setup is every step before the first check, each with an id the verdict
# reads in order. setup-ok, the verdict and every check's guard key on the
# last of them, which only succeeds when all before it did: keying on an
# earlier one would call a failed tool install a working setup.
setup_ids=$(echo "$steps" | awk '$2 == 1 { exit } { print $1 }')
[ -n "$setup_ids" ] || { echo "FAIL: no setup steps found in $yml"; exit 1; }
if echo "$setup_ids" | grep -qx -- -; then
  echo "FAIL: a setup step has no id"
  exit 1
fi
setup_listed=$(sed -n '/^        SETUP_OUTCOMES: |$/,/^        [A-Z_]*:/ s/^          \([a-z-]*\)=.*$/\1/p' "$yml")
[ "$setup_ids" = "$setup_listed" ] \
  || { printf 'FAIL: setup steps and the verdict differ:\n%s\n--\n%s\n' "$setup_ids" "$setup_listed"; exit 1; }
for id in $setup_ids; do
  grep -qF "          $id=\${{ steps.$id.outcome }}" "$yml" || { echo "FAIL: the verdict does not read $id's outcome"; exit 1; }
done
last=$(echo "$setup_ids" | tail -n 1)
[ "$(sed -n '/^  setup-ok:$/,/^  [a-z-]*:$/ s/^    value: //p' "$yml")" = "\${{ steps.$last.outcome == 'success' }}" ] \
  || { echo "FAIL: setup-ok is not keyed on the last setup step, $last"; exit 1; }
# A setup step runs only after the ones before it succeeded: no `if` but the
# toolchain-file sync's.
for id in $setup_ids; do
  conditions=$(step_of "$id" | grep -E '^      if: ' || true)
  [ -z "$conditions" ] || [ "$conditions" = "      if: steps.resolve.outputs.file != ''" ] \
    || { echo "FAIL: setup step $id has its own condition: $conditions"; exit 1; }
done
echo "ok: $(echo "$setup_ids" | wc -l) setup steps, read by the verdict, setup-ok keyed on $last"

# Every step with continue-on-error is a check, and the verdict reads its
# outcome in the order the checks run: one missing from it would fail without
# failing anything. Each waits for setup, and the optional ones for their input.
checks=$(echo "$steps" | awk '$2 == 1 { print $1 }')
[ -n "$checks" ] || { echo "FAIL: no check steps found in $yml"; exit 1; }
listed=$(sed -n '/^        OUTCOMES: |$/,/^      run:/ s/^          \([a-z-]*\)=.*$/\1/p' "$yml")
[ "$checks" = "$listed" ] || { printf 'FAIL: checks and verdict differ:\n%s\n--\n%s\n' "$checks" "$listed"; exit 1; }
guard="\${{ !cancelled() && steps.$last.outcome == 'success'"
for id in $checks; do
  case "$id" in
    fmt | doc | audit | deny | machete | doc-tests) want="      if: $guard && inputs.$id == 'true' }}" ;;
    clippy-feature-sets | clippy-targets) want="      if: $guard && inputs.$id != '' }}" ;;
    *) want="      if: $guard }}" ;;
  esac
  [ "$(step_of "$id" | grep -E '^      if: ')" = "$want" ] \
    || { echo "FAIL: check $id is not guarded by: $want"; exit 1; }
  grep -qF "          $id=\${{ steps.$id.outcome }}" "$yml" || { echo "FAIL: the verdict does not read $id's outcome"; exit 1; }
done
echo "ok: $(echo "$checks" | wc -l) checks, each waiting for setup (and its input) and read by the verdict"

# The feature inputs reach every check run.sh runs, and setup's `pins` step,
# which refuses them before any check runs; nextest-args reaches nextest and
# `pins`. Each of those checks is run.sh with its own name.
# The lines are workflow expressions, not shell ones.
# shellcheck disable=SC2016
feature_env=(
  '        INPUT_FEATURES: ${{ inputs.features }}'
  '        INPUT_ALL_FEATURES: ${{ inputs.all-features }}'
  '        INPUT_NO_DEFAULT_FEATURES: ${{ inputs.no-default-features }}'
)
# shellcheck disable=SC2016
nextest_env='        INPUT_NEXTEST_ARGS: ${{ inputs.nextest-args }}'
for id in pins doc build nextest doc-tests; do
  body=$(step_of "$id")
  for line in "${feature_env[@]}"; do
    grep -qxF -- "$line" <<<"$body" || { echo "FAIL: step $id does not have: $line"; exit 1; }
  done
  case "$id" in
    pins | nextest) grep -qxF -- "$nextest_env" <<<"$body" || { echo "FAIL: step $id does not have: $nextest_env"; exit 1; } ;;
  esac
  case "$id" in
    pins) want=' --validate' ;;
    *) want=" $id" ;;
  esac
  grep -qE "bash \"\\\$\{\{ github.action_path \}\}/run.sh\"$want\$" <<<"$body" \
    || { echo "FAIL: step $id does not run run.sh$want"; exit 1; }
done
echo "ok: the feature inputs and nextest-args reach run.sh in setup and in the checks"

# fmt-alias reaches setup's `pins` step, with fmt, and the fmt check, which is
# run.sh; only ever through the environment.
# The lines are workflow expressions, not shell ones.
# shellcheck disable=SC2016
alias_env='        INPUT_FMT_ALIAS: ${{ inputs.fmt-alias }}'
for id in pins fmt; do
  grep -qxF -- "$alias_env" <<<"$(step_of "$id")" || { echo "FAIL: step $id does not have: $alias_env"; exit 1; }
done
# shellcheck disable=SC2016
grep -qxF -- '        INPUT_FMT: ${{ inputs.fmt }}' <<<"$(step_of pins)" \
  || { echo "FAIL: step pins is not told whether fmt is on"; exit 1; }
# shellcheck disable=SC2016
grep -qxF -- '      run: bash "${{ github.action_path }}/run.sh" fmt' <<<"$(step_of fmt)" \
  || { echo "FAIL: step fmt does not run run.sh fmt"; exit 1; }
if grep -F 'inputs.fmt-alias' "$yml" | grep -vxF -- "$alias_env" >"$out"; then
  fail "fmt-alias is used outside an env line"
fi
echo "ok: fmt-alias reaches run.sh in setup and in the fmt check, through env"

# clippy-targets reaches setup's `pins` step and the clippy-targets check,
# through env, and never a `run:` script.
# shellcheck disable=SC2016
targets_env='        INPUT_CLIPPY_TARGETS: ${{ inputs.clippy-targets }}'
for id in pins clippy-targets; do
  grep -qxF -- "$targets_env" <<<"$(step_of "$id")" || { echo "FAIL: step $id does not have: $targets_env"; exit 1; }
done
# shellcheck disable=SC2016
grep -qxF -- '      run: bash "${{ github.action_path }}/clippy.sh" --targets' <<<"$(step_of clippy-targets)" \
  || { echo "FAIL: step clippy-targets does not run clippy.sh --targets"; exit 1; }
if grep -F 'inputs.clippy-targets' "$yml" \
  | grep -vxF -- "$targets_env" \
  | grep -vxF -- "      if: $guard && inputs.clippy-targets != '' }}" >"$out"; then
  fail "clippy-targets is used outside an env line or its step guard"
fi
echo "ok: clippy-targets reaches run.sh in setup and clippy.sh in the check, through env"

# Every `run:` names its shell, which a composite step must.
runs=$(grep -cE '^      run: ' "$yml")
shells=$(grep -cE '^      shell: bash$' "$yml")
[ "$runs" -gt 0 ] && [ "$runs" = "$shells" ] || { echo "FAIL: $runs run steps, $shells with shell: bash"; exit 1; }
echo "ok: every run step has shell: bash"

# The setup is rust-setup's whole step list, comments and blank lines aside,
# between `pins` and `tools`. rust-setup's `with:` lines for these
# keys are left out of the comparison, and rust-checks must have exactly the
# line given for each instead (or none, where none is given):
#   components        always clippy, and rustfmt with `fmt`, not an input;
#   target            the validated, comma-separated `clippy-targets` from `pins`;
#   build-warnings    fixed at `deny`; a job's CARGO_BUILD_WARNINGS still wins;
#   cache-key and
#   cache-shared-key  none: one job per OS, keyed by job, OS and architecture;
#   cache-on-failure  an input here, at setup-rust-toolchain's default there;
#   cache-save-if     the input is `save-if` here.
# Two more differences are written back before comparing: rust-checks names
# the sync step (`id: sync`), for the verdict, and reaches
# resolve-toolchain.sh through `../rust-setup/`. Anything else rust-setup
# has, in its steps, their order or their `with:`, rust-checks must have too.
allowed='^        (components|target|build-warnings|cache-key|cache-shared-key|cache-on-failure|cache-save-if): '
# The expected lines are workflow expressions, not shell ones.
# shellcheck disable=SC2016
expected=(
  "        components: \${{ inputs.fmt == 'true' && 'clippy,rustfmt' || 'clippy' }}"
  '        target: ${{ steps.pins.outputs.clippy-targets }}'
  '        build-warnings: deny'
  '        cache-on-failure: ${{ inputs.cache-on-failure }}'
  '        cache-save-if: ${{ inputs.save-if }}'
)
# steps_of <action.yml> <first line to read> <first line not to read>:
# the steps, without comments and blank lines.
steps_of() {
  awk -v start="$2" -v stop="$3" '
    start == "" && /^  steps:$/ { on = 1; next }
    start != "" && $0 == start { on = 1 }
    on && stop != "" && $0 == stop { exit }
    on && !/^ *#/ && !/^ *$/
  ' "$1"
}
rust_setup=$(steps_of "$root/rust-setup/action.yml" '' '' | grep -vE "$allowed")
[ -n "$rust_setup" ] || { echo "FAIL: no steps found in rust-setup"; exit 1; }
rust_checks=$(steps_of "$yml" "    - id: resolve" "    - id: tools")
for line in "${expected[@]}"; do
  [ "$(grep -cxF -- "$line" <<<"$rust_checks")" = 1 ] \
    || { echo "FAIL: rust-checks' setup does not have, once: $line"; exit 1; }
  rust_checks=$(grep -vxF -- "$line" <<<"$rust_checks")
done
# Any other line for those keys is still there, and fails the comparison.
rust_checks=$(sed -e 's|github.action_path }}/../rust-setup/|github.action_path }}/|' \
  -e '/^    - id: sync$/ { N; s/^    - id: sync\n      /    - / }' <<<"$rust_checks")
if ! diff <(echo "$rust_setup") <(echo "$rust_checks") >"$out"; then
  fail "rust-checks' setup differs from rust-setup's steps"
fi
pin_of() { grep -F "uses: $2@" "$root/$1/action.yml" | sed -n 's/.*@\([0-9a-f]\{40\}\) # v[0-9][0-9.]*$/\1/p'; }
[ -n "$(pin_of cargo-deny taiki-e/install-action)" ] || { echo "FAIL: cargo-deny does not pin install-action by commit"; exit 1; }
[ "$(pin_of cargo-deny taiki-e/install-action)" = "$(pin_of rust-checks taiki-e/install-action)" ] \
  || { echo "FAIL: rust-checks and cargo-deny pin different install-action commits"; exit 1; }
if grep -E '^\s*(- )?uses: ' "$yml" | grep -vE '@[0-9a-f]{40} # v[0-9]' >"$out"; then
  fail "rust-checks uses an action that is not pinned by commit"
fi
echo "ok: the same setup as rust-setup, and the check actions' install-action"

echo "all rust-checks tests passed"
