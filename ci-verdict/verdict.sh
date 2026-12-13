#!/usr/bin/env bash
# Decide a workflow's verdict from the `needs` context of its final job, for
# the ci-verdict action.
#
#   INPUT_NEEDS            the caller's `toJSON(needs)`
#   INPUT_ALLOW_SKIPPED    whitespace-separated job ids that may be skipped, or
#                          `*` for every job (default: none)
#   INPUT_REQUIRE_SUCCESS  whitespace-separated job ids that must succeed even
#                          where `*` lets the rest be skipped (default: none)
#   GITHUB_STEP_SUMMARY    where the table is also written, when set
#
# A needed job passes with `success`, or with `skipped` when it is allowed to
# be skipped. `failure`, `cancelled`, any other result and a job that is
# missing fail. Nothing needed at all fails too: a verdict over no jobs says
# nothing. A name in either list that is not among the needed jobs fails, so a
# renamed or removed job cannot leave a stale exception behind.
set -euo pipefail

needs=${INPUT_NEEDS:-}
allow=${INPUT_ALLOW_SKIPPED:-}
require=${INPUT_REQUIRE_SUCCESS:-}

# Slurped, so that several JSON values in the input (jq reads them one after
# another) are one array of several and are refused: exactly one object.
if ! printf '%s' "$needs" | jq -es '
  length == 1 and (.[0] | type == "object" and all(.[]; type == "object" and (.result | type) == "string"))
' >/dev/null 2>&1; then
  echo "::error::needs must be the JSON of the needs context, an object of jobs each with a string result"
  exit 1
fi

# Job ids, one per line, from the whitespace-separated lists.
mapfile -t jobs < <(printf '%s' "$needs" | jq -r 'keys_unsorted[]')
# -d '' reads past newlines, so a list may span lines; it returns 1 at the end.
read -r -d '' -a allowed <<<"$allow" || true
read -r -d '' -a required <<<"$require" || true

if [ ${#jobs[@]} -eq 0 ]; then
  echo "::error::needs lists no jobs, so there is nothing to give a verdict on"
  exit 1
fi

failed=0
listed() {
  local want=$1 name
  shift
  for name in "$@"; do
    [ "$name" = "$want" ] && return 0
  done
  return 1
}

for name in "${allowed[@]}" "${required[@]}"; do
  [ "$name" = '*' ] && continue
  if ! listed "$name" "${jobs[@]}"; then
    echo "::error::'${name}' is named in allow-skipped or require-success but is not one of the needed jobs"
    failed=1
  fi
done
if listed '*' "${required[@]}"; then
  echo "::error::require-success takes job ids, not '*'"
  failed=1
fi

table="| Job | Result | Verdict |"$'\n'"| --- | --- | --- |"
for name in "${jobs[@]}"; do
  result=$(printf '%s' "$needs" | jq -r --arg n "$name" '.[$n].result')
  verdict=FAILED
  case "$result" in
    success) verdict=ok ;;
    skipped)
      if listed "$name" "${required[@]}"; then
        verdict=FAILED
      elif listed "$name" "${allowed[@]}" || listed '*' "${allowed[@]}"; then
        verdict='ok (skipped)'
      fi
      ;;
  esac
  [ "$verdict" = FAILED ] && failed=1
  table+=$'\n'"| \`${name}\` | ${result} | ${verdict} |"
done

printf '%s\n' "$table"
if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
  printf '%s\n' "$table" >>"$GITHUB_STEP_SUMMARY"
fi

if [ "$failed" -ne 0 ]; then
  echo "::error::A needed job failed, was cancelled or was skipped without being allowed to be"
  exit 1
fi
echo "Every needed job passed"
