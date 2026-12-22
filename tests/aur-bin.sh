#!/usr/bin/env bash
# Tests aur-bin: its helpers, the generated PKGBUILD against tmxr's own
# template, every refusal, the metadata read from the fixture crates in
# tests/fixtures/crate-metadata, real runs of the Arch container on generated
# and template PKGBUILDs for releases with both architectures and with x86_64
# only and on one generated from Cargo alone, a real makepkg of the fixture's
# binaries, and the push against a local bare
# repository standing in for the AUR. The release's .sha256 files come from a
# local server.
# Needs docker, network (the container refreshes the keyring and runs
# pacman -Su), python3, git, cargo and jq.
set -euo pipefail

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
action="$root/aur-bin"
fixtures="$root/tests/fixtures/aur-bin"
crates="$root/tests/fixtures/crate-metadata"
scratch=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/aur-bin-test.XXXXXX")
server_pid=""
cleanup() {
  if [ -n "$server_pid" ]; then
    kill "$server_pid" 2>/dev/null || true
  fi
  rm -rf -- "$scratch"
}
trap cleanup EXIT
out="$scratch/out.log"

default_image=$(sed -n 's|^    default: \(mirror\.gcr\.io/library/archlinux:[^ ]*@sha256:[0-9a-f]*\)$|\1|p' "$action/action.yml")
[ -n "$default_image" ] || { echo "FAIL: no default image in action.yml"; exit 1; }
real_git=$(command -v git)

fail() {
  echo "FAIL: $*"
  [ ! -f "$out" ] || cat "$out"
  exit 1
}

# shellcheck source=../aur-bin/lib.sh
source "$action/lib.sh"
# shellcheck source=doc-binaries.sh
source "$root/tests/doc-binaries.sh"

# --- helpers ---
check_eq() {
  [ "$2" = "$3" ] || fail "$1: got '$2', want '$3'"
  echo "ok: $1"
}
check_ok() {
  local what="$1"
  shift
  "$@" >/dev/null 2>&1 || fail "$what: expected success"
  echo "ok: $what"
}
check_no() {
  local what="$1"
  shift
  if "$@" >/dev/null 2>&1; then fail "$what: expected failure"; fi
  echo "ok: $what"
}

messy=$'\n  MIT \t Apache-2.0\r\n'
normalize_lists messy
check_eq "a list loses its blank lines, repeats and ends" "[$messy]" "[MIT Apache-2.0]"
check_eq "version of a tag" "$(version_of_tag v1.2.3)" 1.2.3
check_no "a tag without v has no version" version_of_tag 1.2.3
check_no "a bare v has no version" version_of_tag v
check_ok "plain version" is_release_version 1.2.3
check_ok "version with a plus and an underscore" is_release_version 1.2.3_rc1+git
check_no "hyphenated version" is_release_version 1.2.3-rc1
check_no "version with a colon" is_release_version 1:1.2.3
check_no "empty version" is_release_version ""
check_ok "dependency" is_dependency libxkbcommon-x11
check_ok "dependency with a constraint" is_dependency 'glibc>=2.39'
check_no "dependency with a quote" is_dependency "a'b"
check_no "dependency with a space" is_dependency 'a b'
check_no "dependency with a dollar" is_dependency $'a$b'
check_no "doc-binaries that the package installs" doc_binaries_problem "a b" "c b a"
check_eq "a doc binary the package does not install" "$(doc_binaries_problem "a b" "a bc")" \
  "completions and man run 'b' from the tarball (doc-binaries, by default the name), but binaries does not install it"
check_eq "a doc binary listed twice" "$(doc_binaries_problem "a b a" "a b")" "doc-binaries lists 'a' twice"
check_eq "a doc binary with a slash" "$(doc_binaries_problem ../a ../a)" "'../a' is not a valid binary name in doc-binaries"
check_ok "licence identifier" is_license_id Apache-2.0
check_no "licence with a quote" is_license_id "MIT'"
check_ok "default asset pattern" is_arch_asset_pattern '{NAME}-v{VERSION}-{ARCH}-unknown-linux-gnu.tar.gz'
check_ok "asset pattern without a name" is_arch_asset_pattern 'buffr-{VERSION}-{ARCH}.tar.gz'
check_no "asset pattern without an architecture" is_arch_asset_pattern '{NAME}-v{VERSION}.tar.gz'
check_no "asset pattern without a version" is_arch_asset_pattern '{NAME}-{ARCH}.tar.gz'
check_no "asset pattern with a slash" is_arch_asset_pattern '../{NAME}-{VERSION}-{ARCH}'
check_ok "both architectures" is_arch_list "x86_64 aarch64"
check_ok "aarch64 alone" is_arch_list aarch64
check_no "no architecture" is_arch_list ""
check_no "an unknown architecture" is_arch_list "x86_64 riscv64"
check_no "a repeated architecture" is_arch_list "x86_64 x86_64"
check_eq "checksum for an architecture" "$(checksum_for aarch64 'x86_64=aa aarch64=bb')" bb
check_no "no checksum for a missing architecture" checksum_for aarch64 'x86_64=aa'
check_eq "asset name" "$(expand_arch_asset '{NAME}-v{VERSION}-{ARCH}.tar.gz' tmxr 1.2.3 aarch64)" tmxr-v1.2.3-aarch64.tar.gz

sum=$(printf 'x' | sha256sum | cut -d' ' -f1)
printf '%s  some-file.tar.gz\n' "$sum" >"$scratch/good.sha256"
check_eq "checksum of a .sha256 file" "$(checksum_of_file "$scratch/good.sha256")" "$sum"
: >"$scratch/empty.sha256"
check_no "an empty .sha256 file has no checksum" checksum_of_file "$scratch/empty.sha256"
printf '<html>Not Found</html>\n' >"$scratch/html.sha256"
check_no "an error page has no checksum" checksum_of_file "$scratch/html.sha256"
printf '%s\n' "${sum:1}" >"$scratch/short.sha256"
check_no "a short checksum is refused" checksum_of_file "$scratch/short.sha256"
printf '%s\n' "${sum^^}" >"$scratch/upper.sha256"
check_no "an upper-case checksum is refused" checksum_of_file "$scratch/upper.sha256"

