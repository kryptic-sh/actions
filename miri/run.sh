#!/usr/bin/env bash
# Build miri's sysroot and run `cargo miri test` once per line of INPUT_TESTS,
# in the current directory, for the miri action.
#
#   INPUT_TOOLCHAIN  toolchain miri runs on (default "nightly")
#   INPUT_TESTS      one invocation's arguments per line (default: none, so one
#                    run over everything)
#   INPUT_MIRIFLAGS  exported as MIRIFLAGS when not empty
#
# With `--check` it only validates the toolchain name and exits, so the action
# can refuse a bad one before installing anything.
#
# Every cargo call names the toolchain with `+`, which outranks both a repo's
# rust-toolchain.toml and `rustup override`. The arguments are split on
# whitespace and never evaluated by a shell. Cargo reads no stdin: the lines
# come from a here-string, and a test that read it would swallow the rest.
set -euo pipefail

toolchain=${INPUT_TOOLCHAIN:-nightly}
if ! [[ "$toolchain" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]]; then
  echo "::error::toolchain must be a rustup toolchain name, got '${toolchain}'"
  exit 1
fi

[ "${1:-}" = --check ] && exit 0

if [ -n "${INPUT_MIRIFLAGS:-}" ]; then
  export MIRIFLAGS=$INPUT_MIRIFLAGS
fi

# A warning in the manifest cargo-miri generates for the sysroot would fail
# this build under `CARGO_BUILD_WARNINGS=deny`; the tests keep the caller's.
echo "+ cargo +${toolchain} miri setup"
CARGO_BUILD_WARNINGS=warn cargo "+${toolchain}" miri setup </dev/null

ran=0
while IFS= read -r line; do
  read -r -a args <<<"$line"
  [ ${#args[@]} -gt 0 ] || continue
  echo "+ cargo +${toolchain} miri test ${args[*]}"
  cargo "+${toolchain}" miri test "${args[@]}" </dev/null
  ran=$((ran + 1))
done <<<"${INPUT_TESTS:-}"

if [ "$ran" -eq 0 ]; then
  echo "+ cargo +${toolchain} miri test"
  cargo "+${toolchain}" miri test </dev/null
fi
