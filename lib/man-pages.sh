#!/usr/bin/env bash
# The shell function a generated PKGBUILD and APKBUILD install a binary's man
# pages with, sourced by those actions' lib.sh files. The formula does the same
# in Ruby (brew-tap/lib.sh).

# Prints _install_man_pages <binary>, which runs `<binary> --man-dir <dir>` from
# $srcdir and installs every page it writes under its own man section. It is
# plain sh, since abuild runs it with busybox. The page names come from the
# binary when the package is built, so each is taken from a glob and checked:
# anything but a non-empty regular file named <page>.<1-9>, a missing
# <binary>.1, or a page another binary already installed fails the build.
#   render_man_pages_function <gzip>
# <gzip> is "true" to compress each page, "false" to leave that to the package
# manager.
render_man_pages_function() {
  local suffix=""
  [ "$1" = false ] || suffix=.gz
  cat <<'SHELL'
# Installs every man page `$1 --man-dir` writes, each in its own section.
_install_man_pages() {
    local dir page file section dest
    dir=$(mktemp -d "$srcdir/$1-man.XXXXXX") || return 1
    "$srcdir/$1" --man-dir "$dir" || return 1
    [ -s "$dir/$1.1" ] || { echo "$1: --man-dir wrote no $1.1" >&2; return 1; }
    for page in "$dir"/* "$dir"/.[!.]* "$dir"/..?*; do
        # A pattern that matches nothing stays as it is.
        [ -e "$page" ] || [ -L "$page" ] || continue
        file=${page##*/}
        section=
        case "$file" in
            .*) ;;
            ?*.[1-9]) section=${file##*.} ;;
        esac
        if [ -z "$section" ] || [ -L "$page" ] || [ ! -f "$page" ] || [ ! -s "$page" ]; then
            echo "$1: --man-dir wrote '$file', which is not a man page" >&2
            return 1
        fi
SHELL
  # shellcheck disable=SC2016 # the package file's own variables
  printf '        dest="$pkgdir/usr/share/man/man$section/$file%s"\n' "$suffix"
  cat <<'SHELL'
        if [ -e "$dest" ]; then
            echo "$1: --man-dir wrote '$file', which another binary already installed" >&2
            return 1
        fi
SHELL
  if [ -n "$suffix" ]; then
    cat <<'SHELL'
        gzip -9 "$page" || return 1
        page=$page.gz
SHELL
  fi
  cat <<'SHELL'
        install -Dm644 "$page" "$dest" || return 1
    done
}
SHELL
}