# --- the generated PKGBUILD against tmxr's own template ---
sum_x86_64=1111111111111111111111111111111111111111111111111111111111111111
sum_aarch64=2222222222222222222222222222222222222222222222222222222222222222
pattern='{NAME}-v{VERSION}-{ARCH}-unknown-linux-gnu.tar.gz'
tmxr_desc='tmux-style terminal multiplexer for Linux, macOS and Windows (binary release)'
# Without comments and blank lines: those are the template's and the action's
# own.
code_of() { grep -vE '^[[:space:]]*(#|$)' "$1"; }
render_generated tmxr 1.2.3 1 'kryptic.sh <hello at kryptic dot sh>' "$tmxr_desc" \
  https://github.com/kryptic-sh/tmxr MIT "" "" tmxr true true kryptic-sh/tmxr "$pattern" \
  "x86_64 aarch64" "x86_64=$sum_x86_64 aarch64=$sum_aarch64" >"$scratch/tmxr-generated"
render_template "$fixtures/tmxr/PKGBUILD-bin.in" 1.2.3 "x86_64=$sum_x86_64 aarch64=$sum_aarch64" >"$scratch/tmxr-template"
code_of "$scratch/tmxr-generated" >"$scratch/tmxr-generated.code"
code_of "$scratch/tmxr-template" >"$scratch/tmxr-template.code"
[ "$(wc -l <"$scratch/tmxr-template.code")" -gt 20 ] || fail "no code found in tmxr's template"
diff "$scratch/tmxr-template.code" "$scratch/tmxr-generated.code" >"$out" ||
  fail "tmxr: the generated PKGBUILD differs from the template's"
echo "ok: tmxr's generated PKGBUILD is its template, filled"
# The comparison must be able to fail: leaving the man page out has to show.
render_generated tmxr 1.2.3 1 'kryptic.sh <hello at kryptic dot sh>' "$tmxr_desc" \
  https://github.com/kryptic-sh/tmxr MIT "" "" tmxr true false kryptic-sh/tmxr "$pattern" \
  "x86_64 aarch64" "x86_64=$sum_x86_64 aarch64=$sum_aarch64" | grep -vE '^[[:space:]]*(#|$)' >"$scratch/no-man.code"
check_no "the comparison notices a missing man page" diff "$scratch/tmxr-template.code" "$scratch/no-man.code"

# package() has to fail when the shipped binary does: makepkg runs it with
# errexit but without pipefail. Run the rendered function against a fake binary.
run_package() { # <fake binary body> -> the status of package(), its stdout/stderr in $out
  local work="$scratch/package-run"
  rm -rf -- "$work"
  mkdir -p "$work/src" "$work/pkg"
  printf '%s\n' '#!/bin/sh' "$1" >"$work/src/tmxr"
  chmod +x "$work/src/tmxr"
  : >"$work/src/LICENSE" && : >"$work/src/README.md"
  # A separate bash: errexit is ignored inside a subshell run as an if condition.
  {
    printf 'srcdir=%q pkgdir=%q pkgname=tmxr-bin\n' "$work/src" "$work/pkg"
    sed -n '/^package() {$/,/^}$/p' "$scratch/tmxr-generated"
    echo package
  } >"$work/run.sh"
  bash -e "$work/run.sh" >"$out" 2>&1
}
run_package 'echo "output of $*"' || { cat "$out"; fail "package() failed with a working binary"; }
[ -s "$scratch/package-run/pkg/usr/share/man/man1/tmxr.1" ] || fail "package() did not install the man page"
[ -s "$scratch/package-run/pkg/usr/share/zsh/site-functions/_tmxr" ] || fail "package() did not install the zsh completions"
if run_package 'exit 3'; then fail "package() succeeded though the binary failed"; fi
if run_package 'exit 0'; then fail "package() succeeded though the binary printed nothing"; fi
grep -q "tmxr: --completions bash produced no output" "$out" || fail "the empty-output refusal does not name the output"
# The same run against the old piped form must succeed, or the checks above
# prove nothing: it is what built a package with empty completions.
mkdir -p "$scratch/old-pipe/src" "$scratch/old-pipe/pkg"
printf '%s\n' '#!/bin/sh' 'exit 3' >"$scratch/old-pipe/src/tmxr"
chmod +x "$scratch/old-pipe/src/tmxr"
# shellcheck disable=SC2016
printf 'srcdir=%q pkgdir=%q\n%s\n' "$scratch/old-pipe/src" "$scratch/old-pipe/pkg" \
  '"$srcdir/tmxr" --man | install -Dm644 /dev/stdin "$pkgdir/m"' >"$scratch/old-pipe/run.sh"
bash -e "$scratch/old-pipe/run.sh" >/dev/null 2>&1 || fail "the old piped form no longer shows the defect"
echo "ok: package() fails when the binary fails or prints nothing"

# Completions and every page of two binaries.
render_docs_pkgbuild() { # <checksum> [<doc-binaries>]
  render_generated fixtool 1.0.0 1 'M <m at x>' 'A fixture' https://x.invalid MIT "" "" "fixtool fixtool-extra" \
    true dir kryptic-sh/actions "$pattern" x86_64 "x86_64=$1" "${2:-}"
}
render_docs_pkgbuild "$sum_x86_64" "fixtool fixtool-extra" >"$scratch/docs-pkgbuild"
check_doc_package bash "$scratch/docs-pkgbuild" "$scratch/docs-run" ""
# Without doc-binaries, only the named one.
render_docs_pkgbuild "$sum_x86_64" >"$scratch/docs-default"
if grep -qE 'fixtool-extra(" --|$)' "$scratch/docs-default"; then fail "a binary that doc-binaries does not list is run"; fi
grep -qxF '    _install_man_pages fixtool' "$scratch/docs-default" || fail "the named binary's pages are not installed by default"
echo "ok: doc-binaries defaults to the name"

