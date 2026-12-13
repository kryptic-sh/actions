#!/usr/bin/env bash
# Runs the exact command each of cargo-deny, cargo-audit and machete runs
# (read from its action.yml) against the fixtures in tests/fixtures/checks,
# expecting the clean ones to pass and the others to fail, and the failing ones
# to fail for their reason: a tool that cannot start, or a network outage,
# fails too, and is not a finding.
#
# Usage: check-fixtures.sh [deny] [audit] [machete]   (default: all three)
#
# Needs cargo and the chosen tools on PATH, and network for the advisory
# database. CI runs it in each self-test job, after the action has installed
# the pinned tool.
set -euo pipefail

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
run_in="$root/lib/run-in-directory.sh"

scratch=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/check-fixtures-test.XXXXXX")
trap 'rm -rf -- "$scratch"' EXIT
out="$scratch/out.log"

# A copy, with the vulnerable lockfile put in place: it is committed as
# Cargo.lock.fixture so that dependency scanners do not read it as this
# repository's own.
fixtures="$scratch/fixtures"
cp -r "$root/tests/fixtures/checks" "$fixtures"
mv "$fixtures/audit-bad/Cargo.lock.fixture" "$fixtures/audit-bad/Cargo.lock"

# action_of <tool>: the action directory that runs it.
action_of() {
  case "$1" in
    deny) echo cargo-deny ;;
    audit) echo cargo-audit ;;
    machete) echo machete ;;
  esac
}

# command_of <action>: the command the action's last step runs. The command
# may continue on following lines, as a plain YAML scalar does.
command_of() {
  local cmd
  cmd=$(awk '
    index($0, "run-in-directory.sh\" ") {
      cmd = substr($0, index($0, "run-in-directory.sh\" ") + length("run-in-directory.sh\" "))
      while ((getline line) > 0 && line ~ /^        [^ ]/) cmd = cmd " " substr(line, 9)
      print cmd
    }' "$root/$1/action.yml")
  [ -n "$cmd" ] || { echo "FAIL: no command found in $1/action.yml" >&2; exit 1; }
  printf '%s' "$cmd"
}

# check <tool> <fixture> <pass|fail> [reason]: with a reason, the output must
# contain it (a fixed string).
check() {
  local cmd status=0
  cmd=$(command_of "$(action_of "$1")")
  # The word splitting is the point: the command is a fixed string.
  # shellcheck disable=SC2086
  INPUT_WORKING_DIRECTORY="$fixtures/$2" bash "$run_in" $cmd >"$out" 2>&1 || status=$?
  case "$3:$status" in
    pass:0 | fail:[1-9]*) ;;
    *)
      echo "FAIL: $1 on $2: wanted $3, exit status $status"
      cat "$out"
      exit 1
      ;;
  esac
  if [ -n "${4:-}" ] && ! grep -qF -- "$4" "$out"; then
    echo "FAIL: $1 on $2 did not fail for its reason, '$4'"
    cat "$out"
    exit 1
  fi
  echo "ok: $1 on $2: $3"
}

tools=("$@")
[ ${#tools[@]} -gt 0 ] || tools=(deny audit machete)

for tool in "${tools[@]}"; do
  case "$tool" in
    deny | audit | machete) ;;
    *) echo "FAIL: unknown tool '$tool'"; exit 1 ;;
  esac
  command -v cargo >/dev/null || { echo "FAIL: cargo is not on PATH"; exit 1; }
  command -v "cargo-$tool" >/dev/null || { echo "FAIL: cargo-$tool is not on PATH"; exit 1; }
done

for tool in "${tools[@]}"; do
  case "$tool" in
    deny)
      check deny deny-good pass
      check deny deny-bad fail 'licenses FAILED'
      ;;
    audit)
      check audit audit-good pass
      check audit audit-bad fail RUSTSEC-2021-0003
      ;;
    machete)
      check machete machete-good pass
      check machete machete-ignored pass
      check machete machete-bad fail itoa
      ;;
  esac
done

echo "all check-fixtures tests passed"
