#!/usr/bin/env bash
# Broken stand-ins for the fixture release's fixtool, for the tests that build a
# package from what a binary's --completions, --man and --man-dir write. Sourced
# by tests/aur-bin.sh, tests/alpine-apk.sh and tests/brew-tap-install.sh; the
# working ones are fixtool and fixtool-extra in tests/fixtures/alpine-apk.

doc_fixtures="$(dirname "${BASH_SOURCE[0]}")/fixtures/alpine-apk"

# Each way --man-dir can go wrong: what is wrong, the text the package build
# must fail with, and the shell that runs in the man directory in place of the
# working binary's.
broken_man_dirs=(
  "no page at all|fixtool: --man-dir wrote no fixtool.1|:"
  "no page for the binary itself|fixtool: --man-dir wrote no fixtool.1|echo x >fixtool-run.1"
  "an empty page for the binary itself|fixtool: --man-dir wrote no fixtool.1|: >fixtool.1"
  "an empty page beside a good one|fixtool: --man-dir wrote 'fixtool-run.1', which is not a man page|echo x >fixtool.1; : >fixtool-run.1"
  "a file with no section|fixtool: --man-dir wrote 'README', which is not a man page|echo x >fixtool.1; echo x >README"
  "a section that is not a digit|fixtool: --man-dir wrote 'fixtool.md', which is not a man page|echo x >fixtool.1; echo x >fixtool.md"
  "a hidden file|fixtool: --man-dir wrote '.fixtool.1', which is not a man page|echo x >fixtool.1; echo x >.fixtool.1"
  "a directory|fixtool: --man-dir wrote 'sub.1', which is not a man page|echo x >fixtool.1; mkdir sub.1"
  "a link out of the directory|fixtool: --man-dir wrote 'passwd.5', which is not a man page|echo x >fixtool.1; ln -s /etc/passwd passwd.5"
  "a page another binary has|fixtool-extra: --man-dir wrote 'fixtool-extra.1', which another binary already installed|echo x >fixtool.1; echo x >fixtool-extra.1"
  "a page and then fails|fixtool: disk full|echo x >fixtool.1; echo 'fixtool: disk full' >&2; exit 3"
)

# Prints a fixtool whose --man-dir runs a command in the directory it is given,
# and whose other flags work.
#   broken_fixtool <command>
broken_fixtool() {
  # shellcheck disable=SC2016 # the script's own parameters
  printf '%s\n' '#!/bin/sh' '[ "$1" = --man-dir ] || { echo "output of $*"; exit; }' 'cd "$2" || exit 1' "$1"
}

# A fixtool that exits 0 and prints nothing, whatever the flag.
silent_fixtool=$'#!/bin/sh\nexit 0'

# Fills a directory with what the fixture release's tarball holds.
#   doc_release <directory> [<fixtool>]
# <fixtool> is a script to put in place of the working fixtool.
doc_release() {
  mkdir -p "$1"
  cp "$doc_fixtures/fixtool" "$doc_fixtures/fixtool-extra" "$doc_fixtures/LICENSE" "$doc_fixtures/README.md" "$1/"
  [ -z "${2:-}" ] || printf '%s\n' "$2" >"$1/fixtool"
}

# Runs the package() of a rendered PKGBUILD or APKBUILD as its build tool does,
# under errexit and without pipefail, on what doc_release makes. The installed
# files are left in <work>/pkg.
#   run_rendered_package <shell> <rendered file> <work> [<fixtool>]
run_rendered_package() {
  local shell="$1" file="$2" work="$3"
  rm -rf -- "$work"
  mkdir -p "$work/pkg"
  doc_release "$work/src" "${4:-}"
  # A separate shell: errexit is ignored inside one run as an if condition.
  # shellcheck disable=SC2016 # expanded by the shell that runs it
  srcdir="$work/src" pkgdir="$work/pkg" "$shell" -ec '. "$1"; package' _ "$file"
}

# Prints the files under a directory, relative to it, one per line.
#   files_under <directory>
files_under() {
  (cd "$1" && find . -type f | sed 's|^\./||' | LC_ALL=C sort)
}

# Checks a generated PKGBUILD or APKBUILD for fixtool and fixtool-extra, both
# documented with completions and --man-dir, by running its package(): the
# working binaries' files are all installed, and each broken --man-dir fails the
# build for its reason. The caller defines fail() and $out, a log file.
#   check_doc_package <shell> <rendered file> <work> <page suffix>
check_doc_package() {
  local shell="$1" file="$2" work="$3" suffix="$4" entry what want body
  : "${out:?}"
  run_rendered_package "$shell" "$file" "$work" >"$out" 2>&1 || fail "package() failed with working binaries"
  files_under "$work/pkg/usr/share" | grep -vE '^(licenses|doc)/' >"$work/installed"
  LC_ALL=C sort >"$work/wanted" <<WANT
bash-completion/completions/fixtool
bash-completion/completions/fixtool-extra
fish/vendor_completions.d/fixtool-extra.fish
fish/vendor_completions.d/fixtool.fish
man/man1/fixtool-extra.1$suffix
man/man1/fixtool-run.1$suffix
man/man1/fixtool.1$suffix
man/man5/fixtool.5$suffix
zsh/site-functions/_fixtool
zsh/site-functions/_fixtool-extra
WANT
  diff "$work/wanted" "$work/installed" >"$out" || fail "package() did not install every completion and page, and only those"
  [ "$(cat "$work/pkg/usr/share/zsh/site-functions/_fixtool-extra")" = "complete fixtool-extra zsh" ] ||
    fail "fixtool-extra's completions are not its own"
  # Page names are the binary's: any number of them, and spaces, are kept.
  # shellcheck disable=SC2016 # expanded by the script it goes into
  body='echo x >fixtool.1; echo x >"fix tool * a.7"; for i in 1 2 3 4 5; do echo x >"fixtool-$i.8"; done'
  run_rendered_package "$shell" "$file" "$work" "$(broken_fixtool "$body")" \
    >"$out" 2>&1 || fail "package() failed with odd page names"
  [ -s "$work/pkg/usr/share/man/man7/fix tool * a.7$suffix" ] || fail "a page with spaces in its name was not installed"
  [ "$(files_under "$work/pkg/usr/share/man/man8" | wc -l)" -eq 5 ] || fail "not every page of a section was installed"
  echo "ok: package() installs every completion and page of both binaries"
  for entry in "${broken_man_dirs[@]}"; do
    IFS='|' read -r what want body <<<"$entry"
    if run_rendered_package "$shell" "$file" "$work" \
      "$(broken_fixtool "$body")" >"$out" 2>&1; then
      fail "package() succeeded though --man-dir wrote $what"
    fi
    grep -qxF -- "$want" "$out" || fail "--man-dir writing $what: package() failed, but without '$want'"
    echo "ok: package() fails when --man-dir writes $what"
  done
}

# Checks a generated PKGBUILD or APKBUILD for fixtool alone, with completions
# and man set to true or not: a binary that exits 0 and prints nothing fails
# package() at the first output, <flag>.
#   check_silent_binary <shell> <rendered file> <work> <flag>
check_silent_binary() {
  run_rendered_package "$1" "$2" "$3" >"$out" 2>&1 || fail "package() failed with a working binary"
  if run_rendered_package "$1" "$2" "$3" "$silent_fixtool" >"$out" 2>&1; then
    fail "package() succeeded though $4 printed nothing"
  fi
  grep -qxF "fixtool: $4 produced no output" "$out" || fail "the refusal does not name $4"
  echo "ok: package() fails when $4 prints nothing"
}