has() { grep -qxF -- "$2" "$1" || fail "$(basename "$1") lacks the line: $2"; }
lacks() { if grep -qF -- "$2" "$1"; then fail "$(basename "$1") has: $2"; fi; }
render_generated hjkl 0.9.0 2 'M <m at x>' 'An editor' https://hjkl.kryptic.sh/ 'MIT Apache-2.0' \
  'libxcb glibc>=2.39' $'a: b c\nd: e' "hjkl hjkl-extra" false false kryptic-sh/hjkl \
  'hjkl-{VERSION}-{ARCH}.tar.gz' "x86_64 aarch64" "x86_64=$sum_x86_64 aarch64=$sum_aarch64" >"$scratch/hjkl-generated"
has "$scratch/hjkl-generated" 'pkgname=hjkl-bin'
has "$scratch/hjkl-generated" 'pkgrel=2'
has "$scratch/hjkl-generated" 'url="https://hjkl.kryptic.sh/"'
has "$scratch/hjkl-generated" "license=('MIT' 'Apache-2.0')"
has "$scratch/hjkl-generated" "depends=('libxcb' 'glibc>=2.39')"
has "$scratch/hjkl-generated" "optdepends=('a: b c' 'd: e')"
has "$scratch/hjkl-generated" $'source_aarch64=("hjkl-${pkgver}-aarch64.tar.gz::https://github.com/kryptic-sh/hjkl/releases/download/v${pkgver}/hjkl-${pkgver}-aarch64.tar.gz")'
has "$scratch/hjkl-generated" $'    install -Dm755 "$srcdir/hjkl-extra" "$pkgdir/usr/bin/hjkl-extra"'
lacks "$scratch/hjkl-generated" '--completions'
lacks "$scratch/hjkl-generated" '--man'
render_generated hjkl 0.9.0 1 'M <m at x>' 'An editor' https://x.invalid MIT "" "" hjkl false false kryptic-sh/hjkl \
  "$pattern" "x86_64 aarch64" "x86_64=$sum_x86_64 aarch64=$sum_aarch64" >"$scratch/hjkl-bare"
lacks "$scratch/hjkl-bare" 'depends='
lacks "$scratch/hjkl-bare" 'optdepends='
# An x86_64-only release: nothing of aarch64 in the generated file.
render_generated hjkl 0.9.0 1 'M <m at x>' 'An editor' https://x.invalid MIT "" "" hjkl false false kryptic-sh/hjkl \
  "$pattern" x86_64 "x86_64=$sum_x86_64" >"$scratch/hjkl-x86"
has "$scratch/hjkl-x86" "arch=('x86_64')"
has "$scratch/hjkl-x86" "sha256sums_x86_64=('$sum_x86_64')"
lacks "$scratch/hjkl-x86" aarch64
# Lists on several lines are the whole list, not their first line.
render_generated hjkl 0.9.0 1 'M <m at x>' 'An editor' https://x.invalid $'MIT\nApache-2.0' $'libxcb\nglibc>=2.39' "" \
  $'hjkl\nhjkl-extra' false false kryptic-sh/hjkl "$pattern" $'x86_64\naarch64' "x86_64=$sum_x86_64 aarch64=$sum_aarch64" >"$scratch/hjkl-lines"
has "$scratch/hjkl-lines" "arch=('x86_64' 'aarch64')"
has "$scratch/hjkl-lines" "license=('MIT' 'Apache-2.0')"
has "$scratch/hjkl-lines" "depends=('libxcb' 'glibc>=2.39')"
has "$scratch/hjkl-lines" $'    install -Dm755 "$srcdir/hjkl-extra" "$pkgdir/usr/bin/hjkl-extra"'
echo "ok: generated PKGBUILD with and without depends, optdepends, completions and man"

printf '%s\n' 'pkgver={VERSION}' "sha256sums_x86_64=('{SHA256_X86_64}')" \
  "sha256sums_aarch64=('{SHA256_AARCH64}')" $'x() { echo "${pkgver}" "$srcdir"; }' >"$scratch/t.in"
render_template "$scratch/t.in" 9.9.9 "x86_64=$sum_x86_64 aarch64=$sum_aarch64" >"$scratch/t.out"
has "$scratch/t.out" 'pkgver=9.9.9'
has "$scratch/t.out" "sha256sums_aarch64=('$sum_aarch64')"
check_ok "a filled template has no placeholder left, and shell variables are not placeholders" unfilled_placeholders "$scratch/t.out"
printf 'sha256sums_x86_64=(%s)\n' "'{SHA256_RISCV64}'" >"$scratch/bad.out"
check_no "an unknown placeholder is found" unfilled_placeholders "$scratch/bad.out"
# An x86_64-only release leaves a template's aarch64 placeholder unfilled.
render_template "$scratch/t.in" 9.9.9 "x86_64=$sum_x86_64" >"$scratch/t-x86.out"
check_no "an aarch64 placeholder is left when arches is x86_64 only" unfilled_placeholders "$scratch/t-x86.out"

