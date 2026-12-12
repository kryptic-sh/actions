#!/usr/bin/env bash
# Runs github-release/release.sh in dry-run mode against the changelog
# fixtures: the good case, and every failure it must refuse.
set -euo pipefail

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
script="$root/github-release/release.sh"
fixtures="$root/tests/fixtures/changelog"
scratch=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/github-release-test.XXXXXX")
trap 'rm -rf -- "$scratch"' EXIT
out="$scratch/out.log"

# release <tag> <changelog> [files]: runs the script, output in $out.
release() {
  INPUT_TAG="$1" INPUT_CHANGELOG="$2" INPUT_FILES="${3:-}" INPUT_DRY_RUN=true \
    bash "$script" >"$out" 2>&1
}

expect_ok() {
  local what="$1"
  shift
  if ! release "$@"; then
    echo "FAIL: ${what}: expected success"
    cat "$out"
    exit 1
  fi
  echo "ok: ${what}"
}

# expect_fail <what> <message fragment> <release args...>
expect_fail() {
  local what="$1" fragment="$2"
  shift 2
  if release "$@"; then
    echo "FAIL: ${what}: expected failure"
    cat "$out"
    exit 1
  fi
  if ! grep -qF -- "$fragment" "$out"; then
    echo "FAIL: ${what}: failed, but without '${fragment}'"
    cat "$out"
    exit 1
  fi
  echo "ok: ${what}"
}

# has <fragment>: the last run's output must contain it.
has() {
  grep -qF -- "$1" "$out" || { echo "FAIL: output lacks '$1'"; cat "$out"; exit 1; }
}

# lacks <fragment>: the last run's output must not contain it.
lacks() {
  if grep -qF -- "$1" "$out"; then echo "FAIL: output has '$1'"; cat "$out"; exit 1; fi
}

