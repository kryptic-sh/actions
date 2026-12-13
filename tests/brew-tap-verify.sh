#!/usr/bin/env bash
# Checks what the brew-tap action rendered for the fixture package, against
# literals written here and not read back from the action or the fixtures'
# checksum files. Used by tests/brew-tap.sh and by the CI self-test.
#   brew-tap-verify.sh <generated|template|all-targets|linux> <directory>
# <directory> is the action's `directory` output. "generated" expects the
# formula the self-test's inputs make for the macOS targets; "template"
# expects the fixture template's; "all-targets" expects one for all four
# targets, whether generated or from the all-targets template; "linux" one for
# the Linux targets only.
set -euo pipefail

mode=${1:?usage: brew-tap-verify.sh <generated|template|all-targets|linux> <directory>}
dir=${2:?}
case "$mode" in
  generated | template | all-targets | linux) ;;
  *)
    echo "mode must be generated, template, all-targets or linux, got '${mode}'"
    exit 2
    ;;
esac

# sha256 of "fixture-<target>" plus a newline.
sum_aarch64_darwin=c43c995f4de99f918e877bb85e2198e007ae0f3ec075dfe07a494d032dd4867c
sum_x86_64_darwin=13c95fae2611fc234a273e4b202657e8935531b300163b17ae0de6ff7fd3b59b
sum_aarch64_linux=ee8af5c527b3ddb8d46678f78b8577ba591f8c1bf57660f847570d8a45964704
sum_x86_64_linux=5a7460839a6d9adf4d1fd35912bff04c0a977944c5e1b1c9d26ace8c4d560423

fail() {
  echo "FAIL: $*"
  exit 1
}
has() { grep -qxF -- "$2" "$1" || fail "$(basename "$1") lacks the line: $2"; }
lacks_text() { if grep -qF -- "$2" "$1"; then fail "$(basename "$1") has: $2"; fi; }

formula=$dir/Formula/fixtool.rb
[ -s "$formula" ] || fail "no formula in ${dir}/Formula"
[ "$(find "$dir/Formula" -type f | wc -l)" -eq 1 ] || fail "${dir}/Formula holds more than the one formula"

base=https://github.com/kryptic-sh/actions/releases/download/v1.0.0
# url_and_sha <indent> <target> <sha>: both lines, the sha right after the url.
url_and_sha() {
  local url="${1}url \"$base/fixtool-v1.0.0-$2.tar.gz\"" sha="${1}sha256 \"$3\""
  has "$formula" "$url"
  has "$formula" "$sha"
  [ "$(grep -xF -A1 -- "$url" "$formula" | tail -n 1)" = "$sha" ] ||
    fail "the sha256 does not follow the url of $2"
}

has "$formula" 'class Fixtool < Formula'
# Homebrew's style cops refuse url and sha256 inside on_arm and on_intel.
if grep -qE '^[[:space:]]*on_(arm|intel) do' "$formula"; then fail "the formula has an on_arm or on_intel block"; fi
has "$formula" '  version "1.0.0"'
if grep -qE '(^|[^#])\{[A-Z][A-Z0-9_]*\}' "$formula"; then fail "the formula has an unfilled placeholder"; fi
if [ "$(grep -c 'url "' "$formula")" -ne "$(grep -c 'sha256 "' "$formula")" ]; then fail "urls and sha256 lines differ in number"; fi

case "$mode" in
  generated | template)
    has "$formula" '  license "MIT"'
    has "$formula" '  depends_on :macos'
    has "$formula" '  if Hardware::CPU.arm?'
    has "$formula" '  else'
    url_and_sha '    ' aarch64-apple-darwin "$sum_aarch64_darwin"
    url_and_sha '    ' x86_64-apple-darwin "$sum_x86_64_darwin"
    lacks_text "$formula" linux
    [ "$(grep -c 'url "' "$formula")" -eq 2 ] || fail "the formula does not have exactly two urls"
    has "$formula" '    bin.install "fixtool"'
    has "$formula" '    bin.install "fixtool-extra"'
    has "$formula" '  desc "Fixture tool for the brew-tap action"'
    if [ "$mode" = generated ]; then
      has "$formula" '  homepage "https://github.com/kryptic-sh/actions"'
      has "$formula" '    generate_completions_from_executable(bin/"fixtool", "--completions")'
      lacks_text "$formula" 'shells:'
      has "$formula" '    (man1/"fixtool.1").write Utils.safe_popen_read(bin/"fixtool", "--man")'
    else
      has "$formula" '      fixtool is a fixture.'
      lacks_text "$formula" '--completions'
    fi
    ;;
  all-targets)
    has "$formula" '  license any_of: ["MIT", "Apache-2.0"]'
    has "$formula" '  on_macos do'
    has "$formula" '  on_linux do'
    [ "$(grep -cxF '    if Hardware::CPU.arm?' "$formula")" -eq 2 ] || fail "each OS does not choose its url by CPU"
    lacks_text "$formula" depends_on
    url_and_sha '      ' aarch64-apple-darwin "$sum_aarch64_darwin"
    url_and_sha '      ' x86_64-apple-darwin "$sum_x86_64_darwin"
    url_and_sha '      ' aarch64-unknown-linux-gnu "$sum_aarch64_linux"
    url_and_sha '      ' x86_64-unknown-linux-gnu "$sum_x86_64_linux"
    [ "$(grep -c 'url "' "$formula")" -eq 4 ] || fail "the formula does not have exactly four urls"
    has "$formula" '    bin.install "fixtool"'
    has "$formula" '    bin.install "fixtool-extra"'
    ;;
  linux)
    has "$formula" '  license "MIT"'
    has "$formula" '  depends_on :linux'
    has "$formula" '  if Hardware::CPU.arm?'
    url_and_sha '    ' aarch64-unknown-linux-gnu "$sum_aarch64_linux"
    url_and_sha '    ' x86_64-unknown-linux-gnu "$sum_x86_64_linux"
    lacks_text "$formula" darwin
    lacks_text "$formula" macos
    [ "$(grep -c 'url "' "$formula")" -eq 2 ] || fail "the formula does not have exactly two urls"
    ;;
esac
echo "verified the ${mode} formula in ${dir}"