# --- the release's .sha256 files, from a local server ---
port=$(python3 -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')
python3 -m http.server "$port" --bind 127.0.0.1 --directory "$fixtures/assets" >"$scratch/server.log" 2>&1 &
server_pid=$!
for _ in $(seq 50); do
  curl -fsS -o /dev/null "http://127.0.0.1:${port}/" 2>/dev/null && break
  sleep 0.1
done
curl -fsS -o /dev/null "http://127.0.0.1:${port}/" || fail "the local server did not start"

# --- the build's refusals, which stop before any container starts ---
mkdir "$scratch/cwd" "$scratch/bin" "$scratch/runner"
run_build() {
  : >"$scratch/outputs"
  (cd "$scratch/cwd" && env PATH="$scratch/bin:$PATH" RUNNER_TEMP="$scratch/runner" \
    INPUT_NAME=fixtool INPUT_WORKING_DIRECTORY="$crates/single" INPUT_TAG=v1.0.0 \
    INPUT_DESCRIPTION="The fixture" INPUT_LICENSE=MIT \
    INPUT_MAINTAINER="Fixture <fixture at kryptic dot sh>" INPUT_PKGREL=1 \
    INPUT_ASSET='{NAME}-v{VERSION}-{ARCH}-unknown-linux-gnu.tar.gz' INPUT_DRY_RUN=true \
    INPUT_ARCHES="x86_64 aarch64" \
    INPUT_IMAGE="$default_image" GITHUB_REPOSITORY=kryptic-sh/actions \
    AUR_BIN_TEST_BASE_URL="http://127.0.0.1:${port}" GITHUB_OUTPUT="$scratch/outputs" \
    "$@" bash "$action/build.sh") >"$out" 2>&1
}
expect_fail() {
  local what="$1" fragment="$2"
  shift 2
  if run_build "$@"; then fail "$what: expected failure"; fi
  grep -qF -- "$fragment" "$out" || fail "$what: failed, but without '${fragment}'"
  echo "ok: $what"
}
# A docker shim that records a start: a refusal must come before it.
cat >"$scratch/bin/docker" <<SHIM
#!/usr/bin/env bash
echo "\$*" >>"$scratch/docker-calls"
exit 1
SHIM
chmod +x "$scratch/bin/docker"

expect_fail "real run on a tag without v" "does not start with 'v'" INPUT_DRY_RUN=false INPUT_TAG=1.0.0
expect_fail "real run on a tag without v whose version matches" "does not start with 'v'" \
  INPUT_DRY_RUN=false INPUT_TAG=1.0.0 INPUT_VERSION=1.0.0
expect_fail "real run on an empty tag" "does not start with 'v'" INPUT_DRY_RUN=false INPUT_TAG=
expect_fail "version that is not the tag's" "is not the tag 'v1.0.0'" INPUT_DRY_RUN=false INPUT_VERSION=2.0.0
expect_fail "hyphenated tag" "is not a pkgver" INPUT_TAG=v1.0.0-rc1
expect_fail "dry run with no tag and no version" "set version" INPUT_TAG=main
expect_fail "missing template" "template '$scratch/nope.in' does not exist" INPUT_TEMPLATE="$scratch/nope.in"
expect_fail "bad dry-run flag" "dry-run must be 'true' or 'false'" INPUT_DRY_RUN=yes
expect_fail "bad completions flag" "completions must be 'true' or 'false'" INPUT_COMPLETIONS=1
expect_fail "bad man flag" "man must be 'true', 'false' or 'dir', got 'on'" INPUT_MAN=on
expect_fail "empty image" "image is empty" INPUT_IMAGE=
expect_fail "repository that is not owner/name" "is not owner/name" GITHUB_REPOSITORY=fixtool
expect_fail "name with a slash" "is not a package name" INPUT_NAME=a/b
expect_fail "asset without an architecture" "must be a file name with {VERSION} and {ARCH}" INPUT_ASSET='{NAME}-v{VERSION}.tar.gz'
expect_fail "pkgrel zero" "pkgrel '0' is not a positive integer" INPUT_PKGREL=0
# The bare fixture crate has no description, authors or license.
bare=("INPUT_WORKING_DIRECTORY=$crates/workspace" INPUT_PACKAGE=bare)
expect_fail "no description in the input or Cargo" \
  "description is not set: pass the description input, or add \`description\` to bare's Cargo.toml" \
  "${bare[@]}" INPUT_DESCRIPTION=
expect_fail "description with a dollar" "description" $'INPUT_DESCRIPTION=a $(b)'
expect_fail "no maintainer in the input or Cargo" \
  "maintainer is not set: pass the maintainer input, or add \`authors\` to bare's Cargo.toml" \
  "${bare[@]}" INPUT_MAINTAINER=
expect_fail "maintainer with a dollar" "maintainer has a quote" $'INPUT_MAINTAINER=a $(b)'
expect_fail "no license in the input or Cargo" \
  "license is not set: pass the license input, or add \`license\` to bare's Cargo.toml" \
  "${bare[@]}" INPUT_LICENSE=
expect_fail "a license file and no license" "has only \`license-file\`" \
  "INPUT_WORKING_DIRECTORY=$crates/workspace" INPUT_PACKAGE=license-file INPUT_LICENSE=
expect_fail "bad license" "is not an SPDX identifier" "INPUT_LICENSE=MIT'x"
expect_fail "a package that is not in the workspace" "package 'nope' is not a member of the workspace" \
  INPUT_PACKAGE=nope
expect_fail "a working directory that is not one" "working-directory '$scratch/nope' is not a directory" \
  INPUT_WORKING_DIRECTORY="$scratch/nope"
expect_fail "a real run whose Cargo version is not the tag's" \
  "fixtool's Cargo.toml has version '1.0.0', not the tag 'v2.0.0' without its 'v'" \
  INPUT_DRY_RUN=false INPUT_TAG=v2.0.0
# A dry run on another release warns and goes on, to the checksum v2.0.0 lacks.
expect_fail "a dry run whose Cargo version is not the tag's" \
  "::warning::fixtool's Cargo.toml has version '1.0.0', not the tag 'v2.0.0'" INPUT_TAG=v2.0.0
grep -qF "does not start with a SHA-256" "$out" || fail "the dry run stopped at the version, not the checksum"
expect_fail "binary with a slash" "not a valid binary name" INPUT_BINARIES=../x
expect_fail "bad dependency" "not a valid package name in depends" $'INPUT_DEPENDS=a$b'
expect_fail "completions without the named binary" "binaries does not install it" \
  INPUT_BINARIES=other INPUT_COMPLETIONS=true
expect_fail "man without the named binary" "binaries does not install it" INPUT_BINARIES=other INPUT_MAN=true
expect_fail "man pages from a directory without the named binary" "binaries does not install it" \
  INPUT_BINARIES=other INPUT_MAN=dir
expect_fail "a doc binary that is not installed" "completions and man run 'other' from the tarball" \
  INPUT_BINARIES=fixtool INPUT_MAN=true "INPUT_DOC_BINARIES=fixtool other"
expect_fail "a doc binary that is not installed, with nothing to run it for" "binaries does not install it" \
  INPUT_BINARIES=fixtool INPUT_DOC_BINARIES=other
expect_fail "a doc binary with a slash" "is not a valid binary name in doc-binaries" \
  INPUT_COMPLETIONS=true INPUT_DOC_BINARIES=../x
expect_fail "a doc binary listed twice" "doc-binaries lists 'fixtool' twice" \
  INPUT_COMPLETIONS=true "INPUT_DOC_BINARIES=fixtool fixtool"
expect_fail "optdepends with a quote" "optdepends entry" "INPUT_OPTDEPENDS=a: b'c"
expect_fail "a file that is not there" "is not a file" INPUT_FILES="$scratch/nope"
touch "$scratch/PKGBUILD" "$scratch/.SRCINFO"
expect_fail "a file that would replace the PKGBUILD" "would replace a generated file" INPUT_FILES="$scratch/PKGBUILD"
expect_fail "a file that would replace the .SRCINFO" "would replace a generated file" INPUT_FILES="$scratch/.SRCINFO"
expect_fail "two files with one name" "two files are named" \
  "INPUT_FILES=$fixtures/template/fixtool-bin.install $fixtures/template/fixtool-bin.install"
expect_fail "a LICENSE in files" "aur-bin now writes the AUR repository's LICENSE itself" \
  "INPUT_FILES=$fixtures/template/fixtool-bin.install $fixtures/template/LICENSE"
expect_fail "a test base URL that is not local" "must be an http://127.0.0.1 or http://localhost URL" \
  AUR_BIN_TEST_BASE_URL=https://example.com
expect_fail "a release with no x86_64 checksum" "could not download" INPUT_TAG=v9.9.9
expect_fail "a release with no aarch64 checksum" \
  "could not download http://127.0.0.1:${port}/fixtool-v5.0.0-aarch64-unknown-linux-gnu.tar.gz.sha256" INPUT_TAG=v5.0.0
expect_fail "no architecture" "arches '' must be x86_64 and/or aarch64" INPUT_ARCHES=
expect_fail "an unknown architecture" "must be x86_64 and/or aarch64" INPUT_ARCHES="x86_64 riscv64"
expect_fail "a template without a placeholder for a listed architecture" \
  "has no {SHA256_AARCH64}, but arches lists aarch64" \
  INPUT_TEMPLATE="$fixtures/template-x86_64/PKGBUILD-bin.in"
expect_fail "a template with a placeholder for an unlisted architecture" "unfilled placeholder" \
  INPUT_ARCHES=x86_64 INPUT_TEMPLATE="$fixtures/template/PKGBUILD-bin.in"
expect_fail "an empty checksum" "does not start with a SHA-256" INPUT_TAG=v2.0.0
expect_fail "an error page for a checksum" "does not start with a SHA-256" INPUT_TAG=v3.0.0
expect_fail "unfilled template placeholder" "unfilled placeholder" \
  INPUT_TEMPLATE="$fixtures/template-bad/PKGBUILD-bin.in"
# A template needs only the values it holds, and the maintainer for the
# LICENSE: the bare crate's missing description and license do not matter to
# one without their placeholders, and do to one with them.
expect_fail "a template with a description placeholder, and no description" "description is not set" \
  "${bare[@]}" INPUT_DESCRIPTION= INPUT_TEMPLATE="$fixtures/template-metadata/PKGBUILD-bin.in"
expect_fail "a template with no maintainer for its LICENSE" "maintainer is not set" \
  "${bare[@]}" INPUT_MAINTAINER= INPUT_TEMPLATE="$fixtures/template/PKGBUILD-bin.in"
[ ! -e "$scratch/docker-calls" ] || fail "a refusal still started a container: $(cat "$scratch/docker-calls")"
echo "ok: no refusal started a container"
# A container that succeeds and writes nothing is an error, not an empty file.
printf '#!/usr/bin/env bash\nexit 0\n' >"$scratch/bin/docker"
expect_fail "a container that wrote no .SRCINFO" "wrote no .SRCINFO"
# The template without the placeholders of the bare crate's missing values
# gets as far as the container.
expect_fail "a template without the missing values' placeholders" "wrote no .SRCINFO" \
  "${bare[@]}" INPUT_DESCRIPTION= INPUT_LICENSE= INPUT_TEMPLATE="$fixtures/template/PKGBUILD-bin.in"
# The metadata placeholders are filled from the same values a generated
# PKGBUILD uses: the inputs where given, Cargo's otherwise. The log shows the
# PKGBUILD the container would have read.
lines_of_log() { sed -n '/^::group::PKGBUILD$/,/^::endgroup::$/p' "$out"; }
expect_fail "a template's metadata placeholders, from Cargo" "wrote no .SRCINFO" \
  "INPUT_WORKING_DIRECTORY=$crates/workspace" INPUT_DESCRIPTION= INPUT_LICENSE= INPUT_MAINTAINER= \
  INPUT_TEMPLATE="$fixtures/template-metadata/PKGBUILD-bin.in"
lines_of_log >"$scratch/filled"
has_line() { grep -qxF -- "$2" "$1" || fail "$(basename "$1") lacks the line: $2"; }
has_line "$scratch/filled" '# Maintainer: Fixture Maintainer <maintainer@example.com>'
has_line "$scratch/filled" '_pkgname=fixtool'
has_line "$scratch/filled" 'pkgdesc="Fixture tool for the kryptic-sh actions, read from Cargo (binary release)"'
has_line "$scratch/filled" 'url="https://www.kryptic.sh/projects/fixtool/"'
has_line "$scratch/filled" "license=('MIT' 'Apache-2.0')"
echo "ok: a template's metadata placeholders hold Cargo's values"
expect_fail "a template's metadata placeholders, from the inputs" "wrote no .SRCINFO" \
  "INPUT_WORKING_DIRECTORY=$crates/workspace" "INPUT_DESCRIPTION=Given & kept / as is {MAINTAINER} {OTHER}" \
  INPUT_LICENSE=0BSD INPUT_URL=https://x.invalid/ INPUT_TEMPLATE="$fixtures/template-metadata/PKGBUILD-bin.in"
lines_of_log >"$scratch/filled"
has_line "$scratch/filled" '# Maintainer: Fixture <fixture at kryptic dot sh>'
has_line "$scratch/filled" 'pkgdesc="Given & kept / as is {MAINTAINER} {OTHER}"'
has_line "$scratch/filled" 'url="https://x.invalid/"'
has_line "$scratch/filled" "license=('0BSD')"
echo "ok: a template's metadata placeholders hold the inputs, as given"
# Architectures on separate lines are both used: the second one's checksum is
# fetched, which the build reaches before it starts the container.
expect_fail "arches on separate lines are all used" \
  "Downloading http://127.0.0.1:${port}/fixtool-v1.0.0-aarch64-unknown-linux-gnu.tar.gz.sha256" \
  INPUT_ARCHES=$'x86_64\naarch64'
rm "$scratch/bin/docker"
# The checksums were fetched the way the docs say: curl -fsSL, with the URL of
# the release directory the test hook names.
grep -qF "Downloading http://127.0.0.1:${port}/fixtool-v1.0.0-aarch64-unknown-linux-gnu.tar.gz.sha256" "$out" ||
  fail "no download of the aarch64 checksum was logged"
grep -qE '(^|[^-])curl [^|]*-fsSL' "$action/build.sh" || fail "build.sh does not download with curl -fsSL"
if grep -E '(^|[^-a-z])curl ' "$action/build.sh" | grep -vq -- '-fsSL'; then fail "build.sh has a curl without -fsSL"; fi

# --- the container: a real makepkg --printsrcinfo ---
# build_mode <generated|template|x86_64|template-x86_64|cargo>: render for the
# fixture, then check it.
build_mode() {
  local mode="$1" want_version=1.0.0
  case "$mode" in
    *x86_64) want_version=5.0.0 ;;
  esac
  rm -rf "$scratch/runner" && mkdir "$scratch/runner"
  if [ "$mode" = generated ]; then
    run_build INPUT_BINARIES="fixtool fixtool-extra" INPUT_COMPLETIONS=true INPUT_MAN=true \
      INPUT_LICENSE="MIT Apache-2.0" INPUT_DEPENDS=glibc INPUT_PKGREL=3 \
      INPUT_MAINTAINER="Fixture <fixture at kryptic dot sh>" \
      "INPUT_DESCRIPTION=The aur-bin action's fixture" \
      "INPUT_OPTDEPENDS=vulkan-driver: a Vulkan driver" || fail "${mode} build"
  elif [ "$mode" = template ]; then
    run_build INPUT_TEMPLATE="$fixtures/template/PKGBUILD-bin.in" INPUT_MAINTAINER= \
      "INPUT_FILES=$fixtures/template/fixtool-bin.install" || fail "${mode} build"
  elif [ "$mode" = cargo ]; then
    # No metadata input at all: everything from the workspace fixture crate.
    run_build "INPUT_WORKING_DIRECTORY=$crates/workspace" INPUT_DESCRIPTION= INPUT_LICENSE= \
      INPUT_MAINTAINER= || fail "${mode} build"
  elif [ "$mode" = x86_64 ]; then
    # Version 5.0.0 has no aarch64 checksum to download.
    run_build INPUT_TAG=v5.0.0 INPUT_ARCHES=x86_64 INPUT_MAINTAINER= || fail "${mode} build"
  else
    run_build INPUT_TAG=v5.0.0 INPUT_ARCHES=x86_64 INPUT_MAINTAINER= \
      INPUT_TEMPLATE="$fixtures/template-x86_64/PKGBUILD-bin.in" || fail "${mode} build"
  fi
  cp "$out" "$out.build"
  directory=$(sed -n 's/^directory=//p' "$scratch/outputs")
  [ "$directory" = "$scratch/runner/aur-bin-out/fixtool-bin" ] || fail "${mode}: directory output is '${directory}'"
  "$root/tests/aur-bin-verify.sh" "$mode" "$directory" >"$out" 2>&1 || fail "${mode}: rendered files"
  grep -qxF "pkgbuild=$directory/PKGBUILD" "$scratch/outputs" || fail "${mode}: pkgbuild output"
  grep -qxF "srcinfo=$directory/.SRCINFO" "$scratch/outputs" || fail "${mode}: srcinfo output"
  grep -qxF "pkgname=fixtool-bin" "$scratch/outputs" || fail "${mode}: pkgname output"
  grep -qxF "pkgver=$want_version" "$scratch/outputs" || fail "${mode}: pkgver output"
  echo "ok: ${mode} build, $(cat "$out")"
}
build_mode generated
build_mode template
build_mode x86_64
build_mode template-x86_64
grep -qF "::warning::fixtool's Cargo.toml has version '1.0.0', not the tag 'v5.0.0'" "$out.build" ||
  fail "the dry run of v5.0.0 did not warn that Cargo's version is 1.0.0"
