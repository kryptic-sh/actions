#!/usr/bin/env bash
# Pure helpers for build.sh, kept apart so tests/alpine-apk.sh can source and
# check them without running a build.

# The one asset naming convention every caller's release uses.
asset_name() {
  printf '%s-v%s-x86_64-unknown-linux-musl.tar.gz\n' "$1" "$2"
}

# Prints the version for a vX.Y.Z tag; fails for anything else.
version_of_tag() {
  case "$1" in
    v?*) printf '%s\n' "${1#v}" ;;
    *) return 1 ;;
  esac
}

# An apk pkgver: no hyphen, so a prerelease tag like v1.2.3-rc1 is refused.
is_version() {
  [[ "$1" =~ ^[0-9][0-9A-Za-z._]*$ ]]
}

# A package or binary name, safe to write into an APKBUILD and a path.
is_word() {
  [[ "$1" =~ ^[a-z0-9][a-z0-9._+-]*$ ]]
}

# Free text written inside double quotes in the APKBUILD: nothing the shell
# would expand or that would end the string, and no control character (a
# newline, tab or carriage return included).
is_plain_text() {
  [[ -n "$1" && "$1" != *[\"\$\`\\]* && "$1" != *[[:cntrl:]]* ]]
}

# Prints the generated APKBUILD.
#   render_generated <name> <version> <description> <url> <license> <depends>
#     <binaries> <completions> <man> <source-url> <sha512>
# <depends> and <binaries> are space-separated; <completions> and <man> are
# "true" or "false".
render_generated() {
  local name="$1" version="$2" desc="$3" url="$4" license="$5" depends="$6"
  local binaries="$7" completions="$8" man="$9" source_url="${10}" sha512="${11}"
  local asset bin shell
  asset=$(asset_name "$name" "$version")

  # \$ in the unquoted heredocs is the APKBUILD's own shell variable.
  cat <<APKBUILD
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

# Prints any "{PLACEHOLDER}" left in a rendered APKBUILD. A "${var}" is shell,
# not a placeholder. Success when there is none.
unfilled_placeholders() {
  ! grep -nE '(^|[^$])\{[A-Z][A-Z0-9_]*\}' "$1"
}
