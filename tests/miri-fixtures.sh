#!/usr/bin/env bash
# Runs miri/run.sh, the script the miri action runs, over the fixtures in
# tests/fixtures/miri: the clean one must pass and the one with undefined
# behaviour must fail with miri's own message, so a toolchain that cannot
# start, or a network outage, is not mistaken for a finding.
#
# Needs cargo and a nightly toolchain with the miri component (the action
# installs both; locally `rustup toolchain install nightly --component miri`),
# and network for the sysroot's sources on a first run. Set TOOLCHAIN to run
# on a toolchain other than nightly.
set -euo pipefail

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
run_in="$root/lib/run-in-directory.sh"
miri="$root/miri/run.sh"
export INPUT_TOOLCHAIN=${TOOLCHAIN:-nightly}

scratch=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/miri-fixtures-test.XXXXXX")
trap 'rm -rf -- "$scratch"' EXIT
out="$scratch/out.log"

# Copies, so that cargo's target directory and lockfile stay out of the tree.
cp -r "$root/tests/fixtures/miri" "$scratch/fixtures"
fixtures="$scratch/fixtures"

command -v cargo >/dev/null || { echo "FAIL: cargo is not on PATH"; exit 1; }
cargo "+$INPUT_TOOLCHAIN" miri --version >/dev/null 2>&1 \
  || { echo "FAIL: cargo +$INPUT_TOOLCHAIN miri is not installed"; exit 1; }

# check <label> <fixture> <pass|fail> <tests> [reason...]: with reasons, the
# output must contain each (a fixed string).
check() {
  local label=$1 fixture=$2 want=$3 tests=$4 status=0
  shift 4
  INPUT_WORKING_DIRECTORY="$fixtures/$fixture" INPUT_TESTS=$tests \
    bash "$run_in" bash "$miri" >"$out" 2>&1 || status=$?
  case "$want:$status" in
    pass:0 | fail:[1-9]*) ;;
    *)
      echo "FAIL: $label: wanted $want, exit status $status"
      cat "$out"
      exit 1
      ;;
  esac
  local reason
  for reason in "$@"; do
    grep -qF -- "$reason" "$out" || { echo "FAIL: $label: no '$reason' in the output"; cat "$out"; exit 1; }
  done
  echo "ok: $label: $want"
}

# The clean fixture passes and miri finds nothing in it.
check "clean fixture" good pass '' 'reads_inside_the_slice ... ok'
if grep -qF 'Undefined Behavior' "$out"; then
  echo "FAIL: the clean fixture reported undefined behaviour"
  cat "$out"
  exit 1
fi

check "fixture with undefined behaviour" ub fail '' \
  'Undefined Behavior' 'reads_past_the_slice'

# The filter after `--` runs only the test that is sound, so the failure above
# is the other test's and not the fixture's as a whole.
check "a filter that leaves out the unsound test" ub pass '-- reads_inside_the_slice' \
  'reads_inside_the_slice ... ok'
if grep -qF 'reads_past_the_slice' "$out"; then
  echo "FAIL: the filter ran the unsound test"
  cat "$out"
  exit 1
fi

# One invocation per line, stopping at the first failure: the first line
# passes, the second fails, and a third never runs.
check "a failing second line" ub fail $'-- reads_inside_the_slice\n-- reads_past_the_slice\n--lib -- reads_inside_the_slice' \
  'Undefined Behavior'
[ "$(grep -c '^+ cargo .* miri test' "$out")" -eq 2 ] \
  || { echo "FAIL: the lines did not stop at the first failure"; cat "$out"; exit 1; }

check "blank lines are ignored" good pass $'\n  \n--lib\n\n' 'reads_inside_the_slice ... ok'
[ "$(grep -c '^+ cargo .* miri test' "$out")" -eq 1 ] \
  || { echo "FAIL: a blank line was run as an invocation"; cat "$out"; exit 1; }

# The miriflags input reaches miri: a flag miri does not know is refused by
# miri itself.
INPUT_MIRIFLAGS='-Zmiri-no-such-flag' check "an unknown miri flag" good fail '' 'no-such-flag'

# A toolchain name that is not one is refused before cargo runs.
INPUT_TOOLCHAIN='nightly --version' check "a toolchain that is not a name" good fail '' \
  'toolchain must be a rustup toolchain name'

echo "all miri-fixtures tests passed"
