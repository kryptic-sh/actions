#!/usr/bin/env bash
# Tests alpine-apk: its helpers, its refusals, the metadata read from the
# fixture crates in tests/fixtures/crate-metadata, and a real build and install
# of a fixture tarball on two Alpine versions, the action's default image and
# the older one in tests/fixtures/alpine-apk/old-image (abuild 3.17), from a
# generated and from a template APKBUILD, and on the default image from one
# generated from Cargo alone. The upload runs against a `gh` shim.
# Needs docker, network (the container installs alpine-sdk), cargo and jq.
set -euo pipefail

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
action="$root/alpine-apk"
fixtures="$root/tests/fixtures/alpine-apk"
crates="$root/tests/fixtures/crate-metadata"
scratch=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/alpine-apk-test.XXXXXX")
trap 'rm -rf -- "$scratch"' EXIT
out="$scratch/out.log"

# The image the action ships with, and the older one the CI matrix also uses.
default_image=$(sed -n 's|^    default: \(mirror\.gcr\.io/library/alpine:[^ ]*@sha256:[0-9a-f]*\)$|\1|p' "$action/action.yml")
[ -n "$default_image" ] || { echo "FAIL: no default image in action.yml"; exit 1; }
old_image=$(cat "$fixtures/old-image")

fail() {
  echo "FAIL: $*"
  [ ! -f "$out" ] || cat "$out"
  exit 1
}

# shellcheck source=../alpine-apk/lib.sh
source "$action/lib.sh"
# shellcheck source=doc-binaries.sh
source "$root/tests/doc-binaries.sh"

# --- helpers ---
check_eq() {
  [ "$2" = "$3" ] || fail "$1: got '$2', want '$3'"
  echo "ok: $1"
}
# check_ok <what> <command...>: the command must succeed; check_no: must fail.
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

check_eq "version of a tag" "$(version_of_tag v1.2.3)" 1.2.3
check_no "a tag without v has no version" version_of_tag 1.2.3
check_no "an empty tag has no version" version_of_tag ""
check_no "a bare v has no version" version_of_tag v
check_ok "plain version" is_version 1.2.3
check_ok "version with a prerelease suffix" is_version 1.2.3_rc1
check_no "hyphenated version" is_version 1.2.3-rc1
check_no "version with a quote" is_version '1.2"3'
check_no "empty version" is_version ""
check_ok "package name" is_word tmxr
check_ok "name with a hyphen" is_word inbx-sync
check_no "name with a slash" is_word a/b
check_no "name with a space" is_word 'a b'
check_no "name with a quote" is_word 'a"b'
check_no "name with a dollar" is_word $'a$b'
check_ok "plain text" is_plain_text 'A tmux-style multiplexer: Linux, macOS (and Windows)'
check_no "text with a dollar" is_plain_text $'a $(rm) b'
check_no "text with a backtick" is_plain_text $'a `x` b'
check_no "text with a double quote" is_plain_text 'a "b'
check_no "text with a newline" is_plain_text $'a\nb'
check_no "text with a tab" is_plain_text $'a\tb'
check_no "text with a carriage return" is_plain_text $'a\rb'
check_no "empty text" is_plain_text ""
check_no "doc-binaries that the package installs" doc_binaries_problem "a b" "c b a"
check_eq "a doc binary the package does not install" "$(doc_binaries_problem "a b" "a bc")" \
  "completions and man run 'b' from the tarball (doc-binaries, by default the name), but binaries does not install it"
check_eq "a doc binary listed twice" "$(doc_binaries_problem "a b a" "a b")" "doc-binaries lists 'a' twice"
check_eq "a doc binary with a slash" "$(doc_binaries_problem ../a ../a)" "'../a' is not a valid binary name in doc-binaries"
check_eq "asset name" "$(asset_name tmxr 1.2.3)" tmxr-v1.2.3-x86_64-unknown-linux-musl.tar.gz

