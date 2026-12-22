#!/usr/bin/env bash
# Builds an Alpine .apk from a release tarball inside an Alpine container, and
# uploads it to the tag's release.
#
# Inputs arrive through the environment (set by action.yml). An empty
# metadata input takes the Cargo package's value (lib/crate-metadata.sh):
#   INPUT_NAME         package name
#   INPUT_PACKAGE      the Cargo package to read; empty is the name
#   INPUT_WORKING_DIRECTORY  where `cargo metadata` runs; empty is "."
#   INPUT_VERSION      package version; empty takes it from INPUT_TAG
#   INPUT_TAG          the release tag, "vX.Y.Z"
#   INPUT_DESCRIPTION  one-line description, at most 128 characters
#   INPUT_URL          homepage; empty is Cargo's homepage, else its
#                      repository, else the repository's URL
#   INPUT_LICENSE      SPDX licence expression
#   INPUT_MAINTAINER   the "# Maintainer:" header; empty is Cargo's first author
#   INPUT_BINARIES     whitespace-separated binaries to install in /usr/bin;
#                      empty is Cargo's bin targets, else the name
#   INPUT_DEPENDS      whitespace-separated run-time packages
#   INPUT_COMPLETIONS  "true" installs `<binary> --completions <shell>` output
#   INPUT_MAN          "true" installs `<binary> --man` output as a man page,
#                      "dir" every page `<binary> --man-dir <DIR>` writes
#   INPUT_DOC_BINARIES whitespace-separated binaries completions and man run;
#                      empty is the name
#   INPUT_TEMPLATE     a repo's APKBUILD.in, used instead of generating one;
#                      regular files beside it are copied beside the APKBUILD
#   INPUT_TARBALL      dry-run only: the local tarball to build from
#   INPUT_DRY_RUN      "true" builds from INPUT_TARBALL and uploads nothing
#   INPUT_IMAGE        the Alpine image to build in
#   GH_TOKEN           token for `gh`; GITHUB_REPOSITORY names the repository
#   GITHUB_OUTPUT      where the outputs are written, when set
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
completions=${INPUT_COMPLETIONS:-}
man=${INPUT_MAN:-}
doc_binaries=${INPUT_DOC_BINARIES:-}
template=${INPUT_TEMPLATE:-}
tarball=${INPUT_TARBALL:-}
dry_run=${INPUT_DRY_RUN:-false}
image=${INPUT_IMAGE:-}
repository=${GITHUB_REPOSITORY:-}

