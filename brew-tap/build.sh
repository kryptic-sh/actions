#!/usr/bin/env bash
# Renders the Homebrew formula for a release's prebuilt tarballs, checks it
# against the release, and runs `brew style` on it. Pushes nothing: push.sh
# does that.
#
# Inputs arrive through the environment (set by action.yml). An empty
# metadata input takes the Cargo package's value (lib/crate-metadata.sh):
#   INPUT_NAME         upstream name, as the release assets are named, and the
#                      formula's name. Empty is the repository's name
#   INPUT_PACKAGE      the Cargo package to read; empty is the name
#   INPUT_WORKING_DIRECTORY  where `cargo metadata` runs; empty is "."
#   INPUT_VERSION      formula version; empty takes it from INPUT_TAG
#   INPUT_TAG          the release tag, "vX.Y.Z"
#   INPUT_DESCRIPTION  one-line description; empty is Cargo's
#                      [package.metadata.kryptic.brew] description, else its
#                      description
#   INPUT_HOMEPAGE     homepage; empty is Cargo's homepage, else its
#                      repository, else the repository's URL
#   INPUT_LICENSE      whitespace-separated SPDX identifiers, several meaning
#                      any of them; empty is Cargo's license, split at OR
#   INPUT_BINARIES     whitespace-separated binaries to install in bin; empty is
#                      Cargo's bin targets, else the formula name
#   INPUT_COMPLETIONS  "true" installs `<binary> --completions <shell>` output
#   INPUT_MAN          "true" installs `<binary> --man` output as a man page,
#                      "dir" every page `<binary> --man-dir <DIR>` writes
#   INPUT_DOC_BINARIES whitespace-separated binaries completions and man run;
#                      empty is the name
#   INPUT_ASSET        release asset name with {NAME}, {VERSION} and {TARGET}
#   INPUT_TARGETS      whitespace-separated release targets the formula
#                      downloads: aarch64 and x86_64 with apple-darwin or
#                      unknown-linux-gnu, both architectures of each OS, or
#                      aarch64-apple-darwin alone
#   INPUT_TEMPLATE     a repo's formula template, used instead of generating one
#   INPUT_DRY_RUN      "true" marks a rehearsal (push.sh pushes nothing)
#   GITHUB_REPOSITORY  owner/name of the repository the release is in
#   GITHUB_OUTPUT      where the outputs are written, when set
#   RUNNER_TEMP        where the rendered files are left (brew-tap-out/<name>)
#
# Test hooks, not part of the interface:
#   BREW_TAP_TEST_BASE_URL, an http://127.0.0.1 or http://localhost URL,
#   replaces the release's download directory the .sha256 files are fetched
#   from.
#   BREW_TAP_TEST_BREW, the path of an executable, replaces the `brew` that
#   styles the formula.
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
homepage=${INPUT_HOMEPAGE:-}
license=${INPUT_LICENSE:-}
binaries=${INPUT_BINARIES:-}
completions=${INPUT_COMPLETIONS:-}
man=${INPUT_MAN:-}
doc_binaries=${INPUT_DOC_BINARIES:-}
asset_pattern=${INPUT_ASSET:-}
targets=${INPUT_TARGETS:-}
template=${INPUT_TEMPLATE:-}
dry_run=${INPUT_DRY_RUN:-false}
repository=${GITHUB_REPOSITORY:-}
base_url=${BREW_TAP_TEST_BASE_URL:-}
brew_hook=${BREW_TAP_TEST_BREW:-}

normalize_lists targets license binaries doc_binaries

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

[[ "$repository" =~ ^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$ ]] ||
  fail "GITHUB_REPOSITORY '${repository}' is not owner/name"
