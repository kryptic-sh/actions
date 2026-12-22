#!/usr/bin/env bash
# Pure helpers for build.sh, kept apart so tests/alpine-apk.sh can source and
# check them without running a build.

# shellcheck source=../lib/package-checks.sh
source "$(dirname "${BASH_SOURCE[0]}")/../lib/package-checks.sh"
# shellcheck source=../lib/man-pages.sh
source "$(dirname "${BASH_SOURCE[0]}")/../lib/man-pages.sh"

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

# Prints the APKBUILD lines that run the shipped binary and write its output to
# a file under $srcdir. abuild runs package() with errexit, so a failing binary
# stops the build there, which a pipeline in a plain `sh` would not; an empty
# output is refused too.
#   emit_generated_file <binary> <arguments> <file>
emit_generated_file() {
  cat <<APKBUILD
	"\$srcdir/$1" $2 >"\$srcdir/$3"
	[ -s "\$srcdir/$3" ] || { echo "$1: $2 produced no output" >&2; return 1; }
APKBUILD
}

# Prints the generated APKBUILD.
#   render_generated <name> <version> <description> <url> <license> <maintainer>
#     <depends> <binaries> <completions> <man> <source-url> <sha512>
#     [<doc-binaries>]
# <depends>, <binaries> and <doc-binaries> are space-separated; <completions>
# is "true" or "false", and <man> either or "dir"; <doc-binaries>, those the two
# run, is <name> when empty.
render_generated() {
  local name="$1" version="$2" desc="$3" url="$4" license="$5" maintainer="$6"
  local depends="$7" binaries="$8" completions="$9" man="${10}"
  local source_url="${11}" sha512="${12}" doc_binaries="${13:-$1}"
  local asset bin shell prefix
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

APKBUILD
  if [ "$man" = dir ]; then
    render_man_pages_function true
    echo
  fi
  echo "package() {"
  for bin in $binaries; do
    echo "	install -Dm755 \"\$srcdir/$bin\" \"\$pkgdir/usr/bin/$bin\""
  done
  cat <<APKBUILD
	install -Dm644 "\$srcdir/LICENSE" "\$pkgdir/usr/share/licenses/\$pkgname/LICENSE"
	install -Dm644 "\$srcdir/README.md" "\$pkgdir/usr/share/doc/\$pkgname/README.md"
APKBUILD
  for bin in $doc_binaries; do
    # The files are the binary's own when it is not the package's: gzip refuses
    # to write over an earlier one's.
    prefix=""
    [ "$bin" = "$name" ] || prefix="$bin."
    if [ "$completions" = true ]; then
      for shell in bash zsh fish; do
        emit_generated_file "$bin" "--completions $shell" "${prefix}completions.$shell"
      done
      cat <<APKBUILD
	install -Dm644 "\$srcdir/${prefix}completions.bash" "\$pkgdir/usr/share/bash-completion/completions/$bin"
	install -Dm644 "\$srcdir/${prefix}completions.zsh" "\$pkgdir/usr/share/zsh/site-functions/_$bin"
	install -Dm644 "\$srcdir/${prefix}completions.fish" "\$pkgdir/usr/share/fish/vendor_completions.d/$bin.fish"
APKBUILD
    fi
    if [ "$man" = true ]; then
      emit_generated_file "$bin" --man "${prefix}man.1"
      cat <<APKBUILD
	gzip -9 "\$srcdir/${prefix}man.1"
	install -Dm644 "\$srcdir/${prefix}man.1.gz" "\$pkgdir/usr/share/man/man1/$bin.1.gz"
APKBUILD
    elif [ "$man" = dir ]; then
      echo "	_install_man_pages $bin"
    fi
  done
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
