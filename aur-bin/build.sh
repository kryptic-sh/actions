#!/usr/bin/env bash
# Renders the PKGBUILD for a release's binary tarballs, writes its .SRCINFO in
# an Arch container, and checks the two agree with the release. Pushes nothing:
# push.sh does that.
#
# Inputs arrive through the environment (set by action.yml):
#   INPUT_NAME         upstream name, as the release assets are named; the AUR
#                      package is `<name>-bin`. Empty is the repository's name
#   INPUT_VERSION      package version; empty takes it from INPUT_TAG
#   INPUT_TAG          the release tag, "vX.Y.Z"
#   INPUT_DESCRIPTION  one-line description (generated PKGBUILD)
#   INPUT_URL          homepage; empty is the repository's URL
#   INPUT_LICENSE      whitespace-separated SPDX identifiers (generated)
#   INPUT_MAINTAINER   the "# Maintainer:" header (generated)
#   INPUT_BINARIES     whitespace-separated binaries to install in /usr/bin;
#                      empty is the package name
#   INPUT_DEPENDS      whitespace-separated run-time packages
#   INPUT_OPTDEPENDS   one `package: reason` per line
#   INPUT_COMPLETIONS  "true" installs `<name> --completions <shell>` output
#   INPUT_MAN          "true" installs `<name> --man` output as a man page
#   INPUT_PKGREL       the PKGBUILD's pkgrel (generated)
#   INPUT_ASSET        release asset name with {NAME}, {VERSION} and {ARCH}
#   INPUT_ARCHES       whitespace-separated architectures the release ships:
#                      x86_64 and/or aarch64
#   INPUT_TEMPLATE     a repo's PKGBUILD-bin.in, used instead of generating one
#   INPUT_FILES        whitespace-separated files that go beside the PKGBUILD
#                      and into the AUR repository (LICENSE, an install= script)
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

fail() {
  echo "::error::$*"
  exit 1
}

name=${INPUT_NAME:-}
tag=${INPUT_TAG:-}
version=${INPUT_VERSION:-}
description=${INPUT_DESCRIPTION:-}
url=${INPUT_URL:-}
license=${INPUT_LICENSE:-}
maintainer=${INPUT_MAINTAINER:-}
binaries=${INPUT_BINARIES:-}
depends=${INPUT_DEPENDS:-}
optdepends=${INPUT_OPTDEPENDS:-}
completions=${INPUT_COMPLETIONS:-false}
man=${INPUT_MAN:-false}
pkgrel=${INPUT_PKGREL:-1}
asset_pattern=${INPUT_ASSET:-}
arches=${INPUT_ARCHES:-}
template=${INPUT_TEMPLATE:-}
files=${INPUT_FILES:-}
dry_run=${INPUT_DRY_RUN:-false}
image=${INPUT_IMAGE:-}
repository=${GITHUB_REPOSITORY:-}
base_url=${AUR_BIN_TEST_BASE_URL:-}

# The lists are whitespace-separated, a newline (a YAML block scalar) included:
# one space between words, so that what is checked is what is rendered.
for list in arches license binaries depends; do
  printf -v "$list" '%s' "${!list//[$'\t\n\r']/ }"
done

for flag in dry_run completions man; do
  case "${!flag}" in
    true | false) ;;
    *) fail "${flag//_/-} must be 'true' or 'false', got '${!flag}'" ;;
  esac
done

[ -n "$image" ] || fail "image is empty"
[[ "$repository" =~ ^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$ ]] ||
  fail "GITHUB_REPOSITORY '${repository}' is not owner/name"
