#!/usr/bin/env bash
# Pure checks shared by the packaging actions' lib.sh files, sourced so each
# action's tests can run them without a build.

# Prints the version for a vX.Y.Z tag; fails for anything else.
version_of_tag() {
  case "$1" in
    v?*) printf '%s\n' "${1#v}" ;;
    *) return 1 ;;
  esac
}

# Rewrites each named variable, a whitespace-separated list from an input (a
# YAML block scalar gives newlines), as its words with one space between them
# and none at either end, so that what is checked is what is rendered and no
# empty word survives a later split on a space.
#   normalize_lists <variable>...
normalize_lists() {
  local _nl_name
  local -a _nl_words
  for _nl_name in "$@"; do
    read -r -d '' -a _nl_words <<<"${!_nl_name//$'\r'/ }" || true
    printf -v "$_nl_name" '%s' "${_nl_words[*]}"
  done
}

# A version written into a package file and into release URLs. No hyphen, so a
# prerelease tag such as v1.2.3-rc1 is refused and never becomes the
# repository's newest version.
is_release_version() {
  [[ "$1" =~ ^[0-9][0-9A-Za-z._+]*$ ]]
}

# The release asset name pattern: a file name with {NAME}, {VERSION} and
# {TARGET} in it, the last two required (without them the targets, or two
# versions, would name one file).
is_asset_pattern() {
  local pattern='^[A-Za-z0-9._+{}-]+$'
  [[ "$1" =~ $pattern && "$1" == *'{VERSION}'* && "$1" == *'{TARGET}'* ]]
}

# Prints the asset name.
#   expand_asset <pattern> <name> <version> <target>
expand_asset() {
  local pattern="$1"
  pattern=${pattern//'{NAME}'/$2}
  pattern=${pattern//'{VERSION}'/$3}
  printf '%s\n' "${pattern//'{TARGET}'/$4}"
}

# A package or binary name, safe to write into a package file and a path.
is_word() {
  [[ "$1" =~ ^[a-z0-9][a-z0-9._+-]*$ ]]
}

# Free text written inside double quotes in a package file: nothing the shell
# would expand or that would end the string, and no control character (a
# newline, tab or carriage return included).
is_plain_text() {
  [[ -n "$1" && "$1" != *[\"\$\`\\]* && "$1" != *[[:cntrl:]]* ]]
}

# Prints any "{PLACEHOLDER}" left in a rendered package file. A "${var}" is
# shell, not a placeholder. Success when there is none.
unfilled_placeholders() {
  ! grep -nE '(^|[^$])\{[A-Z][A-Z0-9_]*\}' "$1"
}

# An SPDX license identifier.
is_license_id() {
  [[ "$1" =~ ^[A-Za-z0-9][A-Za-z0-9.+-]*$ ]]
}

# Prints the checksum of a key (an architecture, a target) from a list of
# key=sum pairs.
#   checksum_for <key> <pairs>
checksum_for() {
  local pair
  for pair in $2; do
    if [ "${pair%%=*}" = "$1" ]; then
      printf '%s\n' "${pair#*=}"
      return 0
    fi
  done
  return 1
}

# Prints the SHA-256 a `.sha256` file holds: the first field of its first line,
# 64 lower-case hex digits. Fails, printing nothing, for an empty file or any
# other first field.
#   checksum_of_file <file>
checksum_of_file() {
  local sum
  sum=$(awk 'NR == 1 { print $1; exit }' "$1")
  [[ "$sum" =~ ^[0-9a-f]{64}$ ]] || return 1
  printf '%s\n' "$sum"
}