generated=$(render_generated tmxr 1.2.3 "A thing" https://x.invalid MIT "mxaddict <mxaddict@kryptic.sh>" "" "tmxr tmxr-sync" true true https://x.invalid/a.tar.gz abc123)
echo "$generated" >"$scratch/apkbuild"
has() { grep -qF -- "$1" "$scratch/apkbuild" || fail "generated APKBUILD lacks: $1"; }
lacks() { if grep -qF -- "$1" "$scratch/apkbuild"; then fail "generated APKBUILD has: $1"; fi; }
check_eq "maintainer header is the first line" "$(head -n 1 "$scratch/apkbuild")" '# Maintainer: mxaddict <mxaddict@kryptic.sh>'
has '# Maintainer: mxaddict <mxaddict@kryptic.sh>'
has 'pkgname=tmxr'
has 'pkgver=1.2.3'
has 'pkgdesc="A thing"'
has 'source="tmxr-v1.2.3-x86_64-unknown-linux-musl.tar.gz::https://x.invalid/a.tar.gz"'
has 'sha512sums="abc123  tmxr-v1.2.3-x86_64-unknown-linux-musl.tar.gz"'
has $'install -Dm755 "$srcdir/tmxr" "$pkgdir/usr/bin/tmxr"'
has $'install -Dm755 "$srcdir/tmxr-sync" "$pkgdir/usr/bin/tmxr-sync"'
has $'"$srcdir/tmxr" --completions zsh'
has $'"$srcdir/tmxr" --man'
has '/usr/share/man/man1/tmxr.1.gz'
lacks 'depends='
echo "ok: generated APKBUILD with completions and man"
plain=$(render_generated tmxr 1.2.3 "A thing" https://x.invalid MIT "mxaddict <mxaddict@kryptic.sh>" "libx liby" tmxr false false https://x.invalid/a.tar.gz abc123)
echo "$plain" >"$scratch/apkbuild"
has '# Maintainer: mxaddict <mxaddict@kryptic.sh>'
has 'depends="libx liby"'
lacks '--completions'
lacks '--man'
lacks 'tmxr-sync'
echo "ok: generated APKBUILD without completions, man or extra binaries"

cat >"$scratch/t.in" <<'T'
pkgver={VERSION}
sha512sums="{SHA512_X86_64}  x"
build() { echo "${pkgver}" "${PKGDEST}"; }
T
render_template "$scratch/t.in" 9.9.9 deadbeef >"$scratch/t.out"
grep -qF 'pkgver=9.9.9' "$scratch/t.out" || fail "template version not filled"
grep -qF 'sha512sums="deadbeef  x"' "$scratch/t.out" || fail "template sha512 not filled"
check_ok "a filled template has no placeholder left, and shell variables are not placeholders" unfilled_placeholders "$scratch/t.out"
printf 'sha512sums="{SHA512_ARM64}  x"\n' >"$scratch/bad.out"
check_no "an unknown placeholder is found" unfilled_placeholders "$scratch/bad.out"

# The generated APKBUILD installs the same files as tmxr's own template (a copy
# in the fixtures): the paths written under $pkgdir, with $pkgname resolved.
installed_paths() {
  grep -o "[\$]pkgdir/[^\"]*" "$1" | sed 's/[$]pkgname/tmxr/' | sort
}
render_generated tmxr 1.0.0 d https://x.invalid MIT "mxaddict <mxaddict@kryptic.sh>" "" tmxr true true https://x.invalid/a.tar.gz abc >"$scratch/tmxr-generated"
installed_paths "$fixtures/tmxr/APKBUILD.in" >"$scratch/paths-template"
installed_paths "$scratch/tmxr-generated" >"$scratch/paths-generated"
[ "$(wc -l <"$scratch/paths-template")" -gt 1 ] || fail "no installed paths found in tmxr's template"
diff "$scratch/paths-template" "$scratch/paths-generated" >"$out" || fail "tmxr: generated APKBUILD installs different files than the template"
echo "ok: tmxr's generated APKBUILD installs the files of its template"

# package() of what is generated, run by sh as abuild's ash does.
# render_docs_apkbuild <completions> <man> [<doc-binaries>]
render_docs_apkbuild() {
  render_generated fixtool 1.0.0 d https://x.invalid MIT "M <m@x.invalid>" "" "fixtool fixtool-extra" "$1" "$2" \
    https://x.invalid/a.tar.gz abc "${3:-}"
}
render_docs_apkbuild true dir "fixtool fixtool-extra" >"$scratch/docs-apkbuild"
check_doc_package sh "$scratch/docs-apkbuild" "$scratch/docs-run" .gz
render_docs_apkbuild true true "fixtool fixtool-extra" >"$scratch/docs-apkbuild"
check_silent_binary sh "$scratch/docs-apkbuild" "$scratch/docs-run" "--completions bash"
run_rendered_package sh "$scratch/docs-apkbuild" "$scratch/docs-run" >"$out" 2>&1 || fail "package() failed with man set to true"
check_eq "each binary's one man page" "$(files_under "$scratch/docs-run/pkg/usr/share/man" | tr '\n' ' ')" \
  "man1/fixtool-extra.1.gz man1/fixtool.1.gz "
render_docs_apkbuild false true >"$scratch/docs-apkbuild"
check_silent_binary sh "$scratch/docs-apkbuild" "$scratch/docs-run" --man
if grep -qF 'fixtool-extra" --' "$scratch/docs-apkbuild"; then fail "a binary that doc-binaries does not list is run"; fi
echo "ok: doc-binaries defaults to the name"

# --- the script's refusals, which stop before any container starts ---
# run_script <env assignments...>: build.sh in a scratch directory.
mkdir "$scratch/cwd" "$scratch/bin"
"$fixtures/make-tarball.sh" "$scratch/fixture.tar.gz"
run_script() {
  (cd "$scratch/cwd" && env PATH="$scratch/bin:$PATH" INPUT_NAME=fixtool \
    INPUT_WORKING_DIRECTORY="$crates/single" INPUT_TAG=v1.0.0 \
    INPUT_DESCRIPTION="fixture" INPUT_LICENSE=MIT \
    INPUT_MAINTAINER="mxaddict <mxaddict@kryptic.sh>" INPUT_IMAGE="$default_image" \
    GITHUB_REPOSITORY=o/fixtool GH_TOKEN=fake "$@" bash "$action/build.sh") >"$out" 2>&1
}
expect_fail() {
  local what="$1" fragment="$2"
  shift 2
  if run_script "$@"; then fail "$what: expected failure"; fi
  grep -qF -- "$fragment" "$out" || fail "$what: failed, but without '${fragment}'"
  echo "ok: $what"
}
# A gh shim that records its calls: a dry run must make none.
cat >"$scratch/bin/gh" <<SHIM
#!/usr/bin/env bash
echo "\$*" >>"$scratch/gh-calls"
SHIM
chmod +x "$scratch/bin/gh"
# A docker shim that records a start: a refusal must come before it.
cat >"$scratch/bin/docker" <<SHIM
#!/usr/bin/env bash
echo "\$*" >>"$scratch/docker-calls"
exit 1
SHIM
chmod +x "$scratch/bin/docker"
expect_fail "real run on a tag without v" "does not start with 'v'" INPUT_TAG=1.0.0
expect_fail "real run on a tag without v whose version matches" "does not start with 'v'" INPUT_TAG=1.0.0 INPUT_VERSION=1.0.0
expect_fail "real run on an empty tag" "does not start with 'v'" INPUT_TAG=
expect_fail "version that is not the tag's" "is not the tag 'v1.0.0'" INPUT_VERSION=2.0.0
expect_fail "hyphenated tag" "is not an apk version" INPUT_TAG=v1.0.0-rc1
expect_fail "dry run without a tarball" "dry-run needs tarball" INPUT_DRY_RUN=true
expect_fail "dry run with a missing tarball" "does not exist" INPUT_DRY_RUN=true INPUT_TARBALL="$scratch/nope.tar.gz"
expect_fail "dry run with no tag and no version" "set version" INPUT_DRY_RUN=true INPUT_TAG=main INPUT_TARBALL="$scratch/fixture.tar.gz"
expect_fail "missing template" "template '$scratch/nope.in' does not exist" INPUT_DRY_RUN=true INPUT_TARBALL="$scratch/fixture.tar.gz" INPUT_TEMPLATE="$scratch/nope.in"
expect_fail "bad dry-run flag" "dry-run must be 'true' or 'false'" INPUT_DRY_RUN=yes
expect_fail "bad completions flag" "completions must be 'true' or 'false'" INPUT_COMPLETIONS=1
expect_fail "bad man flag" "man must be 'true', 'false' or 'dir', got 'on'" INPUT_MAN=on
# The bare fixture crate has no description, authors or license.
bare=("INPUT_WORKING_DIRECTORY=$crates/workspace" INPUT_PACKAGE=bare)
expect_fail "no description in the input or Cargo" \
  "description is not set: pass the description input, or add \`description\` to bare's Cargo.toml" \
  "${bare[@]}" INPUT_DESCRIPTION=
expect_fail "description with a dollar" "description" $'INPUT_DESCRIPTION=a $(b)'
long=$(printf 'x%.0s' $(seq 129))
expect_fail "a description longer than abuild's" "description is 129 characters, more than Alpine's 128" \
  "INPUT_DESCRIPTION=$long"
expect_fail "no maintainer in the input or Cargo" \
  "maintainer is not set: pass the maintainer input, or add \`authors\` to bare's Cargo.toml" \
  "${bare[@]}" INPUT_MAINTAINER=
expect_fail "no license in the input or Cargo" \
  "license is not set: pass the license input, or add \`license\` to bare's Cargo.toml" \
  "${bare[@]}" INPUT_LICENSE=
expect_fail "a license file and no license" "has only \`license-file\`" \
  "INPUT_WORKING_DIRECTORY=$crates/workspace" INPUT_PACKAGE=license-file INPUT_LICENSE=
expect_fail "a package that is not in the workspace" "package 'nope' is not a member of the workspace" \
  INPUT_PACKAGE=nope
expect_fail "a real run whose Cargo version is not the tag's" \
  "fixtool's Cargo.toml has version '1.0.0', not the tag 'v2.0.0' without its 'v'" INPUT_TAG=v2.0.0
expect_fail "maintainer with a newline" "maintainer" $'INPUT_MAINTAINER=a\nb'
expect_fail "maintainer with a dollar" "maintainer" $'INPUT_MAINTAINER=a $(cmd)'
expect_fail "binary with a slash" "not a valid package or binary name" INPUT_BINARIES=../x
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
expect_fail "unfilled template placeholder" "unfilled placeholder" INPUT_DRY_RUN=true INPUT_TARBALL="$scratch/fixture.tar.gz" INPUT_TEMPLATE="$fixtures/template-bad/APKBUILD.in"
[ ! -e "$scratch/docker-calls" ] || fail "a refusal still started a container: $(cat "$scratch/docker-calls")"
echo "ok: no refusal started a container"
# A container that succeeds and builds nothing is an error, not one package.
printf '#!/usr/bin/env bash\nexit 0\n' >"$scratch/bin/docker"
dry=(INPUT_DRY_RUN=true INPUT_TARBALL="$scratch/fixture.tar.gz")
expect_fail "a build that produced no .apk" "expected one .apk from the build, found 0" "${dry[@]}"
# A dry run on another release warns and goes on.
expect_fail "a dry run whose Cargo version is not the tag's" \
  "::warning::fixtool's Cargo.toml has version '1.0.0', not the tag 'v2.0.0'" "${dry[@]}" INPUT_TAG=v2.0.0
grep -qF "found 0" "$out" || fail "the dry run stopped at the version"
# A template needs only the values it holds.
expect_fail "a template without the missing values' placeholders" "found 0" "${dry[@]}" \
  "${bare[@]}" INPUT_DESCRIPTION= INPUT_LICENSE= INPUT_MAINTAINER= INPUT_TEMPLATE="$fixtures/template/APKBUILD.in"
expect_fail "a template with a description placeholder, and no description" "description is not set" \
  "${dry[@]}" "${bare[@]}" INPUT_DESCRIPTION= INPUT_TEMPLATE="$fixtures/template-metadata/APKBUILD.in"
# A list on several lines is a list: the named binary is found in it.
expect_fail "binaries on several lines" "found 0" "${dry[@]}" $'INPUT_BINARIES=fixtool-extra\nfixtool\n' \
  $'INPUT_DOC_BINARIES=fixtool\nfixtool-extra\n' INPUT_MAN=true
# The metadata placeholders, and the generated APKBUILD, hold the inputs where
# given and Cargo's values otherwise. The log shows the APKBUILD the container
# would have read.
apkbuild_of_log() { sed -n '/^::group::APKBUILD$/,/^::endgroup::$/p' "$out"; }
has_line() { grep -qxF -- "$2" "$1" || fail "$(basename "$1") lacks the line: $2"; }
from_cargo=("INPUT_WORKING_DIRECTORY=$crates/workspace" INPUT_DESCRIPTION= INPUT_LICENSE= INPUT_MAINTAINER=)
for source in template generated; do
  template=()
  [ "$source" = generated ] || template=(INPUT_TEMPLATE="$fixtures/template-metadata/APKBUILD.in")
  expect_fail "a ${source} APKBUILD's metadata, from Cargo" "found 0" "${dry[@]}" "${from_cargo[@]}" "${template[@]}"
  apkbuild_of_log >"$scratch/filled"
  has_line "$scratch/filled" '# Maintainer: Fixture Maintainer <maintainer@example.com>'
  has_line "$scratch/filled" 'pkgname=fixtool'
  has_line "$scratch/filled" 'pkgdesc="Fixture tool for the kryptic-sh actions, read from Cargo"'
  has_line "$scratch/filled" 'url="https://www.kryptic.sh/projects/fixtool/"'
  has_line "$scratch/filled" 'license="MIT OR Apache-2.0"'
  if [ "$source" = generated ]; then
    has_line "$scratch/filled" 'depends="tzdata"'
    has_line "$scratch/filled" $'\tinstall -Dm755 "$srcdir/fixtool-extra" "$pkgdir/usr/bin/fixtool-extra"'
    has_line "$scratch/filled" $'\t"$srcdir/fixtool" --completions zsh >"$srcdir/completions.zsh"'
    has_line "$scratch/filled" $'\t"$srcdir/fixtool-extra" --completions zsh >"$srcdir/fixtool-extra.completions.zsh"'
    has_line "$scratch/filled" $'\t_install_man_pages fixtool'
    has_line "$scratch/filled" $'\t_install_man_pages fixtool-extra'
  fi
  echo "ok: a ${source} APKBUILD holds Cargo's values"
  expect_fail "a ${source} APKBUILD's metadata, from the inputs" "found 0" "${dry[@]}" \
    "INPUT_WORKING_DIRECTORY=$crates/workspace" "INPUT_DESCRIPTION=Given & kept / as is {MAINTAINER} {OTHER}" \
    "INPUT_LICENSE=MIT AND Apache-2.0" INPUT_URL=https://x.invalid/ "${template[@]}"
  apkbuild_of_log >"$scratch/filled"
  has_line "$scratch/filled" '# Maintainer: mxaddict <mxaddict@kryptic.sh>'
  has_line "$scratch/filled" 'pkgdesc="Given & kept / as is {MAINTAINER} {OTHER}"'
  has_line "$scratch/filled" 'url="https://x.invalid/"'
  has_line "$scratch/filled" 'license="MIT AND Apache-2.0"'
  echo "ok: a ${source} APKBUILD holds the inputs, as given"
done
rm "$scratch/bin/docker"

# --- real builds ---
# build_mode <image> <generated|template|cargo>: dry run, then install and
# check.
build_mode() {
  local image="$1" mode="$2" want
  rm -rf "$scratch/cwd" && mkdir "$scratch/cwd"
  if [ "$mode" = cargo ]; then
    # No metadata input at all: everything from the workspace fixture crate.
    run_script INPUT_DRY_RUN=true INPUT_TARBALL="$scratch/fixture.tar.gz" INPUT_IMAGE="$image" \
      "${from_cargo[@]}" GITHUB_OUTPUT="$scratch/outputs" || fail "${mode} build on ${image}"
  elif [ "$mode" = generated ]; then
    run_script INPUT_DRY_RUN=true INPUT_TARBALL="$scratch/fixture.tar.gz" INPUT_IMAGE="$image" \
      INPUT_BINARIES="fixtool fixtool-extra" INPUT_COMPLETIONS=true INPUT_MAN=true \
      INPUT_DEPENDS=tzdata GITHUB_OUTPUT="$scratch/outputs" || fail "${mode} build on ${image}"
  else
    run_script INPUT_DRY_RUN=true INPUT_TARBALL="$scratch/fixture.tar.gz" INPUT_IMAGE="$image" \
      INPUT_TEMPLATE="$fixtures/template/APKBUILD.in" GITHUB_OUTPUT="$scratch/outputs" ||
      fail "${mode} build on ${image}"
  fi
  want=$scratch/cwd/fixtool-1.0.0-r0.apk
  [ -f "$want" ] || fail "${mode} on ${image}: no $want"
  [ -f "$want.sha256" ] || fail "${mode} on ${image}: no .sha256"
  (cd "$scratch/cwd" && sha256sum -c "fixtool-1.0.0-r0.apk.sha256" >/dev/null) || fail "${mode}: checksum file does not match"
  grep -qxF "apk=$want" "$scratch/outputs" || fail "${mode}: apk output"
  grep -qxF "sha256=$(sha256sum "$want" | cut -d' ' -f1)" "$scratch/outputs" || fail "${mode}: sha256 output"
  grep -qxF "image=$image" "$scratch/outputs" || fail "${mode}: image output"
  "$root/tests/alpine-apk-verify.sh" "$image" "$want" "$mode" >"$out" 2>&1 || fail "${mode} on ${image}: install check"
  echo "ok: ${mode} build, $(grep -o 'installed and checked.*' "$out")"
  rm -f "$scratch/outputs"
}
for image in "$default_image" "$old_image"; do
  for mode in generated template; do
    build_mode "$image" "$mode"
  done
done
build_mode "$default_image" cargo
# abuild fails the build when a binary writes nothing, or no man page.
# broken_build <image> <what> <fragment> <fixtool> <input>...
broken_build() {
  local image="$1" what="$2" fragment="$3"
  rm -rf "$scratch/cwd" "$scratch/broken" && mkdir "$scratch/cwd"
  doc_release "$scratch/broken" "$4"
  tar -C "$scratch/broken" -czf "$scratch/broken.tar.gz" fixtool fixtool-extra LICENSE README.md
  shift 4
  expect_fail "$what" "$fragment" INPUT_DRY_RUN=true INPUT_TARBALL="$scratch/broken.tar.gz" INPUT_IMAGE="$image" \
    INPUT_BINARIES="fixtool fixtool-extra" "$@"
}
broken_build "$default_image" "abuild with empty completions" "fixtool: --completions bash produced no output" \
  "$silent_fixtool" INPUT_COMPLETIONS=true
broken_build "$default_image" "abuild with an empty man page" "fixtool: --man produced no output" \
  "$silent_fixtool" INPUT_MAN=true
for image in "$default_image" "$old_image"; do
  broken_build "$image" "abuild with no man page in the directory" "fixtool: --man-dir wrote no fixtool.1" \
    "$silent_fixtool" INPUT_MAN=dir
done
broken_build "$default_image" "abuild with a file that is not a page" \
  "fixtool: --man-dir wrote 'README', which is not a man page" \
  "$(broken_fixtool 'echo x >fixtool.1; echo x >README')" INPUT_MAN=dir
# A dry run uploads nothing and never reaches the network for the asset.
[ ! -e "$scratch/gh-calls" ] || fail "a dry run called gh"

# --- a real run: curl and gh replaced by shims ---
cat >"$scratch/bin/curl" <<SHIM
#!/usr/bin/env bash
echo "\$*" >>"$scratch/curl-calls"
# The last two arguments are -o's target and the URL; serve the fixture.
for arg in "\$@"; do last_url=\$arg; done
case "\$last_url" in
  https://github.com/o/fixtool/releases/download/v1.0.0/fixtool-v1.0.0-x86_64-unknown-linux-musl.tar.gz) ;;
  *) echo "unexpected URL \$last_url" >&2; exit 22 ;;
esac
while [ \$# -gt 0 ]; do
  [ "\$1" = -o ] && cp "$scratch/fixture.tar.gz" "\$2"
  shift
done
SHIM
chmod +x "$scratch/bin/curl"
rm -rf "$scratch/cwd" && mkdir "$scratch/cwd"
run_script INPUT_BINARIES="fixtool fixtool-extra" INPUT_COMPLETIONS=true INPUT_MAN=true \
  INPUT_DEPENDS=tzdata || fail "real run"
grep -qF -- '-fsSL' "$scratch/curl-calls" || fail "the download is not curl -fsSL"
check_eq "real run uploads the apk and its checksum" "$(cat "$scratch/gh-calls")" \
  "release upload v1.0.0 fixtool-1.0.0-r0.apk fixtool-1.0.0-r0.apk.sha256 --repo o/fixtool --clobber"
"$root/tests/alpine-apk-verify.sh" "$default_image" "$scratch/cwd/fixtool-1.0.0-r0.apk" generated >"$out" 2>&1 || fail "real run's package"

# A failed download stops the run before a container starts or anything is uploaded.
rm -f "$scratch/gh-calls"
cat >"$scratch/bin/curl" <<'SHIM'
#!/usr/bin/env bash
exit 22
SHIM
rm -rf "$scratch/cwd" && mkdir "$scratch/cwd"
expect_fail "a failed download" "could not download" INPUT_BINARIES=fixtool
[ ! -e "$scratch/gh-calls" ] || fail "uploaded after a failed download"

echo "all alpine-apk tests passed"
