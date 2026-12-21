#!/usr/bin/env bash
# Run one of rust-checks' cargo checks in the current directory, with the
# features the feature inputs select, and for nextest its extra arguments; or,
# with --validate, only check those inputs, as the setup's `pins` step does so
# that a refused input fails setup rather than every check that reads it.
#
# Usage: run.sh <doc|build|nextest|doc-tests|--validate>
#   INPUT_FEATURES             ASCII feature names (`name`, `package/name` or
#                              `package?/name`), separated by commas or
#                              whitespace, passed as one `--features`
#   INPUT_ALL_FEATURES         `true` passes `--all-features`
#   INPUT_NO_DEFAULT_FEATURES  `true` passes `--no-default-features`
#   INPUT_NEXTEST_ARGS         arguments added to `cargo nextest run`, split on
#                              whitespace with no quoting
#
# The commands, each with the feature arguments after `--locked`:
#   doc        cargo doc --workspace --no-deps --locked --keep-going
#   build      cargo build --workspace --locked
#   nextest    cargo nextest run --workspace --locked, then INPUT_NEXTEST_ARGS
#   doc-tests  cargo test --doc --workspace --locked
#
# Every input is checked before cargo runs. The two booleans take `true`,
# `false` or empty (`false`); `all-features` refuses `features` and
# `no-default-features` beside it, which it would override. INPUT_NEXTEST_ARGS
# refuses, before any `--`, arguments that select packages or the workspace,
# which every check runs over, and arguments that select features, which the
# feature inputs do for every check alike.
set -euo pipefail

check=${1:-}
case "$check" in
  doc | build | nextest | doc-tests | --validate) ;;
  *)
    echo "usage: run.sh <doc|build|nextest|doc-tests|--validate>" >&2
    exit 2
    ;;
esac

# on <input name> <value>: whether a boolean input is `true`; anything but
# `true`, `false` or empty is refused.
on() {
  case "$2" in
    true) return 0 ;;
    false | '') return 1 ;;
  esac
  echo "::error::$1 must be 'true' or 'false', not '$2'"
  exit 1
}

all_features=
no_default_features=
on all-features "${INPUT_ALL_FEATURES:-}" && all_features=1
on no-default-features "${INPUT_NO_DEFAULT_FEATURES:-}" && no_default_features=1

text=${INPUT_FEATURES:-}
text=${text//,/ }
read -ra names <<<"${text//$'\n'/ }"
# Cargo's feature-name characters, ASCII only, optionally after a package name
# and a slash, or a `?` and a slash for a weak dependency feature. The
# letters are spelled out: a range such as `a-z` can match accented letters in
# a UTF-8 locale.
alnum=ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789
name_re="^([${alnum}_][${alnum}_-]*\\??/)?[${alnum}_][${alnum}_+.-]*\$"
# Written so bash 3.2, macOS's own, takes an empty array under `set -u`.
for name in ${names[@]+"${names[@]}"}; do
  if ! [[ "$name" =~ $name_re ]]; then
    echo "::error::features must be ASCII feature names (name, package/name or package?/name) separated by commas or whitespace, not '$name'"
    exit 1
  fi
done

if [ -n "$all_features" ]; then
  if [ "${#names[@]}" -gt 0 ]; then
    echo "::error::all-features turns on every feature: leave features empty with it"
    exit 1
  fi
  if [ -n "$no_default_features" ]; then
    echo "::error::all-features turns on every feature: leave no-default-features off with it"
    exit 1
  fi
fi

features=()
[ -z "$no_default_features" ] || features+=(--no-default-features)
[ -z "$all_features" ] || features+=(--all-features)
if [ "${#names[@]}" -gt 0 ]; then
  features+=(--features "$(IFS=,; echo "${names[*]}")")
fi

nextest_text=${INPUT_NEXTEST_ARGS:-}
read -ra nextest <<<"${nextest_text//$'\n'/ }"
for arg in ${nextest[@]+"${nextest[@]}"}; do
  case "$arg" in
    --) break ;;
    -p* | --package | --package=* | --workspace | --all | --exclude | --exclude=* | --manifest-path | --manifest-path=*)
      echo "::error::nextest-args must not change which packages run ('$arg'): every check runs over the workspace in working-directory"
      exit 1
      ;;
    -F* | --features | --features=* | --all-features | --no-default-features)
      echo "::error::nextest-args must not select features ('$arg'): use the features, all-features and no-default-features inputs"
      exit 1
      ;;
  esac
done

case "$check" in
  --validate) exit 0 ;;
  doc) args=(doc --workspace --no-deps --locked --keep-going) ;;
  build) args=(build --workspace --locked) ;;
  nextest) args=(nextest run --workspace --locked) ;;
  doc-tests) args=(test --doc --workspace --locked) ;;
esac
args+=(${features[@]+"${features[@]}"})
[ "$check" != nextest ] || args+=(${nextest[@]+"${nextest[@]}"})
echo "+ cargo ${args[*]}"
cargo "${args[@]}"
