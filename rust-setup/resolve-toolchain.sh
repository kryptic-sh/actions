#!/usr/bin/env bash
# Work out which toolchain file, if any, governs `working-directory`, for the
# rust-setup action, the way rustup does: the file in that directory or in the
# nearest parent, up to the workspace.
#
#   INPUT_TOOLCHAIN          the toolchain input, possibly empty
#   INPUT_WORKING_DIRECTORY  directory the action works in (default ".")
#   GITHUB_WORKSPACE         where the search stops (default: the filesystem root)
#   GITHUB_OUTPUT            receives the outputs below
#
# Outputs:
#   src-dir  directory setup-rust-toolchain is pointed at. With no toolchain
#            input it is the directory holding the file, because that action
#            only looks in the directory it is given and would otherwise
#            install `stable` and override a pin one level up. Otherwise it is
#            the working directory.
#            Under Git Bash on Windows it is a native path (`D:/a/app/app`):
#            the directory is used as another step's `working-directory`,
#            which must be a native path, and `/d/a/app/app` is not one.
#            Elsewhere it is unchanged.
#   file     with no toolchain input, the toolchain file to install from, else
#            empty (also for a file that names a `path` toolchain, which there
#            is nothing to install for). The action runs a bare
#            `rustup toolchain install` in src-dir for it, which adds the
#            file's components and targets but keeps an installed channel as
#            it is, then a named install of the toolchain rustup resolved,
#            which syncs the channel: setup-rust-toolchain installs the file's
#            toolchain only when it is missing, so a runner's older
#            preinstalled stable would be the one tested.
#
# The search stops at the workspace, which is this action's choice: rustup
# itself walks up to the filesystem root. A RUSTUP_TOOLCHAIN set in the job
# outranks every file and override, so it is reported.
#
# The toolchain that gets installed is the first of these that exists:
#   1. the toolchain input;
#   2. the nearest rust-toolchain.toml (or rust-toolchain) at or above the
#      working directory, up to the workspace;
#   3. the default, `stable`.
# The log always says which one won. An input that overrides a file is allowed
# (some jobs need nightly whatever the repo pins), but one made by accident is
# how a pinned channel stops being the one CI tests, so it is never silent.
set -euo pipefail

# The walk below stays on POSIX paths, which `dirname` and `[ -f ]` need under
# MSYS. A path handed to anything outside bash goes through here first:
# `cygpath` exists only under MSYS and Cygwin, so elsewhere it is a no-op.
native_path() {
  if command -v cygpath >/dev/null 2>&1; then
    cygpath -m -- "$1"
  else
    printf '%s\n' "$1"
  fi
}

toolchain=${INPUT_TOOLCHAIN:-}
working=${INPUT_WORKING_DIRECTORY:-.}

if [ ! -d "$working" ]; then
  echo "::error::working-directory '${working}' is not a directory"
  exit 1
fi
dir=$(cd -- "$working" && pwd -P)
stop=
if [ -n "${GITHUB_WORKSPACE:-}" ] && [ -d "$GITHUB_WORKSPACE" ]; then
  stop=$(cd -- "$GITHUB_WORKSPACE" && pwd -P)
fi

found=
while :; do
  for name in rust-toolchain.toml rust-toolchain; do
    if [ -f "$dir/$name" ]; then
      found=$dir/$name
      break 2
    fi
  done
  { [ "$dir" = "$stop" ] || [ "$dir" = / ]; } && break
  dir=$(dirname -- "$dir")
done

src_dir=$working
file=
if [ -n "${RUSTUP_TOOLCHAIN:-}" ]; then
  echo "::warning::RUSTUP_TOOLCHAIN='${RUSTUP_TOOLCHAIN}' is set in the job and outranks the toolchain input, files and overrides: cargo runs on it"
fi
if [ -n "$toolchain" ]; then
  if [ -n "$found" ]; then
    echo "::notice::toolchain '${toolchain}' overrides ${found} in ${working} only; leave toolchain empty to follow the file"
  else
    echo "using the toolchain input '${toolchain}'; no toolchain file at or above ${working}"
  fi
elif [ -z "$found" ]; then
  echo "no toolchain input and no toolchain file at or above ${working}; installing stable"
else
  src_dir=$(native_path "$(dirname -- "$found")")
  echo "following ${found}"
  if grep -q '^[[:space:]]*path[[:space:]]*=' "$found"; then
    echo "it names a toolchain by path, so there is nothing to install"
  else
    file=$(native_path "$found")
  fi
fi

{
  echo "src-dir=${src_dir}"
  echo "file=${file}"
} >>"${GITHUB_OUTPUT:?GITHUB_OUTPUT is not set}"
