#!/usr/bin/env bash
# Pure helpers for build.sh, kept apart so tests/alpine-apk.sh can source and
# check them without running a build.

# shellcheck source=../lib/package-checks.sh
source "$(dirname "${BASH_SOURCE[0]}")/../lib/package-checks.sh"

# The longest pkgdesc abuild accepts.
APK_DESCRIPTION_MAX=128

# A pkgdesc abuild accepts the length of.
fits_apk_description() {
  [ "${#1}" -le "$APK_DESCRIPTION_MAX" ]
}

# The one asset naming convention every caller's release uses.
asset_name() {
  printf '%s-v%s-x86_64-unknown-linux-musl.tar.gz\n' "$1" "$2"
}

# An apk pkgver: no hyphen, so a prerelease tag like v1.2.3-rc1 is refused.
is_version() {
  [[ "$1" =~ ^[0-9][0-9A-Za-z._]*$ ]]
}

# Prints the generated APKBUILD.
#   render_generated <name> <version> <description> <url> <license> <maintainer>
#     <depends> <binaries> <completions> <man> <source-url> <sha512>
# <depends> and <binaries> are space-separated; <completions> and <man> are
# "true" or "false".
render_generated() {
  local name="$1" version="$2" desc="$3" url="$4" license="$5" maintainer="$6"
  local depends="$7" binaries="$8" completions="$9" man="${10}"
  local source_url="${11}" sha512="${12}"
  local asset bin shell
  asset=$(asset_name "$name" "$version")

  # \$ in the unquoted heredocs is the APKBUILD's own shell variable.
  cat <<APKBUILD
# Maintainer: $maintainer
pkgname=$name
pkgver=$version
pkgrel=0
pkgdesc="$desc"
url="$url"
arch="x86_64"
license="$license"
APKBUILD
  [ -z "$depends" ] || printf 'depends="%s"\n' "$depends"
  # The release binaries are prebuilt, already stripped, and have no tests.
  cat <<APKBUILD
options="!check !strip"
source="$asset::$source_url"

package() {
APKBUILD
  for bin in $binaries; do
    echo "	install -Dm755 \"\$srcdir/$bin\" \"\$pkgdir/usr/bin/$bin\""
  done
  cat <<APKBUILD
	install -Dm644 "\$srcdir/LICENSE" "\$pkgdir/usr/share/licenses/\$pkgname/LICENSE"
	install -Dm644 "\$srcdir/README.md" "\$pkgdir/usr/share/doc/\$pkgname/README.md"
APKBUILD
  # Written to a file first so a failing binary fails the build, which a
  # pipeline in a plain `sh` would not.
  if [ "$completions" = true ]; then
    for shell in bash zsh fish; do
      echo "	\"\$srcdir/$name\" --completions $shell >\"\$srcdir/completions.$shell\""
    done
    cat <<APKBUILD
	install -Dm644 "\$srcdir/completions.bash" "\$pkgdir/usr/share/bash-completion/completions/$name"
	install -Dm644 "\$srcdir/completions.zsh" "\$pkgdir/usr/share/zsh/site-functions/_$name"
	install -Dm644 "\$srcdir/completions.fish" "\$pkgdir/usr/share/fish/vendor_completions.d/$name.fish"
APKBUILD
  fi
  if [ "$man" = true ]; then
    cat <<APKBUILD
	"\$srcdir/$name" --man >"\$srcdir/man.1"
	gzip -9 "\$srcdir/man.1"
	install -Dm644 "\$srcdir/man.1.gz" "\$pkgdir/usr/share/man/man1/$name.1.gz"
APKBUILD
  fi
  cat <<APKBUILD
}

sha512sums="$sha512  $asset"
APKBUILD
}

# Prints a repo's APKBUILD.in with {VERSION} and {SHA512_X86_64} filled in.
#   render_template <template> <version> <sha512>
render_template() {
  sed -e "s/{VERSION}/$2/g" -e "s/{SHA512_X86_64}/$3/g" "$1"
}
