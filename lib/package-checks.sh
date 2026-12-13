#!/usr/bin/env bash
# Pure checks shared by the packaging actions' lib.sh files (alpine-apk and
# aur-bin), sourced so each action's tests can run them without a build.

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
