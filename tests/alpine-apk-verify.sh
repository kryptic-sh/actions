#!/usr/bin/env bash
# Installs a built fixture .apk into a fresh Alpine container and checks what
# it put on disk. Used by tests/alpine-apk.sh and by the CI self-test.
#   alpine-apk-verify.sh <image> <apk> <generated|template|cargo>
# "generated" expects the files the self-test's generated APKBUILD installs
# (both binaries, completions for three shells, a man page, and its tzdata
# dependency pulled in); "template" expects
# the fixture template's (both binaries, a bash completion, its install script
# ran); "cargo" expects what "generated" does, from an APKBUILD generated with
# no metadata input at all, and the description, homepage and license of the
# workspace fixture crate in tests/fixtures/crate-metadata, with every man page
# and the completions of both binaries.
set -euo pipefail

image=${1:?usage: alpine-apk-verify.sh <image> <apk> <generated|template|cargo>}
apk=${2:?}
mode=${3:?}
case "$mode" in
  generated | template | cargo) ;;
  *)
    echo "mode must be generated, template or cargo, got '${mode}'"
    exit 2
    ;;
esac
[ -f "$apk" ] || { echo "FAIL: ${apk} does not exist"; exit 1; }

apk_dir=$(cd "$(dirname "$apk")" && pwd)
docker run --rm -e MODE="$mode" -v "$apk_dir:/pkg:ro" "$image" sh -eu -c '
  out=$(apk add --no-cache --allow-untrusted "/pkg/'"$(basename "$apk")"'" 2>&1) || { echo "$out"; exit 1; }
  check() {
    if ! "$@"; then echo "FAIL: $*"; exit 1; fi
  }
  check test "$(fixtool)" = "fixtool ok"
  check test "$(fixtool-extra)" = "fixtool-extra ok"
  check test -s /usr/share/licenses/fixtool/LICENSE
  check test -s /usr/share/doc/fixtool/README.md
  check test "$(cat /usr/share/bash-completion/completions/fixtool)" = "complete fixtool bash"
  if [ "$MODE" = cargo ]; then
    info=$(apk info -d -w --license fixtool)
    for want in "Fixture tool for the kryptic-sh actions, read from Cargo" \
      "https://www.kryptic.sh/projects/fixtool/" "MIT OR Apache-2.0"; do
      printf "%s\n" "$info" | grep -qxF "$want" || { echo "FAIL: apk info lacks $want"; echo "$info"; exit 1; }
    done
  fi
  if [ "$MODE" != template ]; then
    check test "$(cat /usr/share/zsh/site-functions/_fixtool)" = "complete fixtool zsh"
    check test "$(cat /usr/share/fish/vendor_completions.d/fixtool.fish)" = "complete fixtool fish"
    check test "$(zcat /usr/share/man/man1/fixtool.1.gz | head -1)" = ".TH FIXTOOL 1"
    check apk info -e tzdata
    if [ "$MODE" = cargo ]; then
      check test "$(cat /usr/share/zsh/site-functions/_fixtool-extra)" = "complete fixtool-extra zsh"
      check test "$(zcat /usr/share/man/man1/fixtool-run.1.gz | head -1)" = ".TH FIXTOOL-RUN 1"
      check test "$(zcat /usr/share/man/man5/fixtool.5.gz | head -1)" = ".TH FIXTOOL 5"
      check test "$(zcat /usr/share/man/man1/fixtool-extra.1.gz | head -1)" = ".TH FIXTOOL-EXTRA 1"
    fi
  else
    printf "%s" "$out" | grep -q "fixtool installed" || { echo "FAIL: install script did not run"; echo "$out"; exit 1; }
  fi
  echo "installed and checked ($(cat /etc/alpine-release))"
' 2>&1