expect_ok "good version" v1.0.0 "$fixtures/CHANGELOG.md" "$root/LICENSE
$root/tests/fixtures/changelog/*.md"
has '- The good section: this text is the release body.'
has '- A second entry.'
# The body stops at the next heading and never takes the link block.
lacks 'example.invalid'
lacks '0.9.0'
has "$root/LICENSE"
has 'prerelease=false'
echo "ok: body and file list"

expect_ok "prerelease tag" v0.8.0-rc1 "$fixtures/CHANGELOG.md"
has 'prerelease=true'

expect_fail "missing section" "has 0 sections for v2.0.0" v2.0.0 "$fixtures/CHANGELOG.md"
expect_fail "empty section" "no non-empty section for v0.9.0" v0.9.0 "$fixtures/CHANGELOG.md"
expect_fail "duplicated section" "has 2 sections for v1.0.0" v1.0.0 "$fixtures/CHANGELOG-duplicate.md"
expect_fail "tag without v" "does not start with 'v'" 1.0.0 "$fixtures/CHANGELOG.md"
expect_fail "empty tag" "does not start with 'v'" "" "$fixtures/CHANGELOG.md"
expect_fail "missing changelog" "does not exist" v1.0.0 "$fixtures/nope.md"
expect_fail "unmatched files glob" "matched no file" v1.0.0 "$fixtures/CHANGELOG.md" "$root/no-such-*.bin"

# Several patterns matching one file attach it once.
expect_ok "overlapping patterns" v1.0.0 "$fixtures/CHANGELOG.md" "$root/LICENSE
$root/LIC*"
[ "$(grep -cF -- "$root/LICENSE" "$out")" -eq 1 ] || { echo "FAIL: LICENSE listed twice"; cat "$out"; exit 1; }
# Two different files with one basename cannot both be assets.
mkdir -p "$scratch/a" "$scratch/b"
: >"$scratch/a/same.txt"
: >"$scratch/b/same.txt"
expect_fail "same basename, different paths" "would both be uploaded as 'same.txt'" v1.0.0 "$fixtures/CHANGELOG.md" "$scratch/a/same.txt
$scratch/b/same.txt"
# `**` and `~` are not expanded: no such file, so the glob matches nothing.
tilde='~'
expect_fail "tilde is not expanded" "matched no file" v1.0.0 "$fixtures/CHANGELOG.md" "$tilde/LICENSE"

# --- The real path, with `gh` replaced by a shim and a throwaway repository ---
repo="$scratch/repo"
mkdir "$repo" "$scratch/bin"
git -C "$repo" init -q
git -C "$repo" -c user.name=t -c user.email=t@example.invalid commit -q --allow-empty -m init
git -C "$repo" tag v1.0.0
head=$(git -C "$repo" rev-parse HEAD)
bare="$scratch/bare"
mkdir "$bare"
git -C "$bare" init -q

cat >"$scratch/bin/gh" <<SHIM
#!/usr/bin/env bash
echo "\$*" >>"$scratch/gh-calls"
if [ "\$1 \$2" = "release view" ]; then
  case "\$*" in
    *--json*) printf '%s\n' "\${GH_SHIM_ASSETS:-}"; exit 0 ;;
  esac
  [ -n "\${GH_SHIM_EXISTS:-}" ]
  exit \$?
fi
exit 0
SHIM
chmod +x "$scratch/bin/gh"
calls="$scratch/gh-calls"

# real <dir> <env assignments...>: the non-dry-run script in <dir>, for v1.0.0.
real() {
  local dir="$1"
  shift
  rm -f "$calls"
  (cd "$dir" && env PATH="$scratch/bin:$PATH" INPUT_TAG=v1.0.0 INPUT_CHANGELOG="$fixtures/CHANGELOG.md" \
    INPUT_FILES="$root/LICENSE" INPUT_DRY_RUN=false GH_TOKEN=fake GITHUB_REPOSITORY=o/r \
    GITHUB_REF=refs/tags/v1.0.0 GITHUB_SHA="$head" "$@" bash "$script") >"$out" 2>&1
}

real "$repo" || { echo "FAIL: create"; cat "$out"; exit 1; }
grep -q 'release create v1.0.0' "$calls" || { echo "FAIL: no release create"; cat "$calls"; exit 1; }
echo "ok: creates a new release"

# A re-run does not replace an asset that is already on the release...
if real "$repo" GH_SHIM_EXISTS=1 GH_SHIM_ASSETS=LICENSE; then
  echo "FAIL: replaced an existing asset without overwrite"
  cat "$out"
  exit 1
fi
has "already has an asset named 'LICENSE'"
if grep -qE 'release (upload|edit)' "$calls"; then echo "FAIL: touched the release"; cat "$calls"; exit 1; fi
echo "ok: existing asset refused without overwrite"

# ...unless overwrite is set...
real "$repo" GH_SHIM_EXISTS=1 GH_SHIM_ASSETS=LICENSE INPUT_OVERWRITE=true || { echo "FAIL: overwrite"; cat "$out"; exit 1; }
grep -qE 'release upload v1.0.0 .*--clobber' "$calls" || { echo "FAIL: no clobber upload"; cat "$calls"; exit 1; }
echo "ok: overwrite clobbers"

# ...and a new asset name is attached without --clobber.
real "$repo" GH_SHIM_EXISTS=1 GH_SHIM_ASSETS=other.tar.gz || { echo "FAIL: new asset"; cat "$out"; exit 1; }
grep -qE 'release upload v1.0.0' "$calls" || { echo "FAIL: no upload"; cat "$calls"; exit 1; }
if grep -q -- '--clobber' "$calls"; then echo "FAIL: clobbered a new asset"; cat "$calls"; exit 1; fi
echo "ok: new asset uploaded without clobber"

# A tag that did not trigger the run must still be the commit it runs for.
real "$repo" GITHUB_REF=refs/heads/main || { echo "FAIL: tag at GITHUB_SHA"; cat "$out"; exit 1; }
if real "$repo" GITHUB_REF=refs/heads/main GITHUB_SHA=0000000000000000000000000000000000000000; then
  echo "FAIL: released a tag that is another commit"
  cat "$out"
  exit 1
fi
has "not the commit this run is for"
if real "$bare" GITHUB_REF=refs/heads/main; then
  echo "FAIL: released a tag that is not in the checkout"
  cat "$out"
  exit 1
fi
has "not in this checkout"
if grep -q 'release create' "$calls" 2>/dev/null; then echo "FAIL: created a release"; exit 1; fi
echo "ok: tag must be the run's commit"

echo "github-release: all cases passed"
