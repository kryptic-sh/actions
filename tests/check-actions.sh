#!/usr/bin/env bash
# Checks the helpers shared by cargo-deny, cargo-audit and machete
# (lib/pinned-version.sh, lib/run-in-directory.sh) and what each action.yml
# pins, and that the packaging actions define their shared inputs alike, with
# no tool installed and no network. The tools run against fixtures
# in tests/check-fixtures.sh and in the CI self-tests.
set -euo pipefail

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
pin="$root/lib/pinned-version.sh"
run_in="$root/lib/run-in-directory.sh"

scratch=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/check-actions-test.XXXXXX")
trap 'rm -rf -- "$scratch"' EXIT
out="$scratch/out.log"
gh_out="$scratch/github_output"

# pin_ok <version>: the script accepts it and writes the spec.
pin_ok() {
  : >"$gh_out"
  if ! INPUT_VERSION="$1" GITHUB_OUTPUT="$gh_out" bash "$pin" cargo-deny >"$out" 2>&1; then
    echo "FAIL: version '$1' was refused"
    cat "$out"
    exit 1
  fi
  [ "$(cat "$gh_out")" = "tool=cargo-deny@$1" ] || { echo "FAIL: wrong output for '$1'"; cat "$gh_out"; exit 1; }
}

# pin_refused <label> <version>: the script fails and writes no output.
pin_refused() {
  : >"$gh_out"
  if INPUT_VERSION="$2" GITHUB_OUTPUT="$gh_out" bash "$pin" cargo-deny >"$out" 2>&1; then
    echo "FAIL: $1 was accepted"
    exit 1
  fi
  grep -q 'version must be an exact MAJOR.MINOR.PATCH' "$out" || { echo "FAIL: $1: wrong message"; cat "$out"; exit 1; }
  [ ! -s "$gh_out" ] || { echo "FAIL: $1 wrote an output"; cat "$gh_out"; exit 1; }
}

pin_ok 0.22.3
pin_ok 10.0.12
pin_refused "latest" latest
pin_refused "an empty version" ""
pin_refused "a partial version" 0.22
pin_refused "a v prefix" v0.22.3
pin_refused "a pre-release" 0.22.3-rc.1
pin_refused "a second tool after a comma" "0.22.3,cargo-audit"
pin_refused "a trailing space" "0.22.3 "
pin_refused "a second line" $'0.22.3\ntool=cargo-audit@0.23.0'
echo "ok: version pinning"

# Every action's default is itself an exact version, and the three actions
# call the helpers with the tool's own name.
for action in cargo-deny:cargo-deny cargo-audit:cargo-audit machete:cargo-machete; do
  dir=${action%%:*}
  tool=${action#*:}
  yml="$root/$dir/action.yml"
  default=$(sed -n "/^  version:/,/^  [a-z-]*:\$/ s/^    default: '\\(.*\\)'\$/\\1/p" "$yml")
  [ -n "$default" ] || { echo "FAIL: $yml has no version default"; exit 1; }
  pin_ok "$default"
  grep -qF "pinned-version.sh\" $tool" "$yml" || { echo "FAIL: $yml does not pin $tool"; exit 1; }
  grep -q 'run-in-directory.sh" ' "$yml" || { echo "FAIL: $yml does not run through run-in-directory.sh"; exit 1; }
done
echo "ok: each action's default version"

mkdir -p "$scratch/dir"
# run_in <directory> <command...>, with INPUT_WORKING_DIRECTORY set when given.
run_in() {
  local dir=$1
  shift
  if [ -n "$dir" ]; then
    INPUT_WORKING_DIRECTORY="$dir" bash "$run_in" "$@" >"$out" 2>&1
  else
    (unset INPUT_WORKING_DIRECTORY; bash "$run_in" "$@" >"$out" 2>&1)
  fi
}

run_in "$scratch/dir" pwd || { echo "FAIL: the command did not run"; cat "$out"; exit 1; }
grep -qxF "$scratch/dir" "$out" || { echo "FAIL: the command did not run in the directory"; cat "$out"; exit 1; }
(cd "$scratch/dir" && run_in "" pwd) || { echo "FAIL: no directory given"; cat "$out"; exit 1; }
grep -qxF "$scratch/dir" "$out" || { echo "FAIL: the default is not the current directory"; cat "$out"; exit 1; }
if run_in "$scratch/dir" false; then
  echo "FAIL: a failing command was reported as passing"
  exit 1
fi
if run_in "$scratch/missing" true; then
  echo "FAIL: a missing directory was accepted"
  exit 1
fi
grep -q 'is not a directory' "$out" || { echo "FAIL: wrong message for a missing directory"; cat "$out"; exit 1; }
echo "ok: running in the working directory"

# The inputs the packaging actions share with lib/crate-metadata.sh are defined
# alike in each, and each passes them to its build step.
packaging=(aur-bin alpine-apk brew-tap scoop-bucket)
# input_block <action.yml> <input>: the input's lines, from its name to the
# next input or the end of inputs.
input_block() {
  awk -v name="  $2:" '
    $0 == name { found = 1; print; next }
    found && (/^  [a-z][a-z-]*:$/ || /^[^ ]/) { exit }
    found { print }' "$1"
}
# check_alike <input> <action>...: the input is the same in each action as in
# the first.
check_alike() {
  local input="$1" first="$2" want env_name action yml got
  shift
  want=$(input_block "$root/$first/action.yml" "$input")
  [ "$(wc -l <<<"$want")" -gt 2 ] || { echo "FAIL: no $input input in $first/action.yml"; exit 1; }
  env_name=INPUT_$(tr 'a-z-' 'A-Z_' <<<"$input")
  for action in "$@"; do
    yml="$root/$action/action.yml"
    got=$(input_block "$yml" "$input")
    [ "$got" = "$want" ] || {
      echo "FAIL: $action's $input input differs from $first's"
      diff <(printf '%s\n' "$want") <(printf '%s\n' "$got") || true
      exit 1
    }
    grep -qxF "        $env_name: \${{ inputs.$input }}" "$yml" ||
      { echo "FAIL: $action does not pass $input to its build as $env_name"; exit 1; }
  done
}
for input in package working-directory; do
  check_alike "$input" "${packaging[@]}"
done
echo "ok: the packaging actions define package and working-directory alike"
# Scoop installs no completions or man pages.
for input in completions man doc-binaries; do
  check_alike "$input" aur-bin alpine-apk brew-tap
done
echo "ok: the actions that install completions and man pages define their inputs alike"

echo "all check-actions tests passed"
