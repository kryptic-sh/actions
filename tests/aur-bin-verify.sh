#!/usr/bin/env bash
# Checks what the aur-bin action rendered for the fixture package, against
# literals written here and not read back from the action or the fixtures'
# checksum files. Used by tests/aur-bin.sh and by the CI self-test.
#   aur-bin-verify.sh <generated|template|x86_64|template-x86_64|cargo>
#     <directory>
# <directory> is the action's `directory` output. "generated" expects the
# PKGBUILD the self-test's inputs make; "template" expects the fixture
# template's, with its install script beside it. The x86_64 modes are the
# x86_64-only release, version 5.0.0, generated and from its template. "cargo"
# expects the PKGBUILD made with no metadata input at all, from the workspace
# fixture crate in tests/fixtures/crate-metadata. Each has the 0BSD LICENSE the
# action writes, held by the maintainer input in "generated" and by the fixture
# crate's first author in the others.
set -euo pipefail

mode=${1:?usage: aur-bin-verify.sh <generated|template|x86_64|template-x86_64|cargo> <directory>}
dir=${2:?}
version=1.0.0
only_x86=false
# The single fixture crate's first author, the maintainer when no input gives
# one.
holder="Fixture <fixture@example.com>"
case "$mode" in
  generated) holder="Fixture <fixture at kryptic dot sh>" ;;
  template) ;;
  cargo) holder="Fixture Maintainer <maintainer@example.com>" ;;
  x86_64 | template-x86_64)
    version=5.0.0
    only_x86=true
    ;;
  *)
    echo "mode must be generated, template, x86_64, template-x86_64 or cargo, got '${mode}'"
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

# The AUR repository's LICENSE: the 0BSD text, which Arch's RFC 40 puts package
# sources under, with the maintainer as the copyright holder.
{
  echo "Copyright (c) $holder"
  cat <<'LICENSE'

Permission to use, copy, modify, and/or distribute this software for any
purpose with or without fee is hereby granted.

THE SOFTWARE IS PROVIDED "AS IS" AND THE AUTHOR DISCLAIMS ALL WARRANTIES
WITH REGARD TO THIS SOFTWARE INCLUDING ALL IMPLIED WARRANTIES OF
MERCHANTABILITY AND FITNESS. IN NO EVENT SHALL THE AUTHOR BE LIABLE FOR
ANY SPECIAL, DIRECT, INDIRECT, OR CONSEQUENTIAL DAMAGES OR ANY DAMAGES
WHATSOEVER RESULTING FROM LOSS OF USE, DATA OR PROFITS, WHETHER IN AN
ACTION OF CONTRACT, NEGLIGENCE OR OTHER TORTIOUS ACTION, ARISING OUT OF
OR IN CONNECTION WITH THE USE OR PERFORMANCE OF THIS SOFTWARE.
LICENSE
} | cmp -s - "$dir/LICENSE" || fail "the LICENSE beside the PKGBUILD is not the 0BSD text held by '${holder}'"

if [ "$mode" = cargo ]; then
  has "$srcinfo" $'\tpkgrel = 1'
  has "$srcinfo" $'\tpkgdesc = Fixture tool for the kryptic-sh actions, read from Cargo (binary release)'
  has "$srcinfo" $'\turl = https://www.kryptic.sh/projects/fixtool/'
  has "$srcinfo" $'\tlicense = MIT'
  has "$srcinfo" $'\tlicense = Apache-2.0'
  has "$srcinfo" $'\tdepends = glibc'
  has "$srcinfo" $'\toptdepends = vulkan-driver: a Vulkan driver'
  has "$srcinfo" $'\toptdepends = wl-clipboard: copying on Wayland'
  has "$pkgbuild" "# Maintainer: $holder"
  has "$pkgbuild" $'    install -Dm755 "$srcdir/fixtool" "$pkgdir/usr/bin/fixtool"'
  has "$pkgbuild" $'    install -Dm755 "$srcdir/fixtool-extra" "$pkgdir/usr/bin/fixtool-extra"'
  has "$pkgbuild" $'    "$srcdir/fixtool" --completions zsh >"$srcdir/fixtool.zsh"'
  has "$pkgbuild" $'    "$srcdir/fixtool-extra" --completions zsh >"$srcdir/fixtool-extra.zsh"'
  has "$pkgbuild" '    _install_man_pages fixtool'
  has "$pkgbuild" '    _install_man_pages fixtool-extra'
elif [ "$mode" = generated ] || [ "$mode" = x86_64 ]; then
  if [ "$mode" = generated ]; then
    has "$srcinfo" $'\tpkgdesc = The aur-bin action\'s fixture'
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
    has "$pkgbuild" "# Maintainer: $holder"
    if grep -qF -- '--completions' "$pkgbuild"; then fail "the PKGBUILD runs the binary"; fi
  fi
elif [ "$mode" = template ]; then
  has "$srcinfo" $'\tpkgrel = 2'
  has "$srcinfo" $'\tinstall = fixtool-bin.install'
  lacks "$pkgbuild" 'pkgver={VERSION}'
  has "$pkgbuild" "pkgver=$version"
  [ -s "$dir/fixtool-bin.install" ] || fail "the install script is not beside the PKGBUILD"
else
  has "$srcinfo" $'\tpkgrel = 1'
  lacks "$pkgbuild" 'pkgver={VERSION}'
  has "$pkgbuild" "pkgver=$version"
fi
echo "verified the ${mode} PKGBUILD and .SRCINFO in ${dir}"
