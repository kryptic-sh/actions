#!/usr/bin/env bash
# The last step of rust-checks: fail when setup failed, naming the setup step,
# or when any check did, naming the checks.
#
#   SETUP_OUTCOMES  one `<setup step>=<outcome>` per line, in the order they
#                   ran; setup succeeded only when the last one is `success`.
#                   The first that is neither `success` nor `skipped` is the
#                   one named as failed.
#   OUTCOMES        one `<check>=<outcome>` per line, in the order the checks
#                   ran; `success` and `skipped` (a check that is off) pass,
#                   anything else fails
#   GITHUB_OUTPUT   receives `setup-step=<setup step>`, the one that failed
#                   (`unknown` when none is marked failed), empty when setup
#                   succeeded; and `failed=<check> <check>...`: empty when
#                   every check passed, `setup` when setup failed. A check that
#                   ran though setup failed, which the checks' guards must
#                   prevent, is named after `setup`.
set -euo pipefail

out=${GITHUB_OUTPUT:?GITHUB_OUTPUT is not set}

last=
failed_step=
while IFS= read -r line || [ -n "$line" ]; do
  [ -n "$line" ] || continue
  last=${line#*=}
  case "$last" in
    success | skipped) ;;
    *) [ -n "$failed_step" ] || failed_step=${line%%=*} ;;
  esac
done <<<"${SETUP_OUTCOMES:-}"

failed=()
if [ "$last" != success ]; then
  failed=(setup)
  failed_step=${failed_step:-unknown}
  echo "::error::rust-checks: setup failed at its '$failed_step' step, so no check ran"
fi
echo "setup-step=$failed_step" >>"$out"

while IFS= read -r line || [ -n "$line" ]; do
  [ -n "$line" ] || continue
  check=${line%%=*}
  outcome=${line#*=}
  printf '%-20s %s\n' "$check" "${outcome:-unknown}"
  if [ "${failed[0]-}" = setup ]; then
    if [ "$outcome" != skipped ]; then
      echo "::error::rust-checks: $check ran though setup failed"
      failed+=("$check")
    fi
    continue
  fi
  case "$outcome" in
    success | skipped) ;;
    *) failed+=("$check") ;;
  esac
done <<<"${OUTCOMES:-}"

echo "failed=${failed[*]-}" >>"$out"
if [ "${failed[0]-}" = setup ]; then
  exit 1
fi
if [ "${#failed[@]}" -gt 0 ]; then
  echo "::error::rust-checks: failed: ${failed[*]}"
  exit 1
fi
echo "rust-checks: every check passed"