build_mode cargo
# A real makepkg builds the package of the fixture's binaries, and compresses
# the pages itself. The tarball beside the PKGBUILD stands in for the download.
mkdir "$scratch/makepkg"
"$doc_fixtures/make-tarball.sh" "$scratch/makepkg/fixtool-v1.0.0-x86_64-unknown-linux-gnu.tar.gz"
render_docs_pkgbuild "$(sha256sum "$scratch/makepkg/fixtool-v1.0.0-x86_64-unknown-linux-gnu.tar.gz" | cut -d' ' -f1)" \
  "fixtool fixtool-extra" >"$scratch/makepkg/PKGBUILD"
docker run --rm -v "$scratch/makepkg:/in:ro" "$default_image" bash -euc '
  useradd -m builder
  cp -R /in /home/builder/pkg
  chown -R builder: /home/builder/pkg
  su builder -c "cd /home/builder/pkg && PKGDEST=/home/builder/pkg makepkg --nodeps" >&2
  bsdtar -tf /home/builder/pkg/fixtool-bin-1.0.0-1-x86_64.pkg.tar.*
' >"$scratch/makepkg.files" 2>"$out" || fail "makepkg did not build the generated PKGBUILD"
grep -E '^usr/share/man/.*[^/]$' "$scratch/makepkg.files" | LC_ALL=C sort >"$scratch/makepkg.pages" || true
printf '%s\n' man1/fixtool-extra.1.gz man1/fixtool-run.1.gz man1/fixtool.1.gz man5/fixtool.5.gz |
  sed 's|^|usr/share/man/|' | diff - "$scratch/makepkg.pages" >"$out" || fail "makepkg's package does not hold every page, compressed"
