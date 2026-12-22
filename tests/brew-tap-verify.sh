#!/usr/bin/env bash
# Checks what the brew-tap action rendered for the fixture package, against
# literals written here and not read back from the action or the fixtures'
# checksum files. Used by tests/brew-tap.sh and by the CI self-test.
#   brew-tap-verify.sh <generated|template|arm|template-arm|all-targets|linux|
#     cargo> <directory>
# <directory> is the action's `directory` output. "generated" expects the
# formula the self-test's inputs make for both macOS targets; "template"
# expects the fixture template's; "arm" and "template-arm" the same two for
# aarch64-apple-darwin alone, from the template-arm fixture for the second;
# "all-targets" expects one for all four targets, whether generated or from the
# all-targets template; "linux" one for the Linux targets only. "cargo" expects
# what "arm" does, from a formula generated with no metadata input at all, with
# the description, homepage and license of the workspace fixture crate in
# tests/fixtures/crate-metadata, and every man page and the completions of both
# its binaries.
set -euo pipefail

mode=${1:?usage: brew-tap-verify.sh <generated|template|arm|template-arm|all-targets|linux|cargo> <directory>}
dir=${2:?}
case "$mode" in
  generated | template | arm | template-arm | all-targets | linux | cargo) ;;
  *)
    echo "mode must be generated, template, arm, template-arm, all-targets, linux or cargo, got '${mode}'"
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
  arm | template-arm | cargo)
    # The one url, version and sha256 in the header, in brew style's order, with
    # no CPU or OS branch around them.
    url="  url \"$base/fixtool-v1.0.0-aarch64-apple-darwin.tar.gz\""
    has "$formula" "$url"
    [ "$(grep -xF -A2 -- "$url" "$formula")" = "$url
  version \"1.0.0\"
  sha256 \"$sum_aarch64_darwin\"" ] || fail "the url, version and sha256 are not one block in that order"
    if [ "$mode" = cargo ]; then
      has "$formula" '  desc "Fixture tool for the brew-tap action, from Cargo"'
      has "$formula" '  homepage "https://www.kryptic.sh/projects/fixtool/"'
      has "$formula" '  license any_of: ["MIT", "Apache-2.0"]'
    else
      has "$formula" '  desc "Fixture tool for the brew-tap action"'
      has "$formula" '  license "MIT"'
    fi
    has "$formula" '  depends_on arch: :arm64'
    has "$formula" '  depends_on :macos'
    [ "$(grep -A1 -xF '  depends_on arch: :arm64' "$formula" | tail -n 1)" = '  depends_on :macos' ] ||
      fail "depends_on :macos does not follow depends_on arch: :arm64"
    lacks_text "$formula" x86_64
    lacks_text "$formula" Hardware::CPU
    lacks_text "$formula" linux
    if grep -qE '^[[:space:]]*(else|on_macos)' "$formula"; then fail "the formula has a branch"; fi
    [ "$(grep -c 'url "' "$formula")" -eq 1 ] || fail "the formula does not have exactly one url"
    has "$formula" '    bin.install "fixtool"'
    if [ "$mode" != template-arm ]; then
      has "$formula" '    bin.install "fixtool-extra"'
      has "$formula" '    generate_completions_from_executable(bin/"fixtool", "--completions")'
      if [ "$mode" = cargo ]; then
        has "$formula" '    generate_completions_from_executable(bin/"fixtool-extra", "--completions")'
        has "$formula" '    %w[fixtool fixtool-extra].each do |binary|'
        lacks_text "$formula" '"--man")'
      else
        has "$formula" '    (man1/"fixtool.1").write Utils.safe_popen_read(bin/"fixtool", "--man")'
        has "$formula" '      man1/"fixtool.1",'
      fi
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
