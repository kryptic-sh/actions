#!/usr/bin/env bash
# Checks what rust-setup and miri share, with no toolchain installed and no
# network: which toolchain file governs a directory (here or in a parent, up to
# the workspace), which file is installed from, the log line saying whether
# the input, a file or the default won, that both actions pin the same
# setup-rust-toolchain and that rust-setup's `toolchain` is empty by default.
# The toolchains themselves are installed in the CI self-tests.
set -euo pipefail

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
resolve_sh="$root/rust-setup/resolve-toolchain.sh"

scratch=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/rust-actions-test.XXXXXX")
trap 'rm -rf -- "$scratch"' EXIT
out="$scratch/out.log"
gh_out="$scratch/github_output"

# A workspace holding a file at its root and a crate below it, a directory with
# none, and a file just above the workspace that must never be found.
ws="$scratch/outside/ws"
mkdir -p "$ws/crates/foo" "$ws/bare" "$scratch/nofile"
printf '[toolchain]\nchannel = "1.85.0"\n' >"$ws/rust-toolchain.toml"
printf '[toolchain]\nchannel = "nightly"\n' >"$scratch/outside/rust-toolchain.toml"
ws=$(cd "$ws" && pwd -P)

# resolve <toolchain> <directory>, in the workspace $WORKSPACE (default $ws):
# runs the script, output in $out and $gh_out.
resolve() {
  : >"$gh_out"
  INPUT_TOOLCHAIN=$1 INPUT_WORKING_DIRECTORY=$2 GITHUB_WORKSPACE=${WORKSPACE:-$ws} GITHUB_OUTPUT=$gh_out \
    bash "$resolve_sh" >"$out" 2>&1
}

# outputs <label> <toolchain> <directory> <src-dir> <file> [log text]
outputs() {
  local label=$1
  resolve "$2" "$3" || { echo "FAIL: $label: the script failed"; cat "$out"; exit 1; }
  [ "$(cat "$gh_out")" = "$(printf 'src-dir=%s\nfile=%s' "$4" "$5")" ] \
    || { echo "FAIL: $label: wrong outputs"; cat "$gh_out"; exit 1; }
  if [ -n "${6:-}" ]; then
    grep -qF -- "$6" "$out" || { echo "FAIL: $label: no '$6' in the log"; cat "$out"; exit 1; }
  elif [ -s "$out" ]; then
    echo "FAIL: $label: unexpected log"
    cat "$out"
    exit 1
  fi
  echo "ok: $label"
}

outputs "a file in the directory" '' "$ws" "$ws" "$ws/rust-toolchain.toml" "following $ws/rust-toolchain.toml"
outputs "a file in a parent is followed from there" '' "$ws/crates/foo" "$ws" "$ws/rust-toolchain.toml" \
  "following $ws/rust-toolchain.toml"
outputs "an input over a file in a parent" nightly "$ws/crates/foo" "$ws/crates/foo" '' \
  "::notice::toolchain 'nightly' overrides $ws/rust-toolchain.toml in $ws/crates/foo only"
outputs "an input over a file in the directory" 1.95.0 "$ws" "$ws" '' "overrides $ws/rust-toolchain.toml"
outputs "no file, no input" '' "$scratch/nofile" "$scratch/nofile" '' \
  "no toolchain input and no toolchain file at or above $scratch/nofile; installing stable"
outputs "no file, an input" stable "$scratch/nofile" "$scratch/nofile" '' \
  "using the toolchain input 'stable'; no toolchain file"
# The search stops at the workspace: the nightly file above it is not found.
mkdir "$scratch/outside/ws2"
WORKSPACE="$scratch/outside/ws2" outputs "a file above the workspace is ignored" '' \
  "$scratch/outside/ws2" "$scratch/outside/ws2" '' "installing stable"

# Whatever the file names, a bare `rustup toolchain install` is what reads it,
# so every kind of file is handed on; only a toolchain named by path is not.
file_case() {
  local label=$1 name=$2 content=$3 want=$4 dir="$scratch/file-$1"
  mkdir -p "$dir"
  printf '%b' "$content" >"$dir/$name"
  outputs "$label" '' "$dir" "$dir" "${want:+$dir/$name}" "following $dir/$name"
}
file_case "a moving channel" rust-toolchain.toml '[toolchain]\nchannel = "stable"\n' yes
file_case "a channel with components and targets" rust-toolchain.toml \
  '[toolchain]\nchannel = "1.85.0"\ncomponents = ["llvm-tools"]\ntargets = ["wasm32-unknown-unknown"]\n' yes
file_case "a single-quoted channel" rust-toolchain.toml "[toolchain]\nchannel = 'stable'\n" yes
file_case "a minor version with a host" rust-toolchain.toml '[toolchain]\nchannel = "1.85-x86_64-unknown-linux-gnu"\n' yes
file_case "a legacy file" rust-toolchain 'nightly\n' yes
file_case "a path toolchain has nothing to install" rust-toolchain.toml '[toolchain]\npath = "/opt/rust"\n' ''
grep -qF 'by path' "$out" || { echo "FAIL: no word about a path toolchain"; cat "$out"; exit 1; }