normalize_lists binaries doc_binaries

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
[ -n "$name" ] || name=${repository#*/}
is_word "$name" || fail "name '${name}' is not a package name (lower-case letters, digits, . _ + -)"

# A real run publishes under the tag, so the tag must be a version tag whatever
# the version input says.
if [ "$dry_run" = false ]; then
  version_of_tag "$tag" >/dev/null ||
    fail "tag '${tag}' does not start with 'v'; packages are built from vX.Y.Z tags"
  [ -n "$repository" ] || fail "GITHUB_REPOSITORY is not set"
fi
if [ -z "$version" ]; then
  version=$(version_of_tag "$tag") ||
    fail "tag '${tag}' does not start with 'v'; set version, or run on a vX.Y.Z tag"
fi
is_version "$version" ||
  fail "version '${version}' is not an apk version (digits, letters, . and _; no hyphen)"
if [ "$dry_run" = false ] && [ "$version" != "${tag#v}" ]; then
  fail "version '${version}' is not the tag '${tag}' without its 'v'"
fi

[ -z "$template" ] || [ -f "$template" ] || fail "template '${template}' does not exist"

# What no input gives comes from the package's Cargo.toml: each value a
# generated APKBUILD uses, and each a template holds the placeholder of.
load_crate_metadata "${package:-$name}" "$working_directory" || exit 1
check_crate_version "$tag" "$dry_run" || exit 1
# uses <PLACEHOLDER>: success when the APKBUILD will hold that value.
uses() { [ -z "$template" ] || template_uses "$template" "$1"; }
if uses DESCRIPTION; then
  from_crate description description "$CRATE_DESCRIPTION" description || exit 1
  fits_apk_description "$description" ||
    fail "description is ${#description} characters, more than Alpine's ${APK_DESCRIPTION_MAX}: '${description}'"
fi
if uses HOMEPAGE; then
  [ -n "$url" ] || url=${CRATE_HOMEPAGE:-https://github.com/${repository:-example.invalid/$name}}
fi
if uses MAINTAINER; then
  from_crate maintainer maintainer "$CRATE_AUTHOR" authors || exit 1
fi
if uses LICENSE && [ -z "$license" ]; then
  # Cargo's expression, kept as one: Alpine's license is an SPDX expression.
  resolve_license license || exit 1
  license=${license// / OR }
fi
# Each value the APKBUILD holds is written inside double quotes.
for pair in description=DESCRIPTION url=HOMEPAGE license=LICENSE maintainer=MAINTAINER; do
  field=${pair%%=*}
  uses "${pair#*=}" || continue
  is_plain_text "${!field}" ||
    fail "$field is empty or has a quote, \$, backtick, backslash or control character in it"
done
if [ -z "$template" ]; then
  [ -n "$binaries" ] || binaries=${CRATE_BINARIES:-$name}
  [ -n "$depends" ] || depends=$CRATE_ALPINE_DEPENDS
  [ -n "$completions" ] || completions=${CRATE_COMPLETIONS:-false}
  [ -n "$man" ] || man=${CRATE_MAN:-false}
  [ -n "$doc_binaries" ] || doc_binaries=$CRATE_DOC_BINARIES
fi
# Unquoted on purpose: whitespace-separated lists.
for word in $binaries $depends; do
  is_word "$word" || fail "'${word}' is not a valid package or binary name"
done
if [ -z "$template" ]; then
  if [ -n "$doc_binaries" ] || [ "$completions" = true ] || [ "$man" != false ]; then
    if problem=$(doc_binaries_problem "${doc_binaries:-$name}" "$binaries"); then
      fail "$problem"
    fi
  fi
fi

asset=$(asset_name "$name" "$version")

scratch=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/alpine-apk.XXXXXX")
trap 'rm -rf -- "$scratch"' EXIT
mkdir "$scratch/in" "$scratch/dist" "$scratch/out"
# The container runs as root, which may not be this user: let it write here,
# and this user delete what it wrote.
chmod 777 "$scratch/out"

if [ "$dry_run" = true ]; then
  [ -n "$tarball" ] || fail "dry-run needs tarball"
  [ -f "$tarball" ] || fail "tarball '${tarball}' does not exist"
  cp "$tarball" "$scratch/dist/$asset"
  source_url="https://example.invalid/releases/download/v${version}/${asset}"
else
  source_url="https://github.com/${repository}/releases/download/${tag}/${asset}"
  echo "Downloading ${source_url}"
  curl -fsSL -o "$scratch/dist/$asset" "$source_url" ||
    fail "could not download ${source_url}"
fi
sha512=$(sha512sum "$scratch/dist/$asset" | cut -d' ' -f1)

if [ -n "$template" ]; then
  template_dir=$(dirname "$template")
  for sibling in "$template_dir"/*; do
    [ -f "$sibling" ] || continue
    [ "$sibling" -ef "$template" ] || cp "$sibling" "$scratch/in/"
  done
  render_template "$template" "$version" "$sha512" >"$scratch/versioned"
  fill_placeholders "$scratch/versioned" NAME="$name" DESCRIPTION="$description" \
    LICENSE="$license" HOMEPAGE="$url" MAINTAINER="$maintainer" >"$scratch/in/APKBUILD"
  # What the template leaves unfilled, with the metadata placeholders blanked:
  # a value holding a {PLACEHOLDER} is the caller's text, not the template's.
  fill_placeholders "$scratch/versioned" NAME= DESCRIPTION= LICENSE= HOMEPAGE= MAINTAINER= \
    >"$scratch/template-left"
  if ! unfilled=$(unfilled_placeholders "$scratch/template-left"); then
    echo "$unfilled"
    fail "unfilled placeholder in ${template}; only {VERSION}, {SHA512_X86_64}, {NAME}, {DESCRIPTION}, {LICENSE}, {HOMEPAGE} and {MAINTAINER} are filled"
  fi
else
  render_generated "$name" "$version" "$description" "$url" "$license" "$maintainer" \
    "$depends" "$binaries" "$completions" "$man" "$source_url" "$sha512" \
    "$doc_binaries" >"$scratch/in/APKBUILD"
fi
echo "::group::APKBUILD"
cat "$scratch/in/APKBUILD"
echo "::endgroup::"

echo "Building in ${image}"
docker run --rm -e NAME="$name" \
  -v "$here:/action:ro" -v "$scratch/in:/in:ro" -v "$scratch/dist:/dist:ro" \
  -v "$scratch/out:/out" "$image" sh /action/build-in-alpine.sh

apks=()
for built in "$scratch"/out/*.apk; do
  # An unmatched glob stays literal, so count only what exists.
  [ ! -f "$built" ] || apks+=("$built")
done
[ "${#apks[@]}" -eq 1 ] ||
  fail "expected one .apk from the build, found ${#apks[@]}"
apk_name=$(basename "${apks[0]}")
cp "${apks[0]}" "$apk_name"
sha256sum "$apk_name" >"$apk_name.sha256"
apk_path="$PWD/$apk_name"
apk_sha256=$(cut -d' ' -f1 "$apk_name.sha256")
echo "Built ${apk_path} (sha256 ${apk_sha256})"

if [ -n "${GITHUB_OUTPUT:-}" ]; then
  {
    echo "apk=$apk_path"
    echo "sha256=$apk_sha256"
    echo "image=$image"
  } >>"$GITHUB_OUTPUT"
fi

if [ "$dry_run" = true ]; then
  echo "Dry run: uploading nothing."
  exit 0
fi
gh release upload "$tag" "$apk_name" "$apk_name.sha256" --repo "$repository" --clobber
