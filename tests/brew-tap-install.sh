#!/usr/bin/env bash
# Installs the formulas brew-tap generates with a real Homebrew: the fixture
# release's binaries with their completions and man pages, from a throwaway tap,
# and then with each fixtool that writes nothing or something that is not a man
# page, which must fail the install for its reason. It adds a tap and a formula
# to the Homebrew it runs, and removes both at the end.
# Needs a Linux machine with Homebrew.
set -euo pipefail

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
scratch=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/brew-tap-install-test.XXXXXX")
out="$scratch/out.log"
tap=kryptic-actions/selftest

fail() {
  echo "FAIL: $*"
  [ ! -f "$out" ] || cat "$out"
  exit 1
}

brew=$(command -v brew) || brew="${HOMEBREW_PREFIX:-/home/linuxbrew/.linuxbrew}/bin/brew"
[ -x "$brew" ] || fail "brew is not installed (looked for '${brew}')"
export HOMEBREW_NO_AUTO_UPDATE=1 HOMEBREW_NO_ANALYTICS=1 HOMEBREW_NO_ENV_HINTS=1 HOMEBREW_NO_INSTALL_CLEANUP=1

cleanup() {
  "$brew" uninstall --force "$tap/fixtool" >/dev/null 2>&1 || true
  "$brew" untap --force "$tap" >/dev/null 2>&1 || true
  rm -rf -- "$scratch"
}
trap cleanup EXIT

# shellcheck source=../brew-tap/lib.sh
source "$root/brew-tap/lib.sh"
# shellcheck source=doc-binaries.sh
source "$root/tests/doc-binaries.sh"

"$brew" tap-new --no-git "$tap" >"$out" 2>&1 || fail "brew tap-new"
# Homebrew loads only trusted taps, in the versions that have the command.
if "$brew" help trust >/dev/null 2>&1; then
  "$brew" trust --tap "$tap" >"$out" 2>&1 || fail "brew trust"
fi
formula="$("$brew" --repository "$tap")/Formula/fixtool.rb"
keg="$("$brew" --cellar)/fixtool/1.0.0"
targets="aarch64-unknown-linux-gnu x86_64-unknown-linux-gnu"

# brew_install <man> [<fixtool>]: renders the formula with completions and man,
# points its downloads at a tarball of the fixture's binaries, and installs it.
# The tarball has a new name each time, since Homebrew caches a download by its
# URL.
count=0
brew_install() {
  local tarball sum
  "$brew" uninstall --force "$tap/fixtool" >/dev/null 2>&1 || true
  count=$((count + 1))
  tarball="$scratch/release-$count.tar.gz"
  doc_release "$scratch/release-$count" "${2:-}"
  tar -C "$scratch/release-$count" -czf "$tarball" fixtool fixtool-extra LICENSE README.md
  sum=$(sha256sum "$tarball" | cut -d' ' -f1)
  render_generated fixtool 1.0.0 "Fixture tool" https://x.invalid MIT "fixtool fixtool-extra" true "$1" \
    kryptic-sh/actions '{NAME}-v{VERSION}-{TARGET}.tar.gz' "$targets" \
    "aarch64-unknown-linux-gnu=$sum x86_64-unknown-linux-gnu=$sum" "fixtool fixtool-extra" |
    sed "s|^\( *url \)\".*\"|\1\"file://$tarball\"|" >"$formula"
  [ "$(grep -cF "url \"file://$tarball\"" "$formula")" -eq 2 ] || fail "the formula's urls were not replaced"
  "$brew" install --formula "$tap/fixtool" >"$out" 2>&1
}
# refused <what> <fragment> <man> <fixtool>: the install fails, and says why.
refused() {
  if brew_install "$3" "$4"; then fail "brew installed it though $1"; fi
  grep -qF -- "$2" "$out" || fail "$1: brew failed, but without '$2'"
  echo "ok: brew refuses it when $1"
}

completions="etc/bash_completion.d/fixtool
etc/bash_completion.d/fixtool-extra
share/fish/vendor_completions.d/fixtool-extra.fish
share/fish/vendor_completions.d/fixtool.fish
share/zsh/site-functions/_fixtool
share/zsh/site-functions/_fixtool-extra"
# check_installed <page>...: the keg holds both binaries' completions and these
# pages, and no other.
check_installed() {
  local page
  {
    echo "$completions"
    for page in "$@"; do echo "share/man/$page"; done
  } | LC_ALL=C sort >"$scratch/wanted"
  files_under "$keg" | grep -E '^(etc|share)/' | grep -v '^share/doc/' >"$scratch/installed" || true
  diff "$scratch/wanted" "$scratch/installed" >"$out" || fail "the keg does not hold every completion and page"
  [ "$(cat "$keg/share/zsh/site-functions/_fixtool-extra")" = "complete fixtool-extra zsh" ] ||
    fail "fixtool-extra's completions are not its own"
}

brew_install true || fail "brew did not install the formula with man set to true"
check_installed man1/fixtool.1 man1/fixtool-extra.1
echo "ok: brew installs the completions and the one man page of both binaries"
brew_install dir || fail "brew did not install the formula with man set to dir"
check_installed man1/fixtool.1 man1/fixtool-extra.1 man1/fixtool-run.1 man5/fixtool.5
[ "$(head -n 1 "$keg/share/man/man5/fixtool.5")" = ".TH FIXTOOL 5" ] || fail "fixtool.5 is not the page fixtool wrote"
echo "ok: brew installs every man page of both binaries, each in its section"

refused "a binary prints nothing" "bash_completion.d/fixtool is empty" true "$silent_fixtool"
for entry in "${broken_man_dirs[@]}"; do
  IFS='|' read -r what want body <<<"$entry"
  refused "--man-dir writes $what" "$want" dir "$(broken_fixtool "$body")"
done

echo "all brew-tap-install tests passed"