echo "ok: makepkg builds the generated PKGBUILD, with every page"

expect_fail "a template whose arch is not arches" "the PKGBUILD's arch is not x86_64" \
  INPUT_TAG=v5.0.0 INPUT_ARCHES=x86_64 INPUT_TEMPLATE="$fixtures/template-archmismatch/PKGBUILD-bin.in"
expect_fail "a template whose source names another file" \
  "the PKGBUILD's source_x86_64 does not download fixtool-v1.0.0-x86_64-unknown-linux-gnu.tar.gz" \
  INPUT_TEMPLATE="$fixtures/template-wrongsource/PKGBUILD-bin.in"
expect_fail "a split package" ".SRCINFO must name exactly one package" \
  INPUT_TEMPLATE="$fixtures/template-split/PKGBUILD-bin.in"
expect_fail "a template with pkgrel 0" "the PKGBUILD's pkgrel '0' is not a positive integer" \
  INPUT_TEMPLATE="$fixtures/template-badrel/PKGBUILD-bin.in"
expect_fail "a template for another package" "pkgname 'other-bin' is not 'fixtool-bin'" \
  INPUT_TEMPLATE="$fixtures/template-badname/PKGBUILD-bin.in"
expect_fail "a template with a hard-coded version" "the PKGBUILD's pkgver '0.0.1' is not the release's '1.0.0'" \
  INPUT_TEMPLATE="$fixtures/template-stale/PKGBUILD-bin.in"
