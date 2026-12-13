#!/usr/bin/env bash
# Checks ci-verdict/verdict.sh on synthetic `needs` objects: what passes, what
# fails, and that each failure names its reason. No network, no tools beyond
# bash and jq. The action itself runs in the CI self-test, on a real `needs`.
set -euo pipefail

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
verdict="$root/ci-verdict/verdict.sh"

scratch=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/ci-verdict-test.XXXXXX")
trap 'rm -rf -- "$scratch"' EXIT
out="$scratch/out.log"
summary="$scratch/summary.md"

# needs <job=result>...: the JSON of a needs context.
needs() {
  local arg json=
  for arg in "$@"; do
    json+=$(jq -cn --arg k "${arg%%=*}" --arg v "${arg#*=}" '{($k): {result: $v, outputs: {}}}')
  done
  if [ -z "$json" ]; then
    echo '{}'
  else
    printf '%s' "$json" | jq -cs 'add'
  fi
}

# run <needs json> <allow-skipped> <require-success>
run() {
  : >"$summary"
  INPUT_NEEDS=$1 INPUT_ALLOW_SKIPPED=$2 INPUT_REQUIRE_SUCCESS=$3 GITHUB_STEP_SUMMARY=$summary \
    bash "$verdict" >"$out" 2>&1
}

# passes <label> <needs> [allow] [require]
passes() {
  if ! run "$2" "${3:-}" "${4:-}"; then
    echo "FAIL: $1 was refused"
    cat "$out"
    exit 1
  fi
  grep -q 'Every needed job passed' "$out" || { echo "FAIL: $1: no success line"; cat "$out"; exit 1; }
  echo "ok: $1"
}

# refused <label> <reason> <needs> [allow] [require]: fails, and the output
# says why (a fixed string).
refused() {
  if run "$3" "${4:-}" "${5:-}"; then
    echo "FAIL: $1 was accepted"
    cat "$out"
    exit 1
  fi
  grep -qF -- "$2" "$out" || { echo "FAIL: $1 did not fail for its reason, '$2'"; cat "$out"; exit 1; }
  echo "ok: $1 refused"
}

failed_reason='A needed job failed, was cancelled or was skipped'

passes "every job succeeded" "$(needs a=success b=success)"
refused "a failed job" "$failed_reason" "$(needs a=success b=failure)"
refused "a cancelled job" "$failed_reason" "$(needs a=success b=cancelled)"
refused "a skipped job by default" "$failed_reason" "$(needs a=success b=skipped)"
refused "any other result" "$failed_reason" "$(needs a=success b=unknown)"
refused "a failure beside an allowed skip" "$failed_reason" "$(needs a=failure b=skipped)" b
passes "a skip that is allowed" "$(needs a=success b=skipped)" b
passes "an allowed job that succeeded" "$(needs a=success b=success)" b
passes "two skips allowed by name" "$(needs a=skipped b=skipped c=success)" "a b"
passes "skips allowed over several lines" "$(needs a=skipped b=skipped)" $'a\n  b'
refused "a skip not on the list" "$failed_reason" "$(needs a=skipped b=skipped)" a
passes "any skip allowed with *" "$(needs a=skipped b=skipped c=success)" '*'
refused "a failure with *" "$failed_reason" "$(needs a=failure b=skipped)" '*'
refused "a cancellation with *" "$failed_reason" "$(needs a=cancelled b=success)" '*'
passes "a required job that succeeded" "$(needs changes=success a=skipped)" '*' changes
refused "a required job that was skipped" "$failed_reason" "$(needs changes=skipped a=skipped)" '*' changes
refused "a required job that was skipped though listed as allowed" "$failed_reason" \
  "$(needs changes=skipped a=success)" changes changes
refused "a required job that failed" "$failed_reason" "$(needs changes=failure a=skipped)" '*' changes

refused "no jobs" "needs lists no jobs" '{}'
refused "an allow-skipped name that is not needed" "'gone' is named in allow-skipped" \
  "$(needs a=success)" gone
refused "a require-success name that is not needed" "'gone' is named in allow-skipped or require-success" \
  "$(needs a=success)" '' gone
refused "* as a require-success name" "require-success takes job ids" "$(needs a=success)" '' '*'
refused "text that is not JSON" "needs must be the JSON" 'not json'
refused "an empty needs" "needs must be the JSON" ''
refused "a JSON array" "needs must be the JSON" '[{"result":"success"}]'
refused "a job without a result" "needs must be the JSON" '{"a":{"outputs":{}}}'
refused "a result that is not a string" "needs must be the JSON" '{"a":{"result":true}}'
# Two objects back to back are not one needs context: jq would read both.
refused "two objects back to back" "needs must be the JSON" \
  '{"a":{"result":"success"}}{"b":{"result":"success"}}'
refused "two identical objects on two lines" "needs must be the JSON" \
  $'{"a":{"result":"success"}}\n{"a":{"result":"success"}}'

# The table is printed, and written to the step summary, one row per job with
# its verdict.
run "$(needs a=success b=skipped c=failure)" b "" || true
bt='`'
for row in "| ${bt}a${bt} | success | ok |" "| ${bt}b${bt} | skipped | ok (skipped) |" "| ${bt}c${bt} | failure | FAILED |"; do
  grep -qF -- "$row" "$out" || { echo "FAIL: the table has no row '$row'"; cat "$out"; exit 1; }
  grep -qF -- "$row" "$summary" || { echo "FAIL: the step summary has no row '$row'"; cat "$summary"; exit 1; }
done
echo "ok: the table"

# Without a summary file the verdict still works.
if ! (unset GITHUB_STEP_SUMMARY; INPUT_NEEDS=$(needs a=success) bash "$verdict" >"$out" 2>&1); then
  echo "FAIL: no GITHUB_STEP_SUMMARY"
  cat "$out"
  exit 1
fi
echo "ok: no step summary"

echo "all ci-verdict tests passed"
