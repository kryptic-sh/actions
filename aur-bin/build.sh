#!/usr/bin/env bash
# Renders the PKGBUILD for a release's binary tarballs and the AUR repository's
# LICENSE, writes the .SRCINFO in an Arch container, and checks the PKGBUILD and
# .SRCINFO agree with the release. Pushes nothing: push.sh does that.
#
# Inputs arrive through the environment (set by action.yml). An empty
# metadata input takes the Cargo package's value (lib/crate-metadata.sh):
#   INPUT_NAME         upstream name, as the release assets are named; the AUR
#                      package is `<name>-bin`. Empty is the repository's name
#   INPUT_PACKAGE      the Cargo package to read; empty is the name
#   INPUT_WORKING_DIRECTORY  where `cargo metadata` runs; empty is "."
#   INPUT_VERSION      package version; empty takes it from INPUT_TAG
#   INPUT_TAG          the release tag, "vX.Y.Z"
#   INPUT_DESCRIPTION  one-line description, used as given; empty is Cargo's
#                      description with " (binary release)" added
#   INPUT_URL          homepage; empty is Cargo's homepage, else its
#                      repository, else the repository's URL
#   INPUT_LICENSE      whitespace-separated SPDX identifiers; empty is Cargo's
#                      license, split at OR
#   INPUT_MAINTAINER   the "# Maintainer:" header, and the copyright holder of
#                      the AUR repository's LICENSE; empty is Cargo's first
#                      author
#   INPUT_BINARIES     whitespace-separated binaries to install in /usr/bin;
#                      empty is Cargo's bin targets, else the name
#   INPUT_DEPENDS      whitespace-separated run-time packages
#   INPUT_OPTDEPENDS   one `package: reason` per line
#   INPUT_COMPLETIONS  "true" installs `<binary> --completions <shell>` output
#   INPUT_MAN          "true" installs `<binary> --man` output as a man page,
#                      "dir" every page `<binary> --man-dir <DIR>` writes
#   INPUT_DOC_BINARIES whitespace-separated binaries completions and man run;
#                      empty is the name
#   INPUT_PKGREL       the PKGBUILD's pkgrel (generated)
#   INPUT_ASSET        release asset name with {NAME}, {VERSION} and {ARCH}
#   INPUT_ARCHES       whitespace-separated architectures the release ships:
#                      x86_64 and/or aarch64
#   INPUT_TEMPLATE     a repo's PKGBUILD-bin.in, used instead of generating one
#   INPUT_FILES        whitespace-separated files that go beside the PKGBUILD
#                      and into the AUR repository (an install= script); never
#                      a LICENSE, which this script writes
#   INPUT_DRY_RUN      "true" marks a rehearsal (push.sh pushes nothing)
#   INPUT_IMAGE        the Arch image .SRCINFO is written in
#   GITHUB_REPOSITORY  owner/name of the repository the release is in
#   GITHUB_OUTPUT      where the outputs are written, when set
#   RUNNER_TEMP        where the rendered files are left (aur-bin-out/<pkgname>)
#
# Test hook, not part of the interface: AUR_BIN_TEST_BASE_URL, an
# http://127.0.0.1 or http://localhost URL, replaces the release's download
# directory the .sha256 files are fetched from.
set -euo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=lib.sh
source "$here/lib.sh"
# shellcheck source=../lib/crate-metadata.sh
source "$here/../lib/crate-metadata.sh"

fail() {
  echo "::error::$*"
  exit 1
}

name=${INPUT_NAME:-}
package=${INPUT_PACKAGE:-}
working_directory=${INPUT_WORKING_DIRECTORY:-.}
tag=${INPUT_TAG:-}
version=${INPUT_VERSION:-}
description=${INPUT_DESCRIPTION:-}
url=${INPUT_URL:-}
license=${INPUT_LICENSE:-}
maintainer=${INPUT_MAINTAINER:-}
binaries=${INPUT_BINARIES:-}
depends=${INPUT_DEPENDS:-}
optdepends=${INPUT_OPTDEPENDS:-}
completions=${INPUT_COMPLETIONS:-}
man=${INPUT_MAN:-}
doc_binaries=${INPUT_DOC_BINARIES:-}
pkgrel=${INPUT_PKGREL:-1}
asset_pattern=${INPUT_ASSET:-}
arches=${INPUT_ARCHES:-}
template=${INPUT_TEMPLATE:-}
files=${INPUT_FILES:-}
dry_run=${INPUT_DRY_RUN:-false}
image=${INPUT_IMAGE:-}
repository=${GITHUB_REPOSITORY:-}
base_url=${AUR_BIN_TEST_BASE_URL:-}