[ -n "$name" ] || name=${repository#*/}
is_formula_name "$name" ||
  fail "name '${name}' is not a formula name (lower-case letters, digits and hyphens, starting with a letter)"
is_target_list "$targets" ||
  fail "targets '${targets}' must be aarch64 and x86_64 with apple-darwin or unknown-linux-gnu, each once"
targets_cover_arches "$targets" ||
  fail "targets '${targets}' must hold aarch64 for each OS it names, and x86_64 as well for Linux"
read -r -a target_list <<<"$targets"
# A formula for one target keeps its url outside any OS or CPU branch, so every
# machine Homebrew loads it on finds one; brew style refuses a url directly in
# on_macos, so a formula for both OSes needs both macOS architectures.
[ "${#target_list[@]}" -eq 1 ] || targets_cover_both_arches "$targets" ||
  fail "targets '${targets}' lists macOS for aarch64 alone beside Linux; a formula for Apple Silicon alone has aarch64-apple-darwin as its only target"
is_asset_pattern "$asset_pattern" ||
  fail "asset '${asset_pattern}' must be a file name with {VERSION} and {TARGET} in it"

# A real run publishes under the tag, so the tag must be a version tag whatever
# the version input says.
if [ "$dry_run" = false ]; then
  version_of_tag "$tag" >/dev/null ||
    fail "tag '${tag}' does not start with 'v'; formulas are published from vX.Y.Z tags"
fi
if [ -z "$version" ]; then
  version=$(version_of_tag "$tag") ||
    fail "tag '${tag}' does not start with 'v'; set version, or run on a vX.Y.Z tag"
fi
is_release_version "$version" ||
  fail "version '${version}' is not a formula version (digits and letters, with . _ and +; no hyphen)"
if [ "$dry_run" = false ] && [ "$version" != "${tag#v}" ]; then
  fail "version '${version}' is not the tag '${tag}' without its 'v'"
fi

[ -z "$template" ] || [ -f "$template" ] || fail "template '${template}' does not exist"

# What no input gives comes from the package's Cargo.toml: each value a
# generated formula uses, and each a template holds the placeholder of.
load_crate_metadata "${package:-$name}" "$working_directory" || exit 1
check_crate_version "$tag" "$dry_run" || exit 1
# uses <PLACEHOLDER>: success when the formula will hold that value.
uses() { [ -z "$template" ] || template_uses "$template" "$1"; }
if uses DESCRIPTION; then
  # A description only Homebrew's rules need, when the crate's breaks them.
  [ -n "$description" ] || description=$CRATE_BREW_DESCRIPTION
  from_crate description description "$CRATE_DESCRIPTION" description || exit 1
  is_formula_text "$description" ||
    fail "description has a quote, \$, backtick, backslash, #{ or control character in it"
  # Before brew style, which finds the same, so the message names the rule.
  if rule=$(desc_rule_broken "$description" "$name"); then
    fail "description '${description}' breaks Homebrew's rules for desc: ${rule}; pass the description input, or set description in [package.metadata.kryptic.brew]"
  fi
fi
if uses HOMEPAGE; then
  [ -n "$homepage" ] || homepage=${CRATE_HOMEPAGE:-https://github.com/${repository}}
  is_formula_text "$homepage" ||
    fail "homepage has a quote, \$, backtick, backslash, #{ or control character in it"
fi
if uses LICENSE; then
  resolve_license license || exit 1
  # Unquoted on purpose: whitespace-separated lists.
  for word in $license; do
    is_license_id "$word" || fail "license '${word}' is not an SPDX identifier"
  done
fi

if [ -z "$template" ]; then
  [ -n "$binaries" ] || binaries=${CRATE_BINARIES:-$name}
  [ -n "$completions" ] || completions=${CRATE_COMPLETIONS:-false}
  [ -n "$man" ] || man=${CRATE_MAN:-false}
  [ -n "$doc_binaries" ] || doc_binaries=$CRATE_DOC_BINARIES
  # Unquoted on purpose: whitespace-separated lists.
  for word in $binaries; do
    is_word "$word" || fail "'${word}' is not a valid binary name"
  done
  if [ -n "$doc_binaries" ] || [ "$completions" = true ] || [ "$man" != false ]; then
    if problem=$(doc_binaries_problem "${doc_binaries:-$name}" "$binaries"); then
      fail "$problem"
    fi
  fi
fi

if [ -n "$base_url" ]; then
  [[ "$base_url" =~ ^http://(127\.0\.0\.1|localhost)(:[0-9]+)?(/|$) ]] ||
    fail "BREW_TAP_TEST_BASE_URL must be an http://127.0.0.1 or http://localhost URL, got '${base_url}'"
  echo "::warning::BREW_TAP_TEST_BASE_URL is set: checksums come from ${base_url}. This is for tests only."
else
  base_url="https://github.com/${repository}/releases/download/v${version}"
fi

# GitHub's Ubuntu runners have Homebrew installed under
# /home/linuxbrew/.linuxbrew but not on the PATH, so look there when the PATH
# has none. A runner without Homebrew has no way to style the formula, and a
# formula that was not styled is not published.
if [ -n "$brew_hook" ]; then
  echo "::warning::BREW_TAP_TEST_BREW is set: styling with ${brew_hook}. This is for tests only."
  brew=$brew_hook
elif ! brew=$(command -v brew); then
  brew="${HOMEBREW_PREFIX:-/home/linuxbrew/.linuxbrew}/bin/brew"
fi
[ -x "$brew" ] || fail "brew is not installed (looked for '${brew}'); run on a runner with Homebrew, such as ubuntu-latest"

scratch=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/brew-tap.XXXXXX")
trap 'rm -rf -- "$scratch"' EXIT

# Checksums come from the release's .sha256 assets, fetched with a failing
# download so an error page is never taken for one. Appends `<target>=<sum>`
# to checksums, rather than printing, so a failure's message is not captured
# with it.
#   fetch_checksum <target>
checksums=""
fetch_checksum() {
  local target="$1" asset sum
  asset=$(expand_asset "$asset_pattern" "$name" "$version" "$target")
  echo "Downloading ${base_url}/${asset}.sha256"
  curl -fsSL -o "$scratch/$target.sha256" "${base_url}/${asset}.sha256" ||
    fail "could not download ${base_url}/${asset}.sha256"
  sum=$(checksum_of_file "$scratch/$target.sha256") ||
    fail "${asset}.sha256 does not start with a SHA-256 (64 lower-case hex digits)"
  checksums+="${checksums:+ }${target}=${sum}"
}
for target in $targets; do
  fetch_checksum "$target"
done

formula="$scratch/$name.rb"
if [ -n "$template" ]; then
  # A template holds a checksum placeholder for each listed target and for no
  # other: the unlisted ones are left unfilled below.
  for target in $BREW_TARGETS; do
    if [[ " $targets " == *" $target "* ]]; then
      grep -qF "{$(placeholder_of "$target")}" "$template" ||
        fail "template ${template} has no {$(placeholder_of "$target")}, but targets lists ${target}"
    elif grep -qF "{$(placeholder_of "$target")}" "$template"; then
      fail "template ${template} has {$(placeholder_of "$target")}, but targets does not list ${target}"
    fi
  done
  render_template "$template" "$version" "$checksums" >"$scratch/versioned"
  fill_placeholders "$scratch/versioned" NAME="$name" DESCRIPTION="$description" \
    LICENSE="$(license_value "$license")" HOMEPAGE="$homepage" >"$formula"
  # What the template leaves unfilled, with the metadata placeholders blanked:
  # a value holding a {PLACEHOLDER} is the caller's text, not the template's.
  fill_placeholders "$scratch/versioned" NAME= DESCRIPTION= LICENSE= HOMEPAGE= >"$scratch/template-left"
  if ! unfilled=$(unfilled_formula_placeholders "$scratch/template-left"); then
    echo "$unfilled"
    fail "unfilled placeholder in ${template}; only {VERSION}, {SHA256_<ARCH>_<OS>} for each of targets (${targets}), {NAME}, {DESCRIPTION}, {LICENSE} and {HOMEPAGE} are filled"
  fi
else
  render_generated "$name" "$version" "$description" "$homepage" "$license" \
    "$binaries" "$completions" "$man" "$repository" "$asset_pattern" \
    "$targets" "$checksums" "$doc_binaries" >"$formula"
fi
echo "::group::${name}.rb"
cat "$formula"
echo "::endgroup::"

# What the tap serves is the rendered file, so check it against the release,
# whichever way it was made.
class_line="class $(class_of "$name") < Formula"
[ "$(grep -cxF "$class_line" "$formula")" -eq 1 ] ||
  fail "the formula does not declare exactly one '${class_line}'"
mapfile -t formula_versions < <(sed -n 's/^[[:space:]]*version "\([^"]*\)"[[:space:]]*$/\1/p' "$formula")
[ "${#formula_versions[@]}" -eq 1 ] ||
  fail "the formula must have exactly one version \"...\" line, it has ${#formula_versions[@]}"
[ "${formula_versions[0]}" = "$version" ] ||
  fail "the formula's version '${formula_versions[0]}' is not the release's '${version}'"
mapfile -t pairs < <(formula_pairs "$formula")
# A url for a target that is not listed downloads what the release may not ship.
for target in $BREW_TARGETS; do
  [[ " $targets " != *" $target "* ]] || continue
  asset=$(expand_asset "$asset_pattern" "$name" "$version" "$target")
  for pair in "${pairs[@]}"; do
    read -r _ _ pair_url _ <<<"$pair"
    [ "$pair_url" != "https://github.com/${repository}/releases/download/v${version}/${asset}" ] ||
      fail "the formula downloads ${asset}, but targets does not list ${target}"
  done
done
[ "${#pairs[@]}" -eq "${#target_list[@]}" ] ||
  fail "the formula has ${#pairs[@]} url and sha256 pairs, but targets lists ${#target_list[@]}"
# A formula for one OS may keep its urls outside any on_macos or on_linux
# block; one for both must put each under its own.
oses=$(target_oses "$targets")
for target in $targets; do
  asset=$(expand_asset "$asset_pattern" "$name" "$version" "$target")
  want_url="https://github.com/${repository}/releases/download/v${version}/${asset}"
  want_os=$(target_os "$target")
  want_cpu=$(target_cpu "$target")
  found=""
  for pair in "${pairs[@]}"; do
    read -r pair_os pair_cpu pair_url pair_sha <<<"$pair"
    if [ "$pair_url" = "$want_url" ]; then
      found=$pair_sha
      found_os=$pair_os
      found_cpu=$pair_cpu
    fi
  done
  [ -n "$found" ] || fail "the formula does not download ${asset}: no url \"${want_url}\""
  [ "$found" = "$(checksum_for "$target" "$checksums")" ] ||
    fail "the formula's sha256 for ${asset} is not its checksum from the release"
  # Apple Silicon must get the arm64 binary: the url sits in its own CPU's
  # branch, not the other's. The only target's url sits in no OS or CPU branch,
  # so every machine Homebrew loads the formula on finds a URL.
  if [ "${#target_list[@]}" -eq 1 ]; then
    want_os=any
    want_cpu=any
  fi
  if ! { [ "$found_os" = "$want_os" ] || { [ "$found_os" = any ] && [[ "$oses" != *" "* ]]; }; } ||
    [ "$found_cpu" != "$want_cpu" ]; then
    fail "the url for ${asset} is not under its own branch: it sits under os '${found_os}' and cpu '${found_cpu}', want os '${want_os}' and cpu '${want_cpu}'"
  fi
done

# Under Formula/, as in the tap, which is where the style cops look.
out_dir="${RUNNER_TEMP:-$PWD}/brew-tap-out/${name}"
mkdir -p "$out_dir/Formula"
cp "$formula" "$out_dir/Formula/$name.rb"
echo "Styling $out_dir/Formula/$name.rb with ${brew}"
HOMEBREW_NO_AUTO_UPDATE=1 HOMEBREW_NO_ANALYTICS=1 HOMEBREW_NO_ENV_HINTS=1 \
  "$brew" style "$out_dir/Formula/$name.rb" ||
  fail "brew style found offenses in the formula"
echo "Rendered ${name} ${version} in ${out_dir}"

if [ -n "${GITHUB_OUTPUT:-}" ]; then
  {
    echo "name=$name"
    echo "version=$version"
    echo "directory=$out_dir"
    echo "formula=$out_dir/Formula/$name.rb"
  } >>"$GITHUB_OUTPUT"
fi