expect_fail "a template with hard-coded checksums" "sha256sums_x86_64 is not the checksum" \
  INPUT_TEMPLATE="$fixtures/template-nosum/PKGBUILD-bin.in"

# --- the push, against a local bare repository ---
# A git shim records what the ssh command looked like while the key existed.
cat >"$scratch/bin/git" <<SHIM
#!/usr/bin/env bash
if [ "\${1:-}" = clone ]; then
  {
    echo "ssh-command: \$GIT_SSH_COMMAND"
    key=\$(sed -n "s/.* -i '\([^']*\)' .*/\1/p" <<<"\$GIT_SSH_COMMAND")
    known=\$(sed -n "s/.*UserKnownHostsFile='\([^']*\)'.*/\1/p" <<<"\$GIT_SSH_COMMAND")
    echo "key-mode: \$(stat -c %a "\$key")"
    echo "known-hosts-mode: \$(stat -c %a "\$known")"
    echo "known-hosts-same: \$(cmp -s "\$known" "$action/known_hosts" && echo yes || echo no)"
    echo "key-in-environment: \$(env | grep -c SECRETMARKER || true)"
    echo "key-file-has-marker: \$(grep -c SECRETMARKER "\$key" || true)"
  } >>"$scratch/git-calls"
fi
exec "$real_git" "\$@"
SHIM
chmod +x "$scratch/bin/git"
secret=$'-----BEGIN OPENSSH PRIVATE KEY-----\nSECRETMARKER\n-----END OPENSSH PRIVATE KEY-----'

output_of() { sed -n "s/^$1=//p" "$scratch/outputs" | tail -n 1; }
# run_push <env assignments...>: push.sh with what the last build wrote.
run_push() {
  : >"$scratch/push-outputs"
  (cd "$scratch/cwd" && env PATH="$scratch/bin:$PATH" RUNNER_TEMP="$scratch/runner" \
    INPUT_SSH_KEY="$secret" INPUT_DRY_RUN=false AUR_DIRECTORY="$(output_of directory)" \
    AUR_PKGNAME="$(output_of pkgname)" AUR_PKGVER="$(output_of pkgver)" \
    AUR_PKGREL="$(output_of pkgrel)" AUR_FILES="$(output_of files)" \
    GITHUB_OUTPUT="$scratch/push-outputs" "$@" bash "$action/push.sh") >"$out" 2>&1
}
expect_push_fail() {
  local what="$1" fragment="$2"
  shift 2
  if run_push "$@"; then fail "$what: expected failure"; fi
  grep -qF -- "$fragment" "$out" || fail "$what: failed, but without '${fragment}'"
  echo "ok: $what"
}
new_remote() {
  rm -rf "$scratch/aur.git" && "$real_git" init --bare --quiet -b master "$scratch/aur.git"
}
remote_log() { "$real_git" -C "$scratch/aur.git" log --format=%s master; }
remote_files() { "$real_git" -C "$scratch/aur.git" ls-tree -r --name-only master | tr '\n' ' '; }

# A real run of the build, as a tagged release: the generated PKGBUILD.
run_build INPUT_DRY_RUN=false INPUT_COMPLETIONS=true INPUT_MAN=true INPUT_PKGREL=1 || fail "real-run build"
new_remote
expect_push_fail "no key" "ssh-key is empty" INPUT_SSH_KEY= AUR_BIN_TEST_REMOTE="$scratch/aur.git"
expect_push_fail "a key that is not a key" "is not a private key" INPUT_SSH_KEY=hunter2 AUR_BIN_TEST_REMOTE="$scratch/aur.git"
expect_push_fail "a bad dry-run flag" "dry-run must be" INPUT_DRY_RUN=yes AUR_BIN_TEST_REMOTE="$scratch/aur.git"
expect_push_fail "a missing directory" "is not a directory" AUR_DIRECTORY="$scratch/nope" AUR_BIN_TEST_REMOTE="$scratch/aur.git"
expect_push_fail "a test remote that is not a local directory" "must be the absolute path of a directory" \
  AUR_BIN_TEST_REMOTE=ssh://aur@example.com/x.git
