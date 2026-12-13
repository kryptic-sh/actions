#!/usr/bin/env bash
# Pure checks shared by the packaging actions' lib.sh files (alpine-apk,
# aur-bin and brew-tap), sourced so each action's tests can run them without a
# build.

# Prints the version for a vX.Y.Z tag; fails for anything else.
version_of_tag() {
  case "$1" in
    v?*) printf '%s\n' "${1#v}" ;;
    *) return 1 ;;
  esac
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
