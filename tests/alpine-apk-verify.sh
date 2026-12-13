#!/usr/bin/env bash
# Installs a built fixture .apk into a fresh Alpine container and checks what
# it put on disk. Used by tests/alpine-apk.sh and by the CI self-test.
#   alpine-apk-verify.sh <image> <apk> <generated|template>
# "generated" expects the files the self-test's generated APKBUILD installs
# (both binaries, completions for three shells, a man page, and its tzdata
# dependency pulled in); "template" expects
# the fixture template's (both binaries, a bash completion, its install script
# ran).
set -euo pipefail

image=${1:?usage: alpine-apk-verify.sh <image> <apk> <generated|template>}
apk=${2:?}
mode=${3:?}
case "$mode" in
  generated | template) ;;
  *)
    echo "mode must be generated or template, got '${mode}'"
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
  if [ "$MODE" = generated ]; then
    check test "$(cat /usr/share/zsh/site-functions/_fixtool)" = "complete fixtool zsh"
    check test "$(cat /usr/share/fish/vendor_completions.d/fixtool.fish)" = "complete fixtool fish"
    check test "$(zcat /usr/share/man/man1/fixtool.1.gz | head -1)" = ".TH FIXTOOL 1"
    check apk info -e tzdata
  else
    printf "%s" "$out" | grep -q "fixtool installed" || { echo "FAIL: install script did not run"; echo "$out"; exit 1; }
  fi
  echo "installed and checked ($(cat /etc/alpine-release))"
' 2>&1