# Under Git Bash on Windows the outputs must be native paths, converted by
# `cygpath -m`. A stand-in on PATH marks what it converted, and refuses any
# other flag, so this checks the conversion on every OS.
fakebin="$scratch/fakebin"
mkdir "$fakebin"
cat >"$fakebin/cygpath" <<'EOF2'
#!/usr/bin/env bash
[ "$1" = -m ] && [ "$2" = -- ] || { echo "cygpath: unexpected arguments: $*" >&2; exit 2; }
printf 'native:%s\n' "$3"
EOF2
chmod +x "$fakebin/cygpath"
PATH="$fakebin:$PATH" outputs "native paths where cygpath exists" '' "$ws/crates/foo" \
  "native:$ws" "native:$ws/rust-toolchain.toml" "following $ws/rust-toolchain.toml"
pathdir="$scratch/path-toolchain"
mkdir "$pathdir"
printf '[toolchain]\npath = "/opt/rust"\n' >"$pathdir/rust-toolchain.toml"
PATH="$fakebin:$PATH" outputs "a path toolchain, native src-dir" '' "$pathdir" "native:$pathdir" '' "by path"
# Nothing found, or an input given: the working directory is passed on as it
# was written, never converted.
PATH="$fakebin:$PATH" outputs "no file keeps the input directory" '' "$scratch/nofile" "$scratch/nofile" '' "installing stable"
PATH="$fakebin:$PATH" outputs "an input keeps the input directory" nightly "$ws/crates/foo" "$ws/crates/foo" '' "overrides"

# A RUSTUP_TOOLCHAIN in the job outranks all of it, and is reported.
RUSTUP_TOOLCHAIN=nightly outputs "RUSTUP_TOOLCHAIN set in the job" '' "$ws" "$ws" "$ws/rust-toolchain.toml" \
  "::warning::RUSTUP_TOOLCHAIN='nightly' is set in the job"

if resolve '' "$scratch/missing"; then
  echo "FAIL: a missing working directory was accepted"
  exit 1
fi
grep -qF 'is not a directory' "$out" || { echo "FAIL: wrong message for a missing directory"; cat "$out"; exit 1; }
echo "ok: a missing working directory"

# Both actions pin setup-rust-toolchain by the same commit, with its version in
# a comment, and no other third-party action by anything but a commit.
pin_of() {
  grep -F 'uses: actions-rust-lang/setup-rust-toolchain@' "$root/$1/action.yml" \
    | sed -n 's/.*@\([0-9a-f]\{40\}\) # v[0-9][0-9.]*$/\1/p'
}
rust_pin=$(pin_of rust-setup)
miri_pin=$(pin_of miri)
[ -n "$rust_pin" ] || { echo "FAIL: rust-setup does not pin setup-rust-toolchain by commit"; exit 1; }
[ "$rust_pin" = "$miri_pin" ] || { echo "FAIL: rust-setup and miri pin different setup-rust-toolchain commits"; exit 1; }
for action in rust-setup miri; do
  if grep -E '^\s*(- )?uses: ' "$root/$action/action.yml" | grep -vE '@[0-9a-f]{40} # v[0-9]' >"$out"; then
    echo "FAIL: $action uses an action that is not pinned by commit:"
    cat "$out"
    exit 1
  fi
done
echo "ok: the pinned setup-rust-toolchain"

# rust-setup follows the toolchain file only while the input defaults to empty
# and reaches setup-rust-toolchain unchanged.
default=$(sed -n '/^  toolchain:/,/^  [a-z-]*:$/ s/^    default: \(.*\)$/\1/p' "$root/rust-setup/action.yml")
[ "$default" = "''" ] || { echo "FAIL: rust-setup's toolchain defaults to '$default', not empty"; exit 1; }
# The text searched for is a workflow expression, not a shell one.
# shellcheck disable=SC2016
grep -qF 'toolchain: ${{ inputs.toolchain }}' "$root/rust-setup/action.yml" \
  || { echo "FAIL: rust-setup does not pass its toolchain input through"; exit 1; }
# setup-rust-toolchain is pointed at the directory holding the file, and told
# which workspace to cache, which the file's directory would otherwise decide.
# shellcheck disable=SC2016
for want in 'rust-src-dir: ${{ steps.resolve.outputs.src-dir }}' 'cache-workspaces: ${{ inputs.working-directory }}'; do
  grep -qF "$want" "$root/rust-setup/action.yml" || { echo "FAIL: rust-setup lacks '$want'"; exit 1; }
done
echo "ok: rust-setup's toolchain default and directories"

echo "all rust-actions tests passed"
