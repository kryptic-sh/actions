#!/usr/bin/env bash
# Run clippy for rust-checks, in the current directory: once, or with
# --feature-sets once per line of INPUT_FEATURE_SETS, carrying on past a failed
# run so every one is reported.
#
# Usage: clippy.sh [--feature-sets]
#   INPUT_EXTRA_CLIPPY_ARGS  cargo arguments added to every run
#   INPUT_FEATURE_SETS       with --feature-sets: one run per non-blank line,
#                            with that line's cargo arguments added; with none,
#                            nothing runs
#
# Each run is `cargo clippy --workspace --all-targets --locked <extra> <line>
# -- -D warnings`, without `--workspace` when the extra arguments or the line
# select packages (`-p`, `--package`), as cargo would otherwise check every
# member and ignore the selection, or already name the workspace
# (`--workspace`, its alias `--all`), as cargo refuses a second `--workspace`.
# Arguments are split on whitespace, with no quoting. A `--` in either input is
# refused before anything runs: what followed it would be lint flags beside the
# `-D warnings` this script passes.
set -euo pipefail

feature_sets=
case "${1:-}" in
  --feature-sets) feature_sets=1 ;;
  '') ;;
  *)
    echo "usage: clippy.sh [--feature-sets]" >&2
    exit 2
    ;;
esac

extra_text=${INPUT_EXTRA_CLIPPY_ARGS:-}
read -ra extra <<<"${extra_text//$'\n'/ }"

# refuse_separator <input name> <argument...>
refuse_separator() {
  local name=$1 arg
  shift
  for arg in "$@"; do
    if [ "$arg" = -- ]; then
      echo "::error::$name must not contain '--': this action passes the lint flags (-D warnings)"
      exit 1
    fi
  done
}

# sets_scope <argument...>: whether any argument picks packages or already
# names the workspace, so `--workspace` must not be added.
sets_scope() {
  local arg
  for arg in "$@"; do
    case "$arg" in
      -p* | --package | --package=* | --workspace | --all) return 0 ;;
    esac
  done
  return 1
}

# Written so bash 3.2, macOS's own, takes an empty array under `set -u`.
refuse_separator extra-clippy-args ${extra[@]+"${extra[@]}"}

# run <argument...>: one clippy run with the extra arguments and these.
run() {
  local args=(--workspace)
  if sets_scope ${extra[@]+"${extra[@]}"} "$@"; then
    args=()
  fi
  args+=(--all-targets --locked ${extra[@]+"${extra[@]}"} "$@" -- -D warnings)
  echo "+ cargo clippy ${args[*]}"
  cargo clippy "${args[@]}"
}

if [ -z "$feature_sets" ]; then
  run
  exit
fi

# Every line is checked before the first run, and the runs happen outside the
# loop reading the input, so cargo is never handed the lines as its stdin.
lines=()
while IFS= read -r line || [ -n "$line" ]; do
  read -ra words <<<"$line"
  [ "${#words[@]}" -gt 0 ] || continue
  refuse_separator clippy-feature-sets "${words[@]}"
  lines+=("$line")
done <<<"${INPUT_FEATURE_SETS:-}"

if [ "${#lines[@]}" -eq 0 ]; then
  echo "::notice::clippy-feature-sets has no non-blank line, so there is no feature-set run"
  exit 0
fi

failed=()
for line in "${lines[@]}"; do
  read -ra words <<<"$line"
  run "${words[@]}" || failed+=("${words[*]}")
done

if [ "${#failed[@]}" -gt 0 ]; then
  for entry in "${failed[@]}"; do
    echo "::error::clippy failed with: $entry"
  done
  exit 1
fi