[ -n "$name" ] || name=${repository#*/}
is_word "$name" || fail "name '${name}' is not a package name (lower-case letters, digits, . _ + -)"
is_arch_list "$arches" || fail "arches '${arches}' must be x86_64 and/or aarch64, each once"
read -r -a arch_list <<<"$arches"
arches="${arch_list[*]}"
is_asset_pattern "$asset_pattern" ||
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
is_version "$version" ||
  fail "version '${version}' is not a pkgver (digits, letters, . _ and +; no hyphen)"
if [ "$dry_run" = false ] && [ "$version" != "${tag#v}" ]; then
  fail "version '${version}' is not the tag '${tag}' without its 'v'"
fi

if [ -z "$template" ]; then
  [ -n "$url" ] || url="https://github.com/${repository}"
  [ -n "$maintainer" ] || fail "maintainer is empty"
  for field in description url maintainer; do
    is_plain_text "${!field}" ||
      fail "$field is empty or has a quote, \$, backtick, backslash or control character in it"
  done
  [ -n "$license" ] || fail "license is empty (needed unless template is set)"
  [ -n "$binaries" ] || binaries=$name
  # Unquoted on purpose: whitespace-separated lists.
  for word in $license; do
    is_license_id "$word" || fail "license '${word}' is not an SPDX identifier"
  done
  for word in $binaries; do
    is_word "$word" || fail "'${word}' is not a valid binary name"
  done
  for word in $depends; do
    is_dependency "$word" || fail "'${word}' is not a valid package name in depends"
  done
  if [ "$completions" = true ] || [ "$man" = true ]; then
    [[ " ${binaries//[$'\t\n']/ } " == *" $name "* ]] ||
      fail "completions and man run '${name}' from the tarball, but binaries does not install it"
  fi
  while IFS= read -r entry; do
    [ -z "$entry" ] && continue
    is_plain_text "$entry" && [[ "$entry" != *"'"* ]] ||
      fail "optdepends entry '${entry}' has a quote, \$, backtick, backslash or control character in it"
  done <<<"$optdepends"
elif [ ! -f "$template" ]; then
  fail "template '${template}' does not exist"
fi

# Each file lands in the AUR repository under its own name.
file_names=""
for file in $files; do
  [ -f "$file" ] || fail "files: '${file}' is not a file"
  base=$(basename "$file")
  [[ "$base" =~ ^[A-Za-z0-9._+-]+$ ]] || fail "files: '${base}' is not a plain file name"
  case "$base" in
    PKGBUILD | .SRCINFO) fail "files: '${base}' would replace a generated file" ;;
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
  asset=$(expand_asset "$asset_pattern" "$name" "$version" "$arch")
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
  render_template "$template" "$version" "$checksums" >"$scratch/in/PKGBUILD"
  if ! unfilled=$(unfilled_placeholders "$scratch/in/PKGBUILD"); then
    echo "$unfilled"
    fail "unfilled placeholder in ${template}; only {VERSION} and {SHA256_<ARCH>} for each of arches (${arches}) are filled"
  fi
else
  render_generated "$name" "$version" "$pkgrel" "$maintainer" "$description" "$url" \
    "$license" "$depends" "$optdepends" "$binaries" "$completions" "$man" \
    "$repository" "$asset_pattern" "$arches" "$checksums" >"$scratch/in/PKGBUILD"
fi
for file in $files; do
  cp "$file" "$scratch/in/"
done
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
  asset=$(expand_asset "$asset_pattern" "$name" "$version" "$arch")
  [ "$(srcinfo_values "$srcinfo" "sha256sums_$arch")" = "$(checksum_for "$arch" "$checksums")" ] ||
    fail "the PKGBUILD's sha256sums_${arch} is not the checksum of ${asset} from the release"
  [[ "$(srcinfo_values "$srcinfo" "source_$arch")" == *"/${asset}" ]] ||
    fail "the PKGBUILD's source_${arch} does not download ${asset}"
done

out_dir="${RUNNER_TEMP:-$PWD}/aur-bin-out/${pkgname}"
mkdir -p "$out_dir"
cp "$scratch/in/PKGBUILD" "$srcinfo" "$out_dir/"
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