expect_push_fail "test checksums never reach the real AUR" "refusing to push to the AUR" \
  AUR_BIN_TEST_BASE_URL=http://127.0.0.1:1
! grep -qF SECRETMARKER "$out" || fail "a refusal printed the key"
[ ! -e "$scratch/git-calls" ] || fail "a refusal still ran git clone"
[ -z "$(remote_log 2>/dev/null)" ] || fail "a refusal pushed"
echo "ok: no push refusal reached git"

run_push INPUT_DRY_RUN=true AUR_BIN_TEST_REMOTE="$scratch/aur.git" || fail "dry-run push"
check_eq "a dry run pushes nothing" "$(remote_log 2>/dev/null || true)" ""
check_eq "a dry run says so" "$(cat "$scratch/push-outputs")" "pushed=false"
[ ! -e "$scratch/git-calls" ] || fail "a dry run still ran git clone"

run_push AUR_BIN_TEST_REMOTE="$scratch/aur.git" || fail "first push"
check_eq "the first push's commit message" "$(remote_log)" "fixtool-bin 1.0.0-1"
check_eq "the first push's files" "$(remote_files)" ".SRCINFO LICENSE PKGBUILD "
check_eq "the first push reports it" "$(cat "$scratch/push-outputs")" "pushed=true"
"$real_git" -C "$scratch/aur.git" show master:PKGBUILD | cmp - "$scratch/runner/aur-bin-out/fixtool-bin/PKGBUILD" ||
  fail "the pushed PKGBUILD is not the rendered one"
! grep -qF SECRETMARKER "$out" || fail "the push printed the key"
grep -qF -- '-o StrictHostKeyChecking=yes' "$scratch/git-calls" || fail "ssh is not told to check host keys"
grep -qF -- '-o IdentitiesOnly=yes' "$scratch/git-calls" || fail "ssh may offer other identities"
if grep '^ssh-command:' "$scratch/git-calls" | grep -qF '~'; then fail "the ssh command holds a ~"; fi
grep -qE "^ssh-command: ssh .* -i '/[^']+' .* -o UserKnownHostsFile='/[^']+'" "$scratch/git-calls" ||
  fail "the ssh command's paths are not absolute and quoted: $(cat "$scratch/git-calls")"
grep -qx 'key-mode: 600' "$scratch/git-calls" || fail "the key file is not mode 600"
grep -qx 'known-hosts-mode: 600' "$scratch/git-calls" || fail "known_hosts is not mode 600"
grep -qx 'known-hosts-same: yes' "$scratch/git-calls" || fail "known_hosts is not the pinned one"
grep -qx 'key-in-environment: 0' "$scratch/git-calls" || fail "the key was in git's environment"
grep -qx 'key-file-has-marker: 1' "$scratch/git-calls" || fail "the key was not written to its file"
echo "ok: the key is a mode 600 file, absent from the environment, and ssh pins the AUR host keys"
[ -z "$(find "$scratch/runner" -maxdepth 1 -name 'aur-bin-push.*')" ] || fail "the push left its key behind"
echo "ok: the push removed its key"

first=$("$real_git" -C "$scratch/aur.git" rev-parse master)
run_push AUR_BIN_TEST_REMOTE="$scratch/aur.git" || fail "second push"
check_eq "a repeat pushes nothing" "$("$real_git" -C "$scratch/aur.git" rev-parse master)" "$first"
check_eq "a repeat reports it" "$(cat "$scratch/push-outputs")" "pushed=false"
grep -qF 'Nothing to push' "$out" || fail "a repeat did not say there was nothing to push"

run_build INPUT_DRY_RUN=false INPUT_COMPLETIONS=true INPUT_MAN=true INPUT_PKGREL=2 || fail "pkgrel 2 build"
run_push AUR_BIN_TEST_REMOTE="$scratch/aur.git" || fail "third push"
check_eq "a changed release pushes a new commit" "$(remote_log | tr '\n' '|')" "fixtool-bin 1.0.0-2|fixtool-bin 1.0.0-1|"

# A template with its files.
new_remote
run_build INPUT_DRY_RUN=false INPUT_TEMPLATE="$fixtures/template/PKGBUILD-bin.in" \
  "INPUT_FILES=$fixtures/template/fixtool-bin.install" || fail "template real-run build"
run_push AUR_BIN_TEST_REMOTE="$scratch/aur.git" || fail "template push"
check_eq "a template's commit message uses its own pkgrel" "$(remote_log)" "fixtool-bin 1.0.0-2"
check_eq "a template's files" "$(remote_files)" ".SRCINFO LICENSE PKGBUILD fixtool-bin.install "

# The AUR repositories' .gitignore excludes everything but a short list, so a
# new file such as an install script needs `git add -f`: without it git refuses.
new_remote
seed="$scratch/seed"
"$real_git" clone --quiet "$scratch/aur.git" "$seed" 2>/dev/null
printf '*\n!.gitignore\n!PKGBUILD\n!.SRCINFO\n' >"$seed/.gitignore"
"$real_git" -C "$seed" add .gitignore
"$real_git" -C "$seed" -c user.name=t -c user.email=t@example.invalid commit --quiet -m seed
"$real_git" -C "$seed" push --quiet origin HEAD:master
mkdir "$scratch/manual"
printf 'pkgname=fixtool-bin\n' >"$scratch/manual/PKGBUILD"
printf 'pkgbase = fixtool-bin\n' >"$scratch/manual/.SRCINFO"
printf 'post_install() { :; }\n' >"$scratch/manual/fixtool-bin.install"
run_push AUR_BIN_TEST_REMOTE="$scratch/aur.git" AUR_DIRECTORY="$scratch/manual" AUR_FILES=fixtool-bin.install ||
  fail "push over an ignoring .gitignore"
check_eq "an ignored new file is still pushed" "$(remote_files)" ".SRCINFO .gitignore PKGBUILD fixtool-bin.install "

echo "all aur-bin tests passed"
