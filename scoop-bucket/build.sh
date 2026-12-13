#!/usr/bin/env bash
# Renders the Scoop manifest for a release's Windows zips and checks it against
# the release. Pushes nothing: push.sh does that.
#
# Inputs arrive through the environment (set by action.yml):
#   INPUT_NAME         upstream name, as the release assets are named, and the
#                      manifest's name. Empty is the repository's name
#   INPUT_VERSION      manifest version; empty takes it from INPUT_TAG
#   INPUT_TAG          the release tag, "vX.Y.Z"
#   INPUT_DESCRIPTION  one-line description (generated manifest)
#   INPUT_HOMEPAGE     homepage; empty is the repository's URL
#   INPUT_LICENSE      whitespace-separated SPDX identifiers (generated);
#                      several mean any of them
#   INPUT_BINARIES     whitespace-separated binaries in the zip, without
#                      ".exe"; empty is the manifest name
#   INPUT_DEPENDS      whitespace-separated Scoop dependencies, `name` or
#                      `bucket/name`; may be empty
#   INPUT_NOTES        one line shown after installing; may be empty
#   INPUT_ASSET        release asset name with {NAME}, {VERSION} and {TARGET}
#   INPUT_TARGETS      whitespace-separated release targets the manifest
#                      downloads: x86_64-pc-windows-msvc (64bit) and
#                      aarch64-pc-windows-msvc (arm64)
#   INPUT_TEMPLATE     a repo's manifest template, used instead of generating
#                      one
#   INPUT_DRY_RUN      "true" marks a rehearsal (push.sh pushes nothing)
#   GITHUB_REPOSITORY  owner/name of the repository the release is in
#   GITHUB_OUTPUT      where the outputs are written, when set
#   RUNNER_TEMP        where the rendered files are left (scoop-bucket-out/<name>)
#
# Test hook, not part of the interface: SCOOP_BUCKET_TEST_BASE_URL, an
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
homepage=${INPUT_HOMEPAGE:-}
license=${INPUT_LICENSE:-}
binaries=${INPUT_BINARIES:-}
depends=${INPUT_DEPENDS:-}
notes=${INPUT_NOTES:-}
asset_pattern=${INPUT_ASSET:-}
targets=${INPUT_TARGETS:-}
template=${INPUT_TEMPLATE:-}
dry_run=${INPUT_DRY_RUN:-false}
repository=${GITHUB_REPOSITORY:-}
base_url=${SCOOP_BUCKET_TEST_BASE_URL:-}

normalize_lists targets license binaries depends

[ "$dry_run" = true ] || [ "$dry_run" = false ] ||
  fail "dry-run must be 'true' or 'false', got '${dry_run}'"

[[ "$repository" =~ ^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$ ]] ||
  fail "GITHUB_REPOSITORY '${repository}' is not owner/name"
