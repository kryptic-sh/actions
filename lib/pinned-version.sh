#!/usr/bin/env bash
# Turn a tool name and an exact version into the `name@version` spec that
# taiki-e/install-action takes, shared by cargo-deny, cargo-audit and machete.
#
# Usage: pinned-version.sh <tool>
#   INPUT_VERSION  the version, exactly MAJOR.MINOR.PATCH
#   GITHUB_OUTPUT  receives `tool=<tool>@<version>`
#
# The check runs before anything is installed because install-action reads
# `latest` and partial versions such as `0.22` as a request for whatever is
# newest, and a comma as a list of further tools: none of which is a pin.
set -euo pipefail

tool=${1:?usage: pinned-version.sh <tool>}
version=${INPUT_VERSION:-}

if ! [[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  echo "::error::version must be an exact MAJOR.MINOR.PATCH, got '${version}'"
  exit 1
fi

echo "tool=${tool}@${version}" >>"${GITHUB_OUTPUT:?GITHUB_OUTPUT is not set}"
