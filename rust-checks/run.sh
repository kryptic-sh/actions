#!/usr/bin/env bash
# Run one of rust-checks' cargo checks in the current directory, with the
# features the feature inputs select, and for nextest its extra arguments, or
# the fmt check; or, with --validate, only check those inputs, as the setup's
# `pins` step does so that a refused input fails setup rather than every check
# that reads it.
#
# Usage: run.sh <fmt|doc|build|nextest|doc-tests|--validate>
#   INPUT_FMT                  `true` has --validate check INPUT_FMT_ALIAS
#   INPUT_FMT_ALIAS            a cargo alias the fmt check runs; empty for
#                              `cargo fmt`
#   INPUT_FEATURES             ASCII feature names (`name`, `package/name` or
#                              `package?/name`), separated by commas or
#                              whitespace, passed as one `--features`
#   INPUT_ALL_FEATURES         `true` passes `--all-features`
#   INPUT_NO_DEFAULT_FEATURES  `true` passes `--no-default-features`
#   INPUT_NEXTEST_ARGS         arguments added to `cargo nextest run`, split on
#                              whitespace with no quoting
#   INPUT_CLIPPY_TARGETS       Rust target triples separated by commas or
#                              whitespace; --validate checks them and writes
#                              `clippy-targets=<t1>,<t2>...` to GITHUB_OUTPUT
#                              when set
#
# The commands, each but fmt's with the feature arguments after `--locked`:
#   fmt        cargo fmt --all -- --check, or cargo INPUT_FMT_ALIAS --check
#   doc        cargo doc --workspace --no-deps --locked --keep-going
#   build      cargo build --workspace --locked
#   nextest    cargo nextest run --workspace --locked, then INPUT_NEXTEST_ARGS
#   doc-tests  cargo test --doc --workspace --locked
#
# Every input is checked before cargo runs. The two booleans take `true`,
# `false` or empty (`false`); INPUT_FMT_ALIAS, read only while the fmt check is
# on, is a letter, then ASCII letters, digits, `_` or `-`, and not `fmt` in any
# letter case; `all-features` refuses `features` and `no-default-features`
# beside it, which it would override. INPUT_NEXTEST_ARGS refuses, before any
# `--`, arguments that select packages or the workspace, which every check runs
# over, and arguments that select features, which the feature inputs do for
# every check alike.
set -euo pipefail

check=${1:-}
case "$check" in
  fmt | doc | build | nextest | doc-tests | --validate) ;;
  *)
    echo "usage: run.sh <fmt|doc|build|nextest|doc-tests|--validate>" >&2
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
# The letters are spelled out: a range such as `a-z` can match accented
# letters in a UTF-8 locale.
letters=ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz
alnum=${letters}0123456789
# Cargo's feature-name characters, ASCII only, optionally after a package name
# and a slash, or a `?` and a slash for a weak dependency feature.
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

# Only the fmt check reads the alias, so it is not checked while that is off,
# as a tool's version input is not. The first letter keeps it from being an
# option of cargo's.
fmt_alias=${INPUT_FMT_ALIAS:-}
if [ "$check" = fmt ] || [ "${INPUT_FMT:-}" = true ]; then
  if [ -n "$fmt_alias" ] && ! [[ "$fmt_alias" =~ ^[${letters}][${alnum}_-]*$ ]]; then
    echo "::error::fmt-alias must be a cargo alias name (a letter, then letters, digits, '_' or '-'), not '$fmt_alias'"
    exit 1
  fi
  # cargo's own `fmt` would pass without the repo's options. Any case: a
  # case-insensitive filesystem finds cargo-fmt for `Fmt`.
  if [[ "$fmt_alias" == [Ff][Mm][Tt] ]]; then
    echo "::error::fmt-alias must name the repo's own alias, not cargo's 'fmt'; leave it empty for plain cargo fmt"
    exit 1
  fi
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

targets_text=${INPUT_CLIPPY_TARGETS:-}
targets_text=${targets_text//,/ }
read -ra clippy_targets <<<"${targets_text//$'\n'/ }"
target_re="^[${alnum}][${alnum}_-]*\$"
for target in ${clippy_targets[@]+"${clippy_targets[@]}"}; do
  if ! [[ "$target" =~ $target_re ]]; then
    echo "::error::clippy-targets must be Rust target triples (ASCII letters, digits, '_' or '-', starting with a letter or digit) separated by commas or whitespace, not '$target'"
    exit 1
  fi
done

case "$check" in
  --validate)
    if [ -n "${GITHUB_OUTPUT:-}" ]; then
      targets_csv=
      if [ "${#clippy_targets[@]}" -gt 0 ]; then
        targets_csv=$(IFS=,; echo "${clippy_targets[*]}")
      fi
      echo "clippy-targets=$targets_csv" >>"$GITHUB_OUTPUT"
    fi
    exit 0
    ;;
  # An alias cargo does not know fails as "no such command".
  fmt)
    args=(fmt --all -- --check)
    [ -z "$fmt_alias" ] || args=("$fmt_alias" --check)
    ;;
  doc) args=(doc --workspace --no-deps --locked --keep-going) ;;
  build) args=(build --workspace --locked) ;;
  nextest) args=(nextest run --workspace --locked) ;;
  doc-tests) args=(test --doc --workspace --locked) ;;
esac
[ "$check" = fmt ] || args+=(${features[@]+"${features[@]}"})
[ "$check" != nextest ] || args+=(${nextest[@]+"${nextest[@]}"})
echo "+ cargo ${args[*]}"
cargo "${args[@]}"