normalize_lists arches license binaries depends doc_binaries

# completions and man may be empty, for Cargo's value; dry_run never is.
for flag in dry_run completions; do
  case "${!flag}" in
    true | false | '') ;;
    *) fail "${flag//_/-} must be 'true' or 'false', got '${!flag}'" ;;
  esac
done
case "$man" in
  true | false | dir | '') ;;
  *) fail "man must be 'true', 'false' or 'dir', got '${man}'" ;;
esac

[ -n "$image" ] || fail "image is empty"
[[ "$repository" =~ ^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$ ]] ||
  fail "GITHUB_REPOSITORY '${repository}' is not owner/name"
[ -n "$name" ] || name=${repository#*/}
is_word "$name" || fail "name '${name}' is not a package name (lower-case letters, digits, . _ + -)"
is_arch_list "$arches" || fail "arches '${arches}' must be x86_64 and/or aarch64, each once"
read -r -a arch_list <<<"$arches"
is_arch_asset_pattern "$asset_pattern" ||
  fail "asset '${asset_pattern}' must be a file name with {VERSION} and {ARCH} in it"
[[ "$pkgrel" =~ ^[1-9][0-9]*$ ]] || fail "pkgrel '${pkgrel}' is not a positive integer"

# A real run publishes under the tag, so the tag must be a version tag whatever
# the version input says.
if [ "$dry_run" = false ]; then
  version_of_tag "$tag" >/dev/null ||
    fail "tag '${tag}' does not start with 'v'; packages are published from vX.Y.Z tags"
fi
if [ -z "$version" ]; then
  version=$(version_of_tag "$tag") ||
    fail "tag '${tag}' does not start with 'v'; set version, or run on a vX.Y.Z tag"
fi
is_release_version "$version" ||
  fail "version '${version}' is not a pkgver (digits, letters, . _ and +; no hyphen)"
if [ "$dry_run" = false ] && [ "$version" != "${tag#v}" ]; then
  fail "version '${version}' is not the tag '${tag}' without its 'v'"
fi

[ -z "$template" ] || [ -f "$template" ] || fail "template '${template}' does not exist"

# What no input gives comes from the package's Cargo.toml: each value a
# generated PKGBUILD uses, and each a template holds the placeholder of. The
# maintainer is always needed, for the LICENSE.
load_crate_metadata "${package:-$name}" "$working_directory" || exit 1
check_crate_version "$tag" "$dry_run" || exit 1
# uses <PLACEHOLDER>: success when the PKGBUILD will hold that value.
uses() { [ -z "$template" ] || template_uses "$template" "$1"; }
if uses DESCRIPTION; then
  # The crate describes the program; the AUR package is its prebuilt binary.
  # A description input is the caller's own and is used as given.
  [ -n "$description" ] || [ -z "$CRATE_DESCRIPTION" ] ||
    description="$CRATE_DESCRIPTION (binary release)"
  from_crate description description "" description || exit 1
  is_plain_text "$description" ||
    fail "description has a quote, \$, backtick, backslash or control character in it"
fi
if uses HOMEPAGE; then
  [ -n "$url" ] || url=${CRATE_HOMEPAGE:-https://github.com/${repository}}
  is_plain_text "$url" || fail "url has a quote, \$, backtick, backslash or control character in it"
fi
from_crate maintainer maintainer "$CRATE_AUTHOR" authors || exit 1
is_plain_text "$maintainer" ||
  fail "maintainer has a quote, \$, backtick, backslash or control character in it"
if uses LICENSE; then
  resolve_license license || exit 1
  # Unquoted on purpose: whitespace-separated lists.
  for word in $license; do
    is_license_id "$word" || fail "license '${word}' is not an SPDX identifier"
  done
fi

if [ -z "$template" ]; then
  [ -n "$binaries" ] || binaries=${CRATE_BINARIES:-$name}
  [ -n "$depends" ] || depends=$CRATE_AUR_DEPENDS
  [ -n "$optdepends" ] || optdepends=$CRATE_AUR_OPTDEPENDS
  [ -n "$completions" ] || completions=${CRATE_COMPLETIONS:-false}
  [ -n "$man" ] || man=${CRATE_MAN:-false}
  [ -n "$doc_binaries" ] || doc_binaries=$CRATE_DOC_BINARIES
  # Unquoted on purpose: whitespace-separated lists.
  for word in $binaries; do
    is_word "$word" || fail "'${word}' is not a valid binary name"
  done
  for word in $depends; do
    is_dependency "$word" || fail "'${word}' is not a valid package name in depends"
  done
  if [ -n "$doc_binaries" ] || [ "$completions" = true ] || [ "$man" != false ]; then
    if problem=$(doc_binaries_problem "${doc_binaries:-$name}" "$binaries"); then
      fail "$problem"
    fi
  fi
  while IFS= read -r entry; do
    [ -z "$entry" ] && continue
    is_plain_text "$entry" && [[ "$entry" != *"'"* ]] ||
      fail "optdepends entry '${entry}' has a quote, \$, backtick, backslash or control character in it"
  done <<<"$optdepends"
fi

# Each file lands in the AUR repository under its own name, beside the LICENSE
# written below.
file_names="LICENSE"
for file in $files; do
  [ -f "$file" ] || fail "files: '${file}' is not a file"
  base=$(basename "$file")
  [[ "$base" =~ ^[A-Za-z0-9._+-]+$ ]] || fail "files: '${base}' is not a plain file name"
  case "$base" in
    PKGBUILD | .SRCINFO) fail "files: '${base}' would replace a generated file" ;;
    LICENSE) fail "files: '${file}' is a LICENSE, and aur-bin now writes the AUR repository's LICENSE itself (0BSD, for the package sources); drop it from files" ;;
  esac
  case " $file_names " in
    *" $base "*) fail "files: two files are named '${base}'" ;;
  esac
  file_names+="${file_names:+ }${base}"
