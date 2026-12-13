#!/usr/bin/env bash
# Builds tests/fixtures/rust/warning, which has an unused variable, and checks
# what CARGO_BUILD_WARNINGS does to it: under `deny` the build must fail with
# the warning, under `warn` it must pass and still show it. rust-setup exports
# that variable from its `build-warnings` input, so this is what shows the
# input has an effect and not only that the variable is set.
#
# Usage: warnings-fixture.sh [--inherit] <deny|warn>
# With --inherit the script does not set the variable: it must already be the
# given mode in its environment, as rust-setup exports it to the steps after
# it, so the build shows what the action's input did. Without it the script
# sets the variable itself.
# Needs cargo 1.97 or later on PATH: older cargo ignores the variable.
set -euo pipefail

inherit=
if [ "${1:-}" = --inherit ]; then
  inherit=1
  shift
fi
mode=${1:?usage: warnings-fixture.sh [--inherit] <deny|warn>}
root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)

scratch=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/warnings-fixture-test.XXXXXX")
trap 'rm -rf -- "$scratch"' EXIT
out="$scratch/out.log"
cp -r "$root/tests/fixtures/rust/warning" "$scratch/warning"

if [ -n "$inherit" ]; then
  [ "${CARGO_BUILD_WARNINGS-}" = "$mode" ] \
    || { echo "FAIL: CARGO_BUILD_WARNINGS is '${CARGO_BUILD_WARNINGS-}' in the environment, not '$mode'"; exit 1; }
else
  export CARGO_BUILD_WARNINGS=$mode
fi

status=0
(cd "$scratch/warning" && cargo build) >"$out" 2>&1 || status=$?

case "$mode:$status" in
  deny:[1-9]* | warn:0) ;;
  *)
    echo "FAIL: CARGO_BUILD_WARNINGS=$mode: exit status $status"
    cat "$out"
    exit 1
    ;;
esac
grep -qF 'unused variable' "$out" || { echo "FAIL: the build did not report the warning"; cat "$out"; exit 1; }
echo "ok: CARGO_BUILD_WARNINGS=$mode"
