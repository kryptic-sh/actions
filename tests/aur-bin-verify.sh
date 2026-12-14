#!/usr/bin/env bash
# Checks what the aur-bin action rendered for the fixture package, against
# literals written here and not read back from the action or the fixtures'
# checksum files. Used by tests/aur-bin.sh and by the CI self-test.
#   aur-bin-verify.sh <generated|template|x86_64|template-x86_64> <directory>
# <directory> is the action's `directory` output. "generated" expects the
# PKGBUILD the self-test's inputs make; "template" expects the fixture
# template's, with its LICENSE and install script beside it. The x86_64 modes
# are the x86_64-only release, version 5.0.0, generated and from its template.
set -euo pipefail

mode=${1:?usage: aur-bin-verify.sh <generated|template|x86_64|template-x86_64> <directory>}
dir=${2:?}
version=1.0.0
only_x86=false
case "$mode" in
  generated | template) ;;
  x86_64 | template-x86_64)
    version=5.0.0
    only_x86=true
    ;;
  *)
    echo "mode must be generated, template, x86_64 or template-x86_64, got '${mode}'"
    exit 2
    ;;
esac

# sha256 of "fixture-x86_64" and "fixture-aarch64" plus a newline.
sum_x86_64=20002d1f8c5355ec59999d0885bcb7c07c2d5a5136375fa34dabcb929868a621
sum_aarch64=d1a51ffd55317cd3abc096c8cec9286767ff5cd67a94ffccc88dd76a6d5f6431

fail() {
  echo "FAIL: $*"
  exit 1
}
has() { grep -qxF -- "$2" "$1" || fail "$(basename "$1") lacks the line: $2"; }
lacks() { if grep -qxF -- "$2" "$1"; then fail "$(basename "$1") has the line: $2"; fi; }

pkgbuild=$dir/PKGBUILD
srcinfo=$dir/.SRCINFO
[ -s "$pkgbuild" ] || fail "no PKGBUILD in ${dir}"
[ -s "$srcinfo" ] || fail "no .SRCINFO in ${dir}"

has "$srcinfo" 'pkgbase = fixtool-bin'
has "$srcinfo" 'pkgname = fixtool-bin'
has "$srcinfo" $'\tpkgver = '"$version"
has "$srcinfo" $'\tarch = x86_64'
has "$srcinfo" $'\tprovides = fixtool='"$version"
has "$srcinfo" $'\tconflicts = fixtool'
base=https://github.com/kryptic-sh/actions/releases/download/v$version
asset_x86_64=fixtool-v$version-x86_64-unknown-linux-gnu.tar.gz
asset_aarch64=fixtool-v$version-aarch64-unknown-linux-gnu.tar.gz
has "$srcinfo" $'\tsource_x86_64 = '"$asset_x86_64::$base/$asset_x86_64"
has "$srcinfo" $'\tsha256sums_x86_64 = '"$sum_x86_64"
has "$pkgbuild" "sha256sums_x86_64=('$sum_x86_64')"
if [ "$only_x86" = true ]; then
  # Nothing of the architecture the release lacks.
  if grep -q aarch64 "$srcinfo"; then fail "the .SRCINFO mentions aarch64"; fi
  if grep -q aarch64 "$pkgbuild"; then fail "the PKGBUILD mentions aarch64"; fi
  has "$pkgbuild" "arch=('x86_64')"
else
  has "$srcinfo" $'\tarch = aarch64'
  has "$srcinfo" $'\tsource_aarch64 = '"$asset_aarch64::$base/$asset_aarch64"
  has "$srcinfo" $'\tsha256sums_aarch64 = '"$sum_aarch64"
  has "$pkgbuild" "sha256sums_aarch64=('$sum_aarch64')"
fi
if grep -qE '(^|[^$])\{[A-Z][A-Z0-9_]*\}' "$pkgbuild"; then fail "the PKGBUILD has an unfilled placeholder"; fi

if [ "$mode" = generated ] || [ "$mode" = x86_64 ]; then
  [ ! -e "$dir/LICENSE" ] || fail "a LICENSE came from nowhere in generated mode"
  if [ "$mode" = generated ]; then
    has "$srcinfo" $'\tpkgrel = 3'
    has "$srcinfo" $'\tlicense = MIT'
    has "$srcinfo" $'\tlicense = Apache-2.0'
    has "$srcinfo" $'\tdepends = glibc'
    has "$srcinfo" $'\toptdepends = vulkan-driver: a Vulkan driver'
    has "$pkgbuild" '# Maintainer: Fixture <fixture at kryptic dot sh>'
    has "$pkgbuild" $'    install -Dm755 "$srcdir/fixtool" "$pkgdir/usr/bin/fixtool"'
    has "$pkgbuild" $'    install -Dm755 "$srcdir/fixtool-extra" "$pkgdir/usr/bin/fixtool-extra"'
    has "$pkgbuild" $'    "$srcdir/fixtool" --completions fish >"$srcdir/fixtool.fish"'
    has "$pkgbuild" $'    install -Dm644 "$srcdir/fixtool.fish" "$pkgdir/usr/share/fish/vendor_completions.d/fixtool.fish"'
    if grep -qF /dev/stdin "$pkgbuild"; then fail "the PKGBUILD pipes the binary into install"; fi
    has "$pkgbuild" $'    install -Dm644 "$srcdir/fixtool.man" "$pkgdir/usr/share/man/man1/fixtool.1"'
  else
    has "$srcinfo" $'\tpkgrel = 1'
    has "$srcinfo" $'\tlicense = MIT'
    if grep -qF -- '--completions' "$pkgbuild"; then fail "the PKGBUILD runs the binary"; fi
  fi
elif [ "$mode" = template ]; then
  has "$srcinfo" $'\tpkgrel = 2'
  has "$srcinfo" $'\tinstall = fixtool-bin.install'
  lacks "$pkgbuild" 'pkgver={VERSION}'
  has "$pkgbuild" "pkgver=$version"
  [ -s "$dir/fixtool-bin.install" ] || fail "the install script is not beside the PKGBUILD"
  [ -s "$dir/LICENSE" ] || fail "the LICENSE is not beside the PKGBUILD"
else
  has "$srcinfo" $'\tpkgrel = 1'
  lacks "$pkgbuild" 'pkgver={VERSION}'
  has "$pkgbuild" "pkgver=$version"
fi
echo "verified the ${mode} PKGBUILD and .SRCINFO in ${dir}"