done

if [ -n "$base_url" ]; then
  [[ "$base_url" =~ ^http://(127\.0\.0\.1|localhost)(:[0-9]+)?(/|$) ]] ||
    fail "AUR_BIN_TEST_BASE_URL must be an http://127.0.0.1 or http://localhost URL, got '${base_url}'"
  echo "::warning::AUR_BIN_TEST_BASE_URL is set: checksums come from ${base_url}. This is for tests only."
else
  base_url="https://github.com/${repository}/releases/download/v${version}"
fi

scratch=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/aur-bin.XXXXXX")
trap 'rm -rf -- "$scratch"' EXIT
mkdir "$scratch/in" "$scratch/out"
# The container runs as root, which may not be this user: let it write here,
# and this user delete what it wrote.
chmod 777 "$scratch/out"

# Checksums come from the release's .sha256 assets, fetched with a failing
# download so an error page is never taken for one. Appends `<arch>=<sum>` to
# checksums, rather than printing, so a failure's message is not captured with
# it.
#   fetch_checksum <arch>
checksums=""
fetch_checksum() {
  local arch="$1" asset sum
  asset=$(expand_arch_asset "$asset_pattern" "$name" "$version" "$arch")
  echo "Downloading ${base_url}/${asset}.sha256"
  curl -fsSL -o "$scratch/$arch.sha256" "${base_url}/${asset}.sha256" ||
    fail "could not download ${base_url}/${asset}.sha256"
  sum=$(checksum_of_file "$scratch/$arch.sha256") ||
    fail "${asset}.sha256 does not start with a SHA-256 (64 lower-case hex digits)"
  checksums+="${checksums:+ }${arch}=${sum}"
}
for arch in $arches; do
  fetch_checksum "$arch"
done

if [ -n "$template" ]; then
  # A template holds a checksum placeholder for each listed architecture and
  # for no other: the unlisted ones are left unfilled below.
  for arch in $arches; do
    grep -qF "{SHA256_${arch^^}}" "$template" ||
      fail "template ${template} has no {SHA256_${arch^^}}, but arches lists ${arch}"
  done
  render_template "$template" "$version" "$checksums" >"$scratch/versioned"
  read -r -d '' -a words <<<"$license" || true
  fill_placeholders "$scratch/versioned" NAME="$name" DESCRIPTION="$description" \
    LICENSE="$(quoted_words "${words[@]}")" HOMEPAGE="$url" MAINTAINER="$maintainer" \
    >"$scratch/in/PKGBUILD"
  # What the template leaves unfilled, with the metadata placeholders blanked:
  # a value holding a {PLACEHOLDER} is the caller's text, not the template's.
  fill_placeholders "$scratch/versioned" NAME= DESCRIPTION= LICENSE= HOMEPAGE= MAINTAINER= \
    >"$scratch/template-left"
  if ! unfilled=$(unfilled_placeholders "$scratch/template-left"); then
    echo "$unfilled"
    fail "unfilled placeholder in ${template}; only {VERSION}, {SHA256_<ARCH>} for each of arches (${arches}), {NAME}, {DESCRIPTION}, {LICENSE}, {HOMEPAGE} and {MAINTAINER} are filled"
  fi
else
  render_generated "$name" "$version" "$pkgrel" "$maintainer" "$description" "$url" \
    "$license" "$depends" "$optdepends" "$binaries" "$completions" "$man" \
    "$repository" "$asset_pattern" "$arches" "$checksums" "$doc_binaries" >"$scratch/in/PKGBUILD"
fi
for file in $files; do
  cp "$file" "$scratch/in/"
done
render_aur_license "$maintainer" >"$scratch/in/LICENSE"
echo "::group::PKGBUILD"
cat "$scratch/in/PKGBUILD"
echo "::endgroup::"

echo "Writing .SRCINFO in ${image}"
docker run --rm -v "$here:/action:ro" -v "$scratch/in:/in:ro" -v "$scratch/out:/out" \
  "$image" bash /action/srcinfo-in-arch.sh
srcinfo="$scratch/out/.SRCINFO"
[ -s "$srcinfo" ] || fail "makepkg --printsrcinfo wrote no .SRCINFO"
echo "::group::.SRCINFO"
cat "$srcinfo"
echo "::endgroup::"

# What the .SRCINFO says is what the AUR serves, so check it against the
# release, whichever way the PKGBUILD was made.
pkgname=$(srcinfo_values "$srcinfo" pkgname)
[ "$(printf '%s\n' "$pkgname" | wc -l)" -eq 1 ] && [ -n "$pkgname" ] ||
  fail ".SRCINFO must name exactly one package, got: ${pkgname:-none}"
[ "$pkgname" = "${name}-bin" ] || fail "pkgname '${pkgname}' is not '${name}-bin'"
[ "$(srcinfo_values "$srcinfo" arch | sort | tr '\n' ' ')" = "$(printf '%s\n' "${arch_list[@]}" | sort | tr '\n' ' ')" ] ||
  fail "the PKGBUILD's arch is not ${arches}"
srcinfo_pkgver=$(srcinfo_values "$srcinfo" pkgver)
[ "$srcinfo_pkgver" = "$version" ] ||
  fail "the PKGBUILD's pkgver '${srcinfo_pkgver}' is not the release's '${version}'"
srcinfo_pkgrel=$(srcinfo_values "$srcinfo" pkgrel)
[[ "$srcinfo_pkgrel" =~ ^[1-9][0-9]*$ ]] ||
  fail "the PKGBUILD's pkgrel '${srcinfo_pkgrel}' is not a positive integer"
for arch in $arches; do
  asset=$(expand_arch_asset "$asset_pattern" "$name" "$version" "$arch")
  [ "$(srcinfo_values "$srcinfo" "sha256sums_$arch")" = "$(checksum_for "$arch" "$checksums")" ] ||
    fail "the PKGBUILD's sha256sums_${arch} is not the checksum of ${asset} from the release"
  [[ "$(srcinfo_values "$srcinfo" "source_$arch")" == *"/${asset}" ]] ||
    fail "the PKGBUILD's source_${arch} does not download ${asset}"
done

out_dir="${RUNNER_TEMP:-$PWD}/aur-bin-out/${pkgname}"
mkdir -p "$out_dir"
cp "$scratch/in/PKGBUILD" "$scratch/in/LICENSE" "$srcinfo" "$out_dir/"
for file in $files; do
  cp "$file" "$out_dir/"
done
echo "Rendered ${pkgname} ${srcinfo_pkgver}-${srcinfo_pkgrel} in ${out_dir}"

if [ -n "${GITHUB_OUTPUT:-}" ]; then
  {
    echo "pkgname=$pkgname"
    echo "pkgver=$srcinfo_pkgver"
    echo "pkgrel=$srcinfo_pkgrel"
    echo "directory=$out_dir"
    echo "pkgbuild=$out_dir/PKGBUILD"
    echo "srcinfo=$out_dir/.SRCINFO"
    echo "files=$file_names"
  } >>"$GITHUB_OUTPUT"
fi
