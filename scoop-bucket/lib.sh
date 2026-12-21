#!/usr/bin/env bash
# Pure helpers for build.sh, kept apart so tests/scoop-bucket.sh can source and
# check them without running a build.

# shellcheck source=../lib/package-checks.sh
source "$(dirname "${BASH_SOURCE[0]}")/../lib/package-checks.sh"

# The release targets a manifest can download, one zip each, in the order the
# manifest lists their architectures: 64bit, then arm64.
SCOOP_TARGETS="x86_64-pc-windows-msvc aarch64-pc-windows-msvc"

# What Scoop substitutes in an autoupdate: the new version, and the url a hash
# is read from (the release's .sha256 file beside each zip).
# shellcheck disable=SC2016 # literals, not shell variables
{
  AUTOUPDATE_VERSION='$version'
  AUTOUPDATE_HASH_URL='$url.sha256'
}

# Free text of a manifest (description, homepage, notes): jq encodes it, so
# only a control character, which has no place in a one-line field, is refused.
is_manifest_text() {
  [[ -n "$1" && "$1" != *[[:cntrl:]]* ]]
}

# Prints a value as the body of a JSON string: escaped, without the quotes.
#   json_string_body <value>
json_string_body() {
  jq -rn --arg v "$1" '$v | @json | .[1:-1]'
}

# One entry of depends: a package name, optionally in a bucket (`bucket/name`).
is_dependency() {
  local pattern='^([A-Za-z0-9][A-Za-z0-9._+-]*/)?[A-Za-z0-9][A-Za-z0-9._+-]*$'
  [[ "$1" =~ $pattern ]]
}

# A non-empty, duplicate-free list of the Windows targets a release can ship.
is_target_list() {
  local target seen=" "
  [ -n "${1//[[:space:]]/}" ] || return 1
  for target in $1; do
    [[ " $SCOOP_TARGETS " == *" $target "* ]] || return 1
    [[ "$seen" != *" $target "* ]] || return 1
    seen+="$target "
  done
}

# The architecture key of a target in a manifest.
#   target_arch <target>
target_arch() {
  case "$1" in
    x86_64-pc-windows-msvc) echo 64bit ;;
    aarch64-pc-windows-msvc) echo arm64 ;;
    *) return 1 ;;
  esac
}

# The template placeholder holding a target's checksum: the repos' own names,
# {SHA256_X86_64_WINDOWS} and {SHA256_AARCH64_WINDOWS}.
#   placeholder_of <target>
placeholder_of() {
  local arch=${1%%-*}
  printf 'SHA256_%s_WINDOWS\n' "${arch^^}"
}

# Prints the URL of a release asset.
#   release_url <repository> <version> <asset>
release_url() {
  printf 'https://github.com/%s/releases/download/v%s/%s\n' "$1" "$2" "$3"
}

# Prints one line per target, in the manifest's order (64bit, arm64):
# `<arch> <asset> <url> <sha256> <autoupdate-url>`, what the manifest must say
# for it. The autoupdate url is the same with Scoop's $version in place of the
# version. <checksums> is whitespace-separated `<target>=<sha256>` pairs.
#   arch_rows <repository> <name> <version> <asset-pattern> <targets>
#     <checksums>
arch_rows() {
  local repository="$1" name="$2" version="$3" pattern="$4" targets="$5"
  local checksums="$6" target asset auto
  for target in $SCOOP_TARGETS; do
    [[ " $targets " == *" $target "* ]] || continue
    asset=$(expand_asset "$pattern" "$name" "$version" "$target")
    auto=$(expand_asset "$pattern" "$name" "$AUTOUPDATE_VERSION" "$target")
    printf '%s %s %s %s %s\n' "$(target_arch "$target")" "$asset" \
      "$(release_url "$repository" "$version" "$asset")" \
      "$(checksum_for "$target" "$checksums")" \
      "$(release_url "$repository" "$AUTOUPDATE_VERSION" "$auto")"
  done
}

# Prints the generated manifest, with the checkver and autoupdate every repo's
# manifest has. The JSON is written by jq, so no input needs escaping.
#   render_generated <name> <version> <description> <homepage> <license>
#     <binaries> <depends> <notes> <repository> <asset-pattern> <targets>
#     <checksums>
# <license>, <binaries> and <depends> are whitespace-separated (several
# licenses are joined with `|`, Scoop's "any of"; each binary gets `.exe`);
# <depends> and <notes> may be empty, and one binary or dependency is a string,
# several an array.
render_generated() {
  local name="$1" version="$2" description="$3" homepage="$4" license="$5"
  local binaries="$6" depends="$7" notes="$8" repository="$9"
  local pattern="${10}" targets="${11}" checksums="${12}" rows
  rows=$(arch_rows "$repository" "$name" "$version" "$pattern" "$targets" "$checksums")
  jq -n --arg version "$version" --arg description "$description" \
    --arg homepage "$homepage" --arg license "$license" \
    --arg binaries "$binaries" --arg depends "$depends" --arg notes "$notes" \
    --arg source "https://github.com/${repository}" --arg rows "$rows" \
    --arg hash_url "$AUTOUPDATE_HASH_URL" '
    def one_or_many: if length == 1 then .[0] else . end;
    def words: split(" ") | map(select(. != ""));
    ($rows | split("\n") | map(split(" ") | {arch: .[0], url: .[2], hash: .[3], auto: .[4]})) as $r
    | {
        version: $version,
        description: $description,
        homepage: $homepage,
        license: ($license | words | join("|")),
        architecture: ($r | map({key: .arch, value: {url, hash}}) | from_entries)
      }
      + (if $depends == "" then {} else {depends: ($depends | words | one_or_many)} end)
      + {bin: ($binaries | words | map(. + ".exe") | one_or_many)}
      + (if $notes == "" then {} else {notes: $notes} end)
      + {
          checkver: {github: $source},
          autoupdate: {
            architecture: ($r | map({key: .arch, value: {url: .auto}}) | from_entries),
            hash: {url: $hash_url}
          }
        }'
}

# Prints a repo's manifest template with {VERSION} and a {SHA256_<ARCH>_WINDOWS}
# for each target filled in. A placeholder for a target not listed stays, for
# unfilled_placeholders to find.
#   render_template <template> <version> <checksums>
# <checksums> is whitespace-separated `<target>=<sha256>` pairs.
render_template() {
  local pair
  local -a expressions=(-e "s/{VERSION}/$2/g")
  for pair in $3; do
    expressions+=(-e "s/{$(placeholder_of "${pair%%=*}")}/${pair#*=}/g")
  done
  sed "${expressions[@]}" -- "$1"
}
