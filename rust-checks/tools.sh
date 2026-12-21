#!/usr/bin/env bash
# The tools rust-checks installs, as the one `tool` list taiki-e/install-action
# takes: cargo-nextest at `nextest-version`, and cargo-audit, cargo-deny and
# cargo-machete when their check is on, each at its version input or, when
# that is empty, at the version its own action (cargo-audit/, cargo-deny/,
# machete/) has as its `version` default, so the default is pinned in one
# place. Every version goes through lib/pinned-version.sh, which refuses
# anything but an exact one.
#
#   INPUT_NEXTEST_VERSION                   exact cargo-nextest version
#   INPUT_AUDIT, INPUT_DENY, INPUT_MACHETE  `true` adds that check's tool
#   INPUT_AUDIT_VERSION, INPUT_DENY_VERSION,
#   INPUT_MACHETE_VERSION                   that tool's version; empty for the
#                                           action's default
#   GITHUB_OUTPUT                           receives `tools=<tool>@<version>,...`
set -euo pipefail

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
scratch=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/rust-checks-tools.XXXXXX")
trap 'rm -rf -- "$scratch"' EXIT

tools=()
# add <tool> <version> <where the version came from>
add() {
  : >"$scratch/out"
  if ! INPUT_VERSION=$2 GITHUB_OUTPUT="$scratch/out" bash "$root/lib/pinned-version.sh" "$1"; then
    echo "::error::no exact $1 version in $3"
    exit 1
  fi
  tools+=("$(sed -n 's/^tool=//p' "$scratch/out")")
}

# add_check <input> <action directory> <tool> <version input>: the tool at
# the version input, or at that action's default when the input is empty.
add_check() {
  local yml="$root/$2/action.yml" version
  if [ -n "$4" ]; then
    add "$3" "$4" "the $1-version input"
    return
  fi
  version=$(sed -n "/^  version:/,/^  [a-z-]*:\$/ s/^    default: '\(.*\)'\$/\1/p" "$yml")
  add "$3" "$version" "the version default of $yml"
}

add cargo-nextest "${INPUT_NEXTEST_VERSION:-}" "the nextest-version input"
[ "${INPUT_AUDIT:-}" != true ] || add_check audit cargo-audit cargo-audit "${INPUT_AUDIT_VERSION:-}"
[ "${INPUT_DENY:-}" != true ] || add_check deny cargo-deny cargo-deny "${INPUT_DENY_VERSION:-}"
[ "${INPUT_MACHETE:-}" != true ] || add_check machete machete cargo-machete "${INPUT_MACHETE_VERSION:-}"

list=$(IFS=,; echo "${tools[*]}")
echo "installing $list"
echo "tools=$list" >>"${GITHUB_OUTPUT:?GITHUB_OUTPUT is not set}"