[ -n "$name" ] || name=${repository#*/}
is_word "$name" ||
  fail "name '${name}' is not a manifest name (lower-case letters, digits and . _ + -, starting with a letter or digit)"
is_target_list "$targets" ||
  fail "targets '${targets}' must be x86_64-pc-windows-msvc and aarch64-pc-windows-msvc, each at most once, and at least one"
is_asset_pattern "$asset_pattern" ||
  fail "asset '${asset_pattern}' must be a file name with {VERSION} and {TARGET} in it"

# A real run publishes under the tag, so the tag must be a version tag whatever
# the version input says.
if [ "$dry_run" = false ]; then
  version_of_tag "$tag" >/dev/null ||
    fail "tag '${tag}' does not start with 'v'; manifests are published from vX.Y.Z tags"
fi
if [ -z "$version" ]; then
  version=$(version_of_tag "$tag") ||
    fail "tag '${tag}' does not start with 'v'; set version, or run on a vX.Y.Z tag"
fi
is_release_version "$version" ||
  fail "version '${version}' is not a manifest version (digits and letters, with . _ and +; no hyphen)"
if [ "$dry_run" = false ] && [ "$version" != "${tag#v}" ]; then
  fail "version '${version}' is not the tag '${tag}' without its 'v'"
fi

if [ -z "$template" ]; then
  [ -n "$homepage" ] || homepage="https://github.com/${repository}"
  is_manifest_text "$description" ||
    fail "description is empty or has a control character in it"
  is_manifest_text "$homepage" ||
    fail "homepage has a control character in it"
  [ -z "$notes" ] || is_manifest_text "$notes" ||
    fail "notes has a control character in it (it is one line)"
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
    is_dependency "$word" || fail "'${word}' is not a valid dependency (name or bucket/name)"
  done
elif [ ! -f "$template" ]; then
  fail "template '${template}' does not exist"
fi
command -v jq >/dev/null || fail "jq is not installed; it renders and checks the manifest"

if [ -n "$base_url" ]; then
  [[ "$base_url" =~ ^http://(127\.0\.0\.1|localhost)(:[0-9]+)?(/|$) ]] ||
    fail "SCOOP_BUCKET_TEST_BASE_URL must be an http://127.0.0.1 or http://localhost URL, got '${base_url}'"
  echo "::warning::SCOOP_BUCKET_TEST_BASE_URL is set: checksums come from ${base_url}. This is for tests only."
else
  base_url="https://github.com/${repository}/releases/download/v${version}"
fi

scratch=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/scoop-bucket.XXXXXX")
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

manifest="$scratch/$name.json"
if [ -n "$template" ]; then
  # A template holds a checksum placeholder for each listed target and for no
  # other: the unlisted ones are left unfilled below.
  for target in $targets; do
    grep -qF "{$(placeholder_of "$target")}" -- "$template" ||
      fail "template ${template} has no {$(placeholder_of "$target")}, but targets lists ${target}"
  done
  render_template "$template" "$version" "$checksums" >"$manifest"
else
  render_generated "$name" "$version" "$description" "$homepage" "$license" \
    "$binaries" "$depends" "$notes" "$repository" "$asset_pattern" \
    "$targets" "$checksums" >"$manifest"
fi
echo "::group::${name}.json"
cat "$manifest"
echo "::endgroup::"

# What the bucket serves is the rendered file, so check it against the release,
# whichever way it was made.
if ! unfilled=$(unfilled_placeholders "$manifest"); then
  echo "$unfilled"
  fail "unfilled placeholder in the manifest; only {VERSION} and {SHA256_<ARCH>_WINDOWS} for each of targets (${targets}) are filled"
fi
jq -e . "$manifest" >/dev/null 2>"$scratch/jq.err" ||
  fail "the manifest is not valid JSON: $(head -n 1 "$scratch/jq.err")"
jq -e 'type == "object"' "$manifest" >/dev/null ||
  fail "the manifest is not a JSON object"

for field in version description homepage; do
  jq -e --arg f "$field" '.[$f] | strings | length > 0' "$manifest" >/dev/null ||
    fail "the manifest has no ${field}, or it is not a non-empty string"
done
jq -e '.license | if type == "string" then length > 0
  elif type == "object" then (.identifier | strings | length > 0) else false end' "$manifest" >/dev/null ||
  fail "the manifest has no license (a string, or an object with an identifier)"
# A bin entry is a file name (never a bare extension) or an [exe, alias...]
# array; bin is one name or a non-empty array of entries.
jq -e 'def name: type == "string" and length > 0 and (startswith(".") | not);
  def alias: type == "array" and length >= 2 and all(.[]; type == "string" and length > 0);
  .bin | if type == "string" then name
  elif type == "array" then length > 0 and all(.[]; name or alias) else false end' "$manifest" >/dev/null ||
  fail "the manifest has no bin, or one of its entries is not a file name or an [exe, alias] array"
jq -e '.architecture | type == "object"' "$manifest" >/dev/null ||
  fail "the manifest has no architecture object"

manifest_version=$(jq -r '.version' "$manifest")
[ "$manifest_version" = "$version" ] ||
  fail "the manifest's version '${manifest_version}' is not the release's '${version}'"

rows=$(arch_rows "$repository" "$name" "$version" "$asset_pattern" "$targets" "$checksums")
want_arches=$(cut -d' ' -f1 <<<"$rows" | tr '\n' ' ')
want_arches=${want_arches% }
# keys sorts 64bit before arm64, the order arch_rows prints them in.
arches=$(jq -r '.architecture | keys | join(" ")' "$manifest")
[ "$arches" = "$want_arches" ] ||
  fail "the manifest's architectures are '${arches}', but targets lists '${want_arches}'"

# Each url sits under its own architecture: Windows on Arm must get the arm64
# zip, not the x86_64 one, so a swapped pair fails here even when each hash is
# its url's.
while read -r arch asset want_url want_hash want_auto; do
  got_url=$(jq -r --arg a "$arch" '(.architecture[$a] | objects | .url | strings) // ""' "$manifest")
  [ "$got_url" = "$want_url" ] ||
    fail "the url of architecture '${arch}' is '${got_url}', not the release asset ${asset} ('${want_url}')"
  got_hash=$(jq -r --arg a "$arch" '(.architecture[$a] | objects | .hash | strings) // ""' "$manifest")
  [ "$got_hash" = "$want_hash" ] ||
    fail "the hash of architecture '${arch}' is '${got_hash}', not the checksum of ${asset} from the release"
done <<<"$rows"

# checkver and autoupdate are optional, but ones that are there must follow the
# release, or the bucket's own autoupdate would move users to another file.
# Only the forms every repo's manifest uses are accepted: checkver reads the
# repository's GitHub releases, and autoupdate has urls per architecture and one
# hash url, no url or hash of its own per entry.
if jq -e 'has("checkver")' "$manifest" >/dev/null; then
  want_checkver="https://github.com/${repository}"
  jq -e --arg g "$want_checkver" '.checkver == {github: $g}' "$manifest" >/dev/null ||
    fail "the manifest's checkver is $(jq -c '.checkver' "$manifest"), not {\"github\":\"${want_checkver}\"}"
fi
if jq -e 'has("autoupdate")' "$manifest" >/dev/null; then
  auto_arches=$(jq -r '(.autoupdate | objects | .architecture | objects | keys | join(" ")) // ""' "$manifest")
  [ "$auto_arches" = "$want_arches" ] ||
    fail "the manifest's autoupdate architectures are '${auto_arches}', but targets lists '${want_arches}'"
  jq -e '.autoupdate | has("url") | not' "$manifest" >/dev/null ||
    fail "the manifest's autoupdate has a url of its own; autoupdate urls go under architecture"
  while read -r arch asset want_url want_hash want_auto; do
    got_auto=$(jq -r --arg a "$arch" '(.autoupdate.architecture[$a] | objects | .url | strings) // ""' "$manifest")
    [ "$got_auto" = "$want_auto" ] ||
      fail "the autoupdate url of architecture '${arch}' is '${got_auto}', not '${want_auto}' (${asset} for a new version)"
    jq -e --arg a "$arch" '.autoupdate.architecture[$a] | has("hash") | not' "$manifest" >/dev/null ||
      fail "the autoupdate of architecture '${arch}' has a hash of its own; the hash is read from the release's .sha256 file"
  done <<<"$rows"
  got_hash_url=$(jq -r '(.autoupdate | objects | .hash | objects | .url | strings) // ""' "$manifest")
  [ "$got_hash_url" = "$AUTOUPDATE_HASH_URL" ] ||
    fail "the manifest's autoupdate hash url is '${got_hash_url}', not '${AUTOUPDATE_HASH_URL}' (the release's .sha256 files)"
fi

out_dir="${RUNNER_TEMP:-$PWD}/scoop-bucket-out/${name}"
mkdir -p "$out_dir/bucket"
cp "$manifest" "$out_dir/bucket/$name.json"
echo "Rendered ${name} ${version} in ${out_dir}"

if [ -n "${GITHUB_OUTPUT:-}" ]; then
  {
    echo "name=$name"
    echo "version=$version"
    echo "directory=$out_dir"
    echo "manifest=$out_dir/bucket/$name.json"
  } >>"$GITHUB_OUTPUT"
fi
