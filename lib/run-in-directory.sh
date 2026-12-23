#!/usr/bin/env bash
# Run a check command in the caller's working directory, for the check
# actions, miri and docs-lists.
#
# Usage: run-in-directory.sh <command> [argument...]
#   INPUT_WORKING_DIRECTORY  directory to run in (default ".")
#
# The command is fixed by each action.yml, never taken from an input.
set -euo pipefail

dir=${INPUT_WORKING_DIRECTORY:-.}
if [ ! -d "$dir" ]; then
  echo "::error::working-directory '${dir}' is not a directory"
  exit 1
fi

cd -- "$dir"
echo "+ $* (in ${dir})"
exec "$@"
