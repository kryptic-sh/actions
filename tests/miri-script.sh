#!/usr/bin/env bash
# Checks miri/run.sh against a `cargo` stand-in that records its arguments, so
# no toolchain and no network are needed: that every line of the tests input
# is one invocation, that cargo is never handed the script's stdin (a test that
# reads stdin would swallow the lines after its own), the default toolchain
# and the validation of its name. The real Miri runs in tests/miri-fixtures.sh
# and in the CI self-test.
set -euo pipefail

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
miri="$root/miri/run.sh"

scratch=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/miri-script-test.XXXXXX")
trap 'rm -rf -- "$scratch"' EXIT
out="$scratch/out.log"
calls="$scratch/calls.log"

# A cargo that logs one line per call. Like a test binary that reads its stdin,
# it reads all of it, and what it read is logged too, so a leak shows.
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
export CALLS="$calls" PATH="$scratch/bin:$PATH"

# run <tests>: runs the script with the stand-in, output in $out and the calls
# in $calls.
run() {
  : >"$calls"
  INPUT_TESTS=$1 bash "$miri" >"$out" 2>&1
}

fail() {
  echo "FAIL: $1"
  cat "$out"
  echo "-- calls:"
  cat "$calls"
  exit 1
}

# The calls cargo saw, without its stdin lines.
args() { grep '^args: ' "$calls"; }

# Three lines are three invocations, after the sysroot build, though cargo
# reads its stdin on each.
run $'--lib\n-p foo -- --skip sys::\n--doc' || fail "three lines failed"
[ "$(args)" = "$(printf 'args: +nightly miri setup\nargs: +nightly miri test --lib\nargs: +nightly miri test -p foo -- --skip sys::\nargs: +nightly miri test --doc')" ] \
  || fail "the lines were not each run, in order"
# Cargo read an empty stdin each time: nothing of the lines reached it.
[ "$(grep -c '^stdin: $' "$calls")" -eq 4 ] || fail "cargo was handed some of the script's stdin"
echo "ok: every line is one invocation, with no stdin passed on"

run '' || fail "empty tests failed"
[ "$(args)" = "$(printf 'args: +nightly miri setup\nargs: +nightly miri test')" ] \
  || fail "empty tests did not run cargo miri test once"
echo "ok: empty tests run once over everything"

run $'\n  \n' || fail "blank lines failed"
[ "$(args | grep -c ' miri test')" -eq 1 ] || fail "blank lines were run as invocations"
echo "ok: blank lines alone run once over everything"

# An empty toolchain is the default, not `cargo +`.
INPUT_TOOLCHAIN='' run '--lib' || fail "empty toolchain failed"
args | grep -qFx 'args: +nightly miri test --lib' || fail "empty toolchain did not default to nightly"
echo "ok: an empty toolchain is nightly"

INPUT_TOOLCHAIN=nightly-2026-07-02 run '--lib' || fail "named toolchain failed"
args | grep -qFx 'args: +nightly-2026-07-02 miri test --lib' || fail "the toolchain was not used"
echo "ok: a named toolchain"

# The first failing line stops the run.
FAIL_ON='-p foo' run $'--lib\n-p foo\n--doc' && fail "a failing line passed"
[ "$(args | grep -c ' miri test')" -eq 2 ] || fail "the run did not stop at the failing line"
echo "ok: the first failing line stops the run"

# MIRIFLAGS is exported from the input only when it is not empty.
cat >"$scratch/bin/cargo" <<'SHIM'
#!/usr/bin/env bash
echo "miriflags: ${MIRIFLAGS-unset}" >>"$CALLS"
SHIM
INPUT_MIRIFLAGS='-Zmiri-disable-isolation' run '--lib' || fail "miriflags failed"
grep -qFx 'miriflags: -Zmiri-disable-isolation' "$calls" || fail "MIRIFLAGS did not reach cargo"
INPUT_MIRIFLAGS='' run '--lib' || fail "empty miriflags failed"
grep -qFx 'miriflags: unset' "$calls" || fail "an empty miriflags set MIRIFLAGS"
echo "ok: miriflags"

# A toolchain that is not a name is refused, also by --check, before cargo runs.
: >"$calls"
if INPUT_TOOLCHAIN='nightly --version' bash "$miri" --check >"$out" 2>&1; then
  fail "a bad toolchain name passed --check"
fi
grep -qF 'toolchain must be a rustup toolchain name' "$out" || fail "wrong message for a bad toolchain"
[ ! -s "$calls" ] || fail "cargo ran for a bad toolchain"
INPUT_TOOLCHAIN='' bash "$miri" --check >"$out" 2>&1 || fail "--check refused the default toolchain"
[ ! -s "$calls" ] || fail "--check ran cargo"
echo "ok: --check"

echo "all miri-script tests passed"
