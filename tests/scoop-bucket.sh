#!/usr/bin/env bash
# Tests scoop-bucket: its helpers, the generated manifest against tmxr's, gatr's
# and lyr's own templates, every refusal, the metadata read from the fixture
# crates in tests/fixtures/crate-metadata, real runs of the build on generated
# and template manifests for one architecture and for both and on one generated
# from Cargo alone, and the push against a local bare repository standing in
# for the bucket. The release's .sha256 files come from a local server.
# Needs python3, curl, git, jq and cargo.
set -euo pipefail

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
action="$root/scoop-bucket"
fixtures="$root/tests/fixtures/scoop-bucket"
crates="$root/tests/fixtures/crate-metadata"
scratch=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/scoop-bucket-test.XXXXXX")
server_pid=""
cleanup() {
  if [ -n "$server_pid" ]; then
    kill "$server_pid" 2>/dev/null || true
  fi
  rm -rf -- "$scratch"
}
trap cleanup EXIT
out="$scratch/out.log"
real_git=$(command -v git)

fail() {
  echo "FAIL: $*"
  [ ! -f "$out" ] || cat "$out"
  exit 1
}

# shellcheck source=../scoop-bucket/lib.sh
source "$action/lib.sh"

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

check_eq "version of a tag" "$(version_of_tag v1.2.3)" 1.2.3
check_no "a tag without v has no version" version_of_tag 1.2.3
check_ok "plain version" is_release_version 1.2.3
check_ok "version with a plus and an underscore" is_release_version 1.2.3_rc1+git
check_no "hyphenated version" is_release_version 1.2.3-rc1
check_no "version with a quote" is_release_version '1.2"3'
check_no "empty version" is_release_version ""
check_ok "manifest text with a quote, a dollar and a brace" is_manifest_text "a \"b\" \$PROFILE {c}"
check_no "manifest text with a newline" is_manifest_text $'a\nb'
check_no "manifest text with a tab" is_manifest_text $'a\tb'
check_no "empty manifest text" is_manifest_text ""
messy=$'\n  MIT \t Apache-2.0\r\n'
normalize_lists messy
check_eq "a list loses its blank lines, repeats and ends" "[$messy]" "[MIT Apache-2.0]"
blank=$' \n'
normalize_lists blank
check_eq "a blank list is empty" "[$blank]" "[]"
check_ok "a plain dependency" is_dependency git
check_ok "a dependency in a bucket" is_dependency nerd-fonts/Hack-NF-Propo
check_no "a dependency with two slashes" is_dependency a/b/c
check_no "a dependency with an empty bucket" is_dependency /b
check_no "a dependency with a space" is_dependency "a b"
check_no "a dependency with a quote" is_dependency 'a"b'
check_ok "licence identifier" is_license_id Apache-2.0
check_no "licence with a quote" is_license_id "MIT'"
check_ok "default asset pattern" is_asset_pattern '{NAME}-v{VERSION}-{TARGET}.zip'
check_ok "asset pattern without a name" is_asset_pattern 'buffr-{VERSION}-{TARGET}.zip'
check_no "asset pattern without a target" is_asset_pattern '{NAME}-v{VERSION}.zip'
check_no "asset pattern with an architecture and no target" is_asset_pattern '{NAME}-v{VERSION}-{ARCH}.zip'
check_no "asset pattern without a version" is_asset_pattern '{NAME}-{TARGET}.zip'
check_no "asset pattern with a slash" is_asset_pattern '../{NAME}-{VERSION}-{TARGET}'
check_eq "asset name" "$(expand_asset '{NAME}-v{VERSION}-{TARGET}.zip' tmxr 1.2.3 x86_64-pc-windows-msvc)" tmxr-v1.2.3-x86_64-pc-windows-msvc.zip
check_ok "the x86_64 target" is_target_list x86_64-pc-windows-msvc
check_ok "both targets" is_target_list "aarch64-pc-windows-msvc x86_64-pc-windows-msvc"
check_no "no target" is_target_list ""
check_no "a macOS target" is_target_list "aarch64-apple-darwin"
check_no "an unknown Windows target" is_target_list "i686-pc-windows-msvc"
check_no "a repeated target" is_target_list "x86_64-pc-windows-msvc x86_64-pc-windows-msvc"
check_eq "architecture of x86_64" "$(target_arch x86_64-pc-windows-msvc)" 64bit
check_eq "architecture of aarch64" "$(target_arch aarch64-pc-windows-msvc)" arm64
check_no "no architecture for a macOS target" target_arch x86_64-apple-darwin
check_eq "placeholder of x86_64" "$(placeholder_of x86_64-pc-windows-msvc)" SHA256_X86_64_WINDOWS
check_eq "placeholder of aarch64" "$(placeholder_of aarch64-pc-windows-msvc)" SHA256_AARCH64_WINDOWS
check_eq "release url" "$(release_url kryptic-sh/tmxr 1.2.3 tmxr.zip)" https://github.com/kryptic-sh/tmxr/releases/download/v1.2.3/tmxr.zip
check_eq "checksum for a target" "$(checksum_for aarch64-pc-windows-msvc 'x86_64-pc-windows-msvc=aa aarch64-pc-windows-msvc=bb')" bb
check_no "no checksum for a missing target" checksum_for aarch64-pc-windows-msvc 'x86_64-pc-windows-msvc=aa'

sum=$(printf 'x' | sha256sum | cut -d' ' -f1)
printf '%s  some-file.zip\n' "$sum" >"$scratch/good.sha256"
check_eq "checksum of a .sha256 file" "$(checksum_of_file "$scratch/good.sha256")" "$sum"
: >"$scratch/empty.sha256"
check_no "an empty .sha256 file has no checksum" checksum_of_file "$scratch/empty.sha256"
printf '<html>Not Found</html>\n' >"$scratch/html.sha256"
check_no "an error page has no checksum" checksum_of_file "$scratch/html.sha256"

sum_x86_64=1111111111111111111111111111111111111111111111111111111111111111
sum_aarch64=2222222222222222222222222222222222222222222222222222222222222222
x_target=x86_64-pc-windows-msvc
a_target=aarch64-pc-windows-msvc
x_sums="$x_target=$sum_x86_64"
both_sums="$x_target=$sum_x86_64 $a_target=$sum_aarch64"
pattern='{NAME}-v{VERSION}-{TARGET}.zip'

# What the manifest must say for each target, in the manifest's order, whatever
# the order of targets.
check_eq "arch rows in a fixed order" "$(arch_rows kryptic-sh/tmxr tmxr 1.2.3 "$pattern" "$a_target $x_target" "$both_sums")" \
  "64bit tmxr-v1.2.3-x86_64-pc-windows-msvc.zip https://github.com/kryptic-sh/tmxr/releases/download/v1.2.3/tmxr-v1.2.3-x86_64-pc-windows-msvc.zip $sum_x86_64 https://github.com/kryptic-sh/tmxr/releases/download/v\$version/tmxr-v\$version-x86_64-pc-windows-msvc.zip
arm64 tmxr-v1.2.3-aarch64-pc-windows-msvc.zip https://github.com/kryptic-sh/tmxr/releases/download/v1.2.3/tmxr-v1.2.3-aarch64-pc-windows-msvc.zip $sum_aarch64 https://github.com/kryptic-sh/tmxr/releases/download/v\$version/tmxr-v\$version-aarch64-pc-windows-msvc.zip"

# --- the generated manifest against the repos' own templates ---
# Compared semantically (jq -S sorts the keys): the templates and the generated
# manifest differ in key order and layout, and must not in content.
same_manifest() {
  local what="$1" generated="$2" templated="$3"
  jq -S . "$generated" >"$scratch/generated.json"
  jq -S . "$templated" >"$scratch/templated.json"
  [ "$(wc -l <"$scratch/templated.json")" -gt 15 ] || fail "${what}: no content found in the template"
  diff "$scratch/templated.json" "$scratch/generated.json" >"$out" ||
    fail "${what}: the generated manifest differs from the template's"
  echo "ok: ${what}"
}
tmxr_notes="Enable PowerShell completions: add 'tmxr --completions powershell | Out-String | Invoke-Expression' to your \$PROFILE."
tmxr_desc='A tmux-style terminal multiplexer for Linux, macOS and Windows'
render_generated tmxr 1.2.3 "$tmxr_desc" https://github.com/kryptic-sh/tmxr MIT tmxr "" "$tmxr_notes" \
  kryptic-sh/tmxr "$pattern" "$x_target" "$x_sums" >"$scratch/tmxr-generated"
render_template "$fixtures/tmxr/tmxr.json.in" 1.2.3 "$x_sums" >"$scratch/tmxr-template"
same_manifest "tmxr's generated manifest is its template, filled" "$scratch/tmxr-generated" "$scratch/tmxr-template"
# The comparison must be able to fail: leaving the notes out has to show,
render_generated tmxr 1.2.3 "$tmxr_desc" https://github.com/kryptic-sh/tmxr MIT tmxr "" "" \
  kryptic-sh/tmxr "$pattern" "$x_target" "$x_sums" >"$scratch/tmxr-no-notes"
check_no "the comparison notices missing notes" diff <(jq -S . "$scratch/tmxr-template") <(jq -S . "$scratch/tmxr-no-notes")
# and so must a wrong checksum,
render_generated tmxr 1.2.3 "$tmxr_desc" https://github.com/kryptic-sh/tmxr MIT tmxr "" "$tmxr_notes" \
  kryptic-sh/tmxr "$pattern" "$x_target" "$x_target=$sum_aarch64" >"$scratch/tmxr-wrong-sum"
check_no "the comparison notices a wrong checksum" diff <(jq -S . "$scratch/tmxr-template") <(jq -S . "$scratch/tmxr-wrong-sum")
# and a template that differs in what it installs.
sed 's/"bin": "tmxr.exe"/"bin": "other.exe"/' "$scratch/tmxr-template" >"$scratch/tmxr-other-bin"
check_no "the comparison notices another binary" diff <(jq -S . "$scratch/tmxr-other-bin") <(jq -S . "$scratch/tmxr-generated")

# gatr ships both architectures; lyr depends on a font from another bucket.
gatr_notes="Enable PowerShell completions: add 'gatr --completions powershell | Out-String | Invoke-Expression' to your \$PROFILE."
render_generated gatr 0.9.0 'Machine-wide readers/writer lock between heavy agent work and performance measurements' \
  https://github.com/kryptic-sh/gatr MIT gatr "" "$gatr_notes" kryptic-sh/gatr "$pattern" "$x_target $a_target" "$both_sums" >"$scratch/gatr-generated"
render_template "$fixtures/gatr/gatr.json.in" 0.9.0 "$both_sums" >"$scratch/gatr-template"
same_manifest "gatr's generated manifest (both architectures) is its template, filled" "$scratch/gatr-generated" "$scratch/gatr-template"
render_generated gatr 0.9.0 'Machine-wide readers/writer lock between heavy agent work and performance measurements' \
  https://github.com/kryptic-sh/gatr MIT gatr "" "$gatr_notes" kryptic-sh/gatr "$pattern" "$x_target $a_target" \
  "$x_target=$sum_aarch64 $a_target=$sum_x86_64" >"$scratch/gatr-swapped"
check_no "the comparison notices swapped architectures' checksums" diff <(jq -S . "$scratch/gatr-template") <(jq -S . "$scratch/gatr-swapped")
render_generated lyr 0.9.0 'A desktop status bar for Wayland, Windows and macOS' https://github.com/kryptic-sh/lyr MIT lyr \
  nerd-fonts/Hack-NF-Propo "" kryptic-sh/lyr "$pattern" "$x_target" "$x_sums" >"$scratch/lyr-generated"
render_template "$fixtures/lyr/lyr.json.in" 0.9.0 "$x_sums" >"$scratch/lyr-template"
same_manifest "lyr's generated manifest (depends) is its template, filled" "$scratch/lyr-generated" "$scratch/lyr-template"
render_generated lyr 0.9.0 'A desktop status bar for Wayland, Windows and macOS' https://github.com/kryptic-sh/lyr MIT lyr \
  "" "" kryptic-sh/lyr "$pattern" "$x_target" "$x_sums" >"$scratch/lyr-no-depends"
check_no "the comparison notices a missing dependency" diff <(jq -S . "$scratch/lyr-template") <(jq -S . "$scratch/lyr-no-depends")

# The shapes of the generated fields, from literals.
check_eq "tmxr: one binary is a string" "$(jq -c '.bin' "$scratch/tmxr-generated")" '"tmxr.exe"'
check_eq "tmxr: no depends" "$(jq -c 'has("depends")' "$scratch/tmxr-generated")" false
check_eq "lyr: one dependency is a string" "$(jq -c '.depends' "$scratch/lyr-generated")" '"nerd-fonts/Hack-NF-Propo"'
check_eq "lyr: no notes" "$(jq -c 'has("notes")' "$scratch/lyr-generated")" false
check_eq "gatr: the architectures are 64bit, then arm64" "$(jq -c '.architecture | keys_unsorted' "$scratch/gatr-generated")" '["64bit","arm64"]'
render_generated hjkl 0.9.0 'An editor' https://hjkl.kryptic.sh/ 'MIT Apache-2.0' "hjkl hjkl-extra" "git 7zip" "" \
  kryptic-sh/hjkl "$pattern" "$a_target $x_target" "$both_sums" >"$scratch/hjkl-generated"
check_eq "several licenses are joined with a bar" "$(jq -c '.license' "$scratch/hjkl-generated")" '"MIT|Apache-2.0"'
check_eq "several binaries are an array of .exe" "$(jq -c '.bin' "$scratch/hjkl-generated")" '["hjkl.exe","hjkl-extra.exe"]'
check_eq "an empty word is not a binary" "$(render_generated hjkl 0.9.0 x https://x.invalid MIT 'hjkl  extra ' ' git ' "" kryptic-sh/hjkl "$pattern" "$x_target" "$x_sums" | jq -c '[.bin, .depends]')" '[["hjkl.exe","extra.exe"],"git"]'
check_eq "several dependencies are an array" "$(jq -c '.depends' "$scratch/hjkl-generated")" '["git","7zip"]'
check_eq "the homepage is its own" "$(jq -c '.homepage' "$scratch/hjkl-generated")" '"https://hjkl.kryptic.sh/"'
check_eq "checkver follows the repository, not the homepage" "$(jq -c '.checkver' "$scratch/hjkl-generated")" '{"github":"https://github.com/kryptic-sh/hjkl"}'
check_eq "targets in any order give the fixed architecture order" "$(jq -c '.architecture | keys_unsorted' "$scratch/hjkl-generated")" '["64bit","arm64"]'
quoted_description="An \"editor\" for \$HOME"
quoted_notes='a\b "c" {d}'
render_generated hjkl 0.9.0 "$quoted_description" https://hjkl.kryptic.sh/ MIT hjkl "" "$quoted_notes" \
  kryptic-sh/hjkl "$pattern" "$x_target" "$x_sums" >"$scratch/hjkl-escaped"
check_eq "quotes, a dollar and a backslash survive in the description" "$(jq -r '.description' "$scratch/hjkl-escaped")" "$quoted_description"
check_eq "quotes, a backslash and braces survive in the notes" "$(jq -r '.notes' "$scratch/hjkl-escaped")" "$quoted_notes"
echo "ok: generated manifests for both architectures, several licenses, binaries and dependencies"

printf '%s\n' "{\"version\": \"{VERSION}\", \"a\": \"{SHA256_X86_64_WINDOWS}\", \"b\": \"{SHA256_AARCH64_WINDOWS}\", \"c\": \"\$version\"}" >"$scratch/t.in"
render_template "$scratch/t.in" 9.9.9 "$both_sums" >"$scratch/t.out"
check_eq "a template is filled" "$(jq -c . "$scratch/t.out")" "{\"version\":\"9.9.9\",\"a\":\"$sum_x86_64\",\"b\":\"$sum_aarch64\",\"c\":\"\$version\"}"
check_ok "a filled template has no placeholder left, and Scoop's \$version is not a placeholder" unfilled_placeholders "$scratch/t.out"
printf '{"a": "%s"}\n' '{SHA256_RISCV64_WINDOWS}' >"$scratch/bad.out"
check_no "an unknown placeholder is found" unfilled_placeholders "$scratch/bad.out"
# The arm64 placeholder is left unfilled when the targets are the x86_64 one.
render_template "$scratch/t.in" 9.9.9 "$x_sums" >"$scratch/arm.out"
check_no "an arm64 placeholder is left when targets is the x86_64 one" unfilled_placeholders "$scratch/arm.out"

# --- the release's .sha256 files, from a local server ---
port=$(python3 -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')
python3 -m http.server "$port" --bind 127.0.0.1 --directory "$fixtures/assets" >"$scratch/server.log" 2>&1 &
server_pid=$!
for _ in $(seq 50); do
  curl -fsS -o /dev/null "http://127.0.0.1:${port}/" 2>/dev/null && break
  sleep 0.1
done
curl -fsS -o /dev/null "http://127.0.0.1:${port}/" || fail "the local server did not start"

# --- the build's refusals ---
mkdir "$scratch/cwd" "$scratch/runner"
fixture_notes="Enable PowerShell completions: add 'fixtool --completions powershell | Out-String | Invoke-Expression' to your \$PROFILE."
generated_inputs=(INPUT_BINARIES="fixtool fixtool-extra" INPUT_DEPENDS=nerd-fonts/Hack-NF "INPUT_NOTES=$fixture_notes")

run_build() {
  : >"$scratch/outputs"
  (cd "$scratch/cwd" && env RUNNER_TEMP="$scratch/runner" \
    INPUT_NAME=fixtool INPUT_WORKING_DIRECTORY="$crates/single" INPUT_TAG=v1.0.0 \
    INPUT_DESCRIPTION="Fixture tool for the scoop-bucket action" \
    INPUT_LICENSE=MIT INPUT_ASSET='{NAME}-v{VERSION}-{TARGET}.zip' INPUT_DRY_RUN=true \
    INPUT_TARGETS="$x_target" GITHUB_REPOSITORY=kryptic-sh/actions \
    SCOOP_BUCKET_TEST_BASE_URL="http://127.0.0.1:${port}" \
    GITHUB_OUTPUT="$scratch/outputs" "$@" bash "$action/build.sh") >"$out" 2>&1
}
# Each refusal is traced against the order of build.sh's checks: it must fail at
# the one its fragment names, with every check before it passing.
expect_fail() {
  local what="$1" fragment="$2"
  shift 2
  if run_build "$@"; then fail "$what: expected failure"; fi
  grep -qF -- "$fragment" "$out" || fail "$what: failed, but without '${fragment}'"
  [ ! -s "$scratch/outputs" ] || fail "$what: a refusal still wrote outputs"
  [ ! -e "$scratch/runner/scoop-bucket-out" ] || fail "$what: a refusal still rendered a manifest"
  echo "ok: $what"
}

# Inputs, in the order build.sh checks them.
expect_fail "bad dry-run flag" "dry-run must be 'true' or 'false'" INPUT_DRY_RUN=yes
expect_fail "repository that is not owner/name" "is not owner/name" GITHUB_REPOSITORY=fixtool
expect_fail "name with a slash" "is not a manifest name" INPUT_NAME=a/b
expect_fail "name with a capital" "is not a manifest name" INPUT_NAME=Fixtool
expect_fail "no target" "targets '' must be" INPUT_TARGETS=
expect_fail "a macOS target" "must be x86_64-pc-windows-msvc and aarch64-pc-windows-msvc" INPUT_TARGETS=aarch64-apple-darwin
expect_fail "an unknown target" "must be x86_64-pc-windows-msvc and aarch64-pc-windows-msvc" \
  "INPUT_TARGETS=$x_target riscv64-pc-windows-msvc"
expect_fail "a repeated target" "must be x86_64-pc-windows-msvc and aarch64-pc-windows-msvc" "INPUT_TARGETS=$x_target $x_target"
expect_fail "asset without a target" "must be a file name with {VERSION} and {TARGET}" INPUT_ASSET='{NAME}-v{VERSION}.zip'
expect_fail "asset with an architecture and no target" "must be a file name with {VERSION} and {TARGET}" \
  INPUT_ASSET='{NAME}-v{VERSION}-{ARCH}.zip'
expect_fail "real run on a tag without v" "does not start with 'v'" INPUT_DRY_RUN=false INPUT_TAG=1.0.0
expect_fail "real run on a tag without v whose version matches" "does not start with 'v'" \
  INPUT_DRY_RUN=false INPUT_TAG=1.0.0 INPUT_VERSION=1.0.0
expect_fail "real run on an empty tag" "does not start with 'v'" INPUT_DRY_RUN=false INPUT_TAG=
expect_fail "dry run with no tag and no version" "set version" INPUT_TAG=main
expect_fail "hyphenated tag" "is not a manifest version" INPUT_TAG=v1.0.0-rc1
expect_fail "version that is not the tag's" "is not the tag 'v1.0.0'" INPUT_DRY_RUN=false INPUT_VERSION=2.0.0
expect_fail "missing template" "template '$scratch/nope.json.in' does not exist" INPUT_TEMPLATE="$scratch/nope.json.in"
# The bare fixture crate has no description, authors or license.
bare=("INPUT_WORKING_DIRECTORY=$crates/workspace" INPUT_PACKAGE=bare)
expect_fail "a package that is not in the workspace" "package 'nope' is not a member of the workspace" \
  INPUT_PACKAGE=nope
expect_fail "a real run whose Cargo version is not the tag's" \
  "fixtool's Cargo.toml has version '1.0.0', not the tag 'v2.0.0' without its 'v'" \
  INPUT_DRY_RUN=false INPUT_TAG=v2.0.0
expect_fail "no description in the input or Cargo" \
  "description is not set: pass the description input, or add \`description\` to bare's Cargo.toml" \
  "${bare[@]}" INPUT_DESCRIPTION=
expect_fail "description with a newline" "description has a control character" $'INPUT_DESCRIPTION=a\nb'
expect_fail "homepage with a tab" "homepage has a control character" $'INPUT_HOMEPAGE=https://x.invalid/\ty'
expect_fail "no license in the input or Cargo" \
  "license is not set: pass the license input, or add \`license\` to bare's Cargo.toml" \
  "${bare[@]}" INPUT_LICENSE=
expect_fail "a license file and no license" "has only \`license-file\`" \
  "INPUT_WORKING_DIRECTORY=$crates/workspace" INPUT_PACKAGE=license-file INPUT_LICENSE=
expect_fail "bad license" "is not an SPDX identifier" "INPUT_LICENSE=MIT'x"
expect_fail "notes with a newline" "notes has a control character" $'INPUT_NOTES=a\nb'
expect_fail "binary with a slash" "not a valid binary name" INPUT_BINARIES=../x
expect_fail "dependency with two slashes" "is not a valid dependency" INPUT_DEPENDS=a/b/c
expect_fail "a test base URL that is not local" "must be an http://127.0.0.1 or http://localhost URL" \
  SCOOP_BUCKET_TEST_BASE_URL=https://example.com
# The release's checksums.
expect_fail "a release with no checksums" "could not download" INPUT_TAG=v9.9.9
expect_fail "a release with no aarch64 checksum" \
  "could not download http://127.0.0.1:${port}/fixtool-v5.0.0-aarch64-pc-windows-msvc.zip.sha256" \
  INPUT_TAG=v5.0.0 "INPUT_TARGETS=$x_target $a_target"
expect_fail "an empty checksum" "does not start with a SHA-256" INPUT_TAG=v2.0.0
# A dry run on another release warns and goes on, to that release's checksum.
grep -qF "::warning::fixtool's Cargo.toml has version '1.0.0', not the tag 'v2.0.0'" "$out" ||
  fail "a dry run whose Cargo version is not the tag's did not warn"
echo "ok: a dry run whose Cargo version is not the tag's warns"
expect_fail "an error page for a checksum" "does not start with a SHA-256" INPUT_TAG=v3.0.0
# The manifest, in the order build.sh checks it. Every template below holds a
# placeholder for each listed target (the "##" key of template-nosum and
# template-missingarch carries them), so each fails at its own check.
expect_fail "a template without a placeholder for a listed target" \
  "has no {SHA256_AARCH64_WINDOWS}, but targets lists aarch64-pc-windows-msvc" \
  INPUT_TEMPLATE="$fixtures/template/fixtool.json.in" "INPUT_TARGETS=$x_target $a_target"
expect_fail "a template with a placeholder for an unlisted target" "unfilled placeholder" \
  INPUT_TEMPLATE="$fixtures/template-all/fixtool.json.in"
expect_fail "unfilled template placeholder" "unfilled placeholder" INPUT_TEMPLATE="$fixtures/template-bad/fixtool.json.in"
expect_fail "a template that is not JSON" "the manifest is not valid JSON" INPUT_TEMPLATE="$fixtures/template-badjson/fixtool.json.in"
expect_fail "a template that is a JSON array" "the manifest is not a JSON object" INPUT_TEMPLATE="$fixtures/template-array/fixtool.json.in"
expect_fail "a template with no bin" "the manifest has no bin" INPUT_TEMPLATE="$fixtures/template-nobin/fixtool.json.in"
expect_fail "a template with an empty bin entry" "the manifest has no bin, or one of its entries" \
  INPUT_TEMPLATE="$fixtures/template-badbin/fixtool.json.in"
expect_fail "a template whose license has no identifier" "the manifest has no license" \
  INPUT_TEMPLATE="$fixtures/template-nolicense/fixtool.json.in"
expect_fail "a template with a hard-coded version" "the manifest's version '0.0.1' is not the release's '1.0.0'" \
  INPUT_TEMPLATE="$fixtures/template-stale/fixtool.json.in"
expect_fail "a template with no entry for a listed architecture" \
  "the manifest's architectures are '64bit', but targets lists '64bit arm64'" \
  INPUT_TEMPLATE="$fixtures/template-missingarch/fixtool.json.in" "INPUT_TARGETS=$x_target $a_target"
expect_fail "a template with an architecture that is not listed" \
  "the manifest's architectures are '32bit 64bit', but targets lists '64bit'" \
  INPUT_TEMPLATE="$fixtures/template-extraarch/fixtool.json.in"
expect_fail "a template whose url names another file" \
  "the url of architecture '64bit' is 'https://github.com/kryptic-sh/actions/releases/download/v1.0.0/fixtool-v1.0.0-other.zip', not the release asset fixtool-v1.0.0-x86_64-pc-windows-msvc.zip" \
  INPUT_TEMPLATE="$fixtures/template-wrongurl/fixtool.json.in"
# Each url with its own checksum, but under the other architecture's key.
expect_fail "a template with the 64bit and arm64 entries swapped" \
  "the url of architecture '64bit' is 'https://github.com/kryptic-sh/actions/releases/download/v1.0.0/fixtool-v1.0.0-aarch64-pc-windows-msvc.zip', not the release asset fixtool-v1.0.0-x86_64-pc-windows-msvc.zip" \
  INPUT_TEMPLATE="$fixtures/template-swapped/fixtool.json.in" "INPUT_TARGETS=$x_target $a_target"
expect_fail "a template with a hard-coded checksum" \
  "the hash of architecture '64bit' is '1111111111111111111111111111111111111111111111111111111111111111', not the checksum of fixtool-v1.0.0-x86_64-pc-windows-msvc.zip from the release" \
  INPUT_TEMPLATE="$fixtures/template-nosum/fixtool.json.in"
expect_fail "a template whose checkver reads another repository" \
  "the manifest's checkver is {\"github\":\"https://github.com/kryptic-sh/other\"}" \
  INPUT_TEMPLATE="$fixtures/template-badcheckver/fixtool.json.in"
expect_fail "a template whose autoupdate has a url of its own" "the manifest's autoupdate has a url of its own" \
  INPUT_TEMPLATE="$fixtures/template-autourl/fixtool.json.in"
expect_fail "a template whose autoupdate has a hash per architecture" \
  "the autoupdate of architecture '64bit' has a hash of its own" \
  INPUT_TEMPLATE="$fixtures/template-autoarchhash/fixtool.json.in"
expect_fail "a template whose autoupdate swaps the architectures' urls" \
  "the autoupdate url of architecture '64bit' is" \
  INPUT_TEMPLATE="$fixtures/template-badautoupdate/fixtool.json.in" "INPUT_TARGETS=$x_target $a_target"
expect_fail "a template whose autoupdate reads its hash elsewhere" \
  "the manifest's autoupdate hash url is 'https://example.invalid/sums'" \
  INPUT_TEMPLATE="$fixtures/template-autohash/fixtool.json.in"
# The checksums were fetched the way the docs say: curl -fsSL, with the URL of
# the release directory the test hook names.
run_build || fail "valid build"
grep -qF "Downloading http://127.0.0.1:${port}/fixtool-v1.0.0-x86_64-pc-windows-msvc.zip.sha256" "$out" ||
  fail "no download of the x86_64 checksum was logged"
grep -qE '(^|[^-])curl [^|]*-fsSL' "$action/build.sh" || fail "build.sh does not download with curl -fsSL"
if grep -E '(^|[^-a-z])curl ' "$action/build.sh" | grep -vq -- '-fsSL'; then fail "build.sh has a curl without -fsSL"; fi

# A template needs only the values it holds.
rm -rf "$scratch/runner" && mkdir "$scratch/runner"
expect_fail "a template with a description placeholder, and no description" "description is not set" \
  "${bare[@]}" INPUT_DESCRIPTION= INPUT_TEMPLATE="$fixtures/template-metadata/fixtool.json.in"
run_build "${bare[@]}" INPUT_DESCRIPTION= INPUT_LICENSE= INPUT_TEMPLATE="$fixtures/template/fixtool.json.in" ||
  fail "a template without the missing values' placeholders"
echo "ok: a template without the missing values' placeholders"
# The metadata placeholders hold the inputs where given, as JSON strings, and
# Cargo's values otherwise.
manifest="$scratch/runner/scoop-bucket-out/fixtool/bucket/fixtool.json"
rm -rf "$scratch/runner" && mkdir "$scratch/runner"
run_build "INPUT_WORKING_DIRECTORY=$crates/workspace" INPUT_DESCRIPTION= INPUT_LICENSE= \
  INPUT_TEMPLATE="$fixtures/template-metadata/fixtool.json.in" || fail "a template filled from Cargo"
check_eq "a template's metadata, from Cargo" \
  "$(jq -c '[.description, .homepage, .license, .bin]' "$manifest")" \
  '["Fixture tool for the kryptic-sh actions, read from Cargo","https://www.kryptic.sh/projects/fixtool/","MIT|Apache-2.0","fixtool.exe"]'
rm -rf "$scratch/runner" && mkdir "$scratch/runner"
run_build "INPUT_WORKING_DIRECTORY=$crates/workspace" 'INPUT_DESCRIPTION=Say "hi" \ & /go' \
  INPUT_HOMEPAGE=https://x.invalid/ INPUT_TEMPLATE="$fixtures/template-metadata/fixtool.json.in" ||
  fail "a template filled from the inputs"
check_eq "a template's metadata, from the inputs, escaped" \
  "$(jq -c '[.description, .homepage, .license]' "$manifest")" '["Say \"hi\" \\ & /go","https://x.invalid/","MIT"]'

# A value holding a {PLACEHOLDER} is the caller's text: it comes out as
# written, generated or through a template's {DESCRIPTION}.
for template in "" "$fixtures/template-metadata/fixtool.json.in"; do
  rm -rf "$scratch/runner" && mkdir "$scratch/runner"
  run_build "INPUT_DESCRIPTION=Formats {JSON} files" INPUT_TEMPLATE="$template" ||
    fail "a description holding {JSON}${template:+, through a template}"
  check_eq "a description holding {JSON}${template:+, through a template}, as written" \
    "$(jq -r .description "$manifest")" "Formats {JSON} files"
done

# --- successful builds, each checked against literals ---
# build_mode <generated|template|all-targets|all-targets-lines|template-all|arm64|
#   cargo>
build_mode() {
  local mode="$1" verify="$1"
  rm -rf "$scratch/runner" && mkdir "$scratch/runner"
  case "$mode" in
    generated)
      run_build "${generated_inputs[@]}" || fail "${mode} build"
      ;;
    template)
      run_build INPUT_TEMPLATE="$fixtures/template/fixtool.json.in" || fail "${mode} build"
      ;;
    all-targets)
      run_build "${generated_inputs[@]}" "INPUT_TARGETS=$x_target $a_target" "INPUT_LICENSE=MIT Apache-2.0" || fail "${mode} build"
      ;;
    all-targets-lines)
      # Newline- and tab-separated lists, as a YAML block scalar gives them,
      # with the targets in the other order.
      verify=all-targets
      # Block scalars end in a newline and may be indented or double-spaced:
      # no empty word may reach the manifest (".exe", "MIT|Apache-2.0|").
      run_build INPUT_BINARIES=$'fixtool\nfixtool-extra\n' INPUT_DEPENDS=$'\n  nerd-fonts/Hack-NF\n' "INPUT_NOTES=$fixture_notes" \
        "INPUT_TARGETS=$a_target"$'\t'"$x_target"$'\n' INPUT_LICENSE=$'MIT  \n Apache-2.0\n' || fail "${mode} build"
      ;;
    template-all)
      run_build "INPUT_TARGETS=$x_target $a_target" INPUT_TEMPLATE="$fixtures/template-all/fixtool.json.in" || fail "${mode} build"
      ;;
    arm64)
      run_build "${generated_inputs[@]}" "INPUT_TARGETS=$a_target" || fail "${mode} build"
      ;;
    cargo)
      # No metadata input at all: everything from the workspace fixture crate.
      run_build "INPUT_WORKING_DIRECTORY=$crates/workspace" INPUT_DESCRIPTION= INPUT_LICENSE= ||
        fail "${mode} build"
      ;;
  esac
  directory=$(sed -n 's/^directory=//p' "$scratch/outputs")
  [ "$directory" = "$scratch/runner/scoop-bucket-out/fixtool" ] || fail "${mode}: directory output is '${directory}'"
  "$root/tests/scoop-bucket-verify.sh" "$verify" "$directory" >"$out" 2>&1 || fail "${mode}: rendered files"
  grep -qxF "manifest=$directory/bucket/fixtool.json" "$scratch/outputs" || fail "${mode}: manifest output"
  grep -qxF "name=fixtool" "$scratch/outputs" || fail "${mode}: name output"
  grep -qxF "version=1.0.0" "$scratch/outputs" || fail "${mode}: version output"
  echo "ok: ${mode} build, $(cat "$out")"
}
build_mode generated
build_mode template
build_mode all-targets
build_mode all-targets-lines
build_mode template-all
build_mode arm64
build_mode cargo

# --- the push, against a local bare repository ---
# A git shim records what the ssh command looked like while the key existed.
mkdir "$scratch/bin"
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
    INPUT_SSH_KEY="$secret" INPUT_DRY_RUN=false SCOOP_DIRECTORY="$(output_of directory)" \
    SCOOP_NAME="$(output_of name)" SCOOP_VERSION="$(output_of version)" \
    GITHUB_OUTPUT="$scratch/push-outputs" "$@" bash "$action/push.sh") >"$out" 2>&1
}
expect_push_fail() {
  local what="$1" fragment="$2"
  shift 2
  if run_push "$@"; then fail "$what: expected failure"; fi
  grep -qF -- "$fragment" "$out" || fail "$what: failed, but without '${fragment}'"
  if grep -qF SECRETMARKER "$out"; then fail "$what: the refusal printed the key"; fi
  echo "ok: $what"
}
new_remote() {
  rm -rf "$scratch/bucket.git" && "$real_git" init --bare --quiet -b main "$scratch/bucket.git"
}
remote_log() { "$real_git" -C "$scratch/bucket.git" log --format=%s main; }
remote_files() { "$real_git" -C "$scratch/bucket.git" ls-tree -r --name-only main | tr '\n' ' '; }

# A real run of the build, as a tagged release: the generated manifest.
rm -rf "$scratch/runner" && mkdir "$scratch/runner"
run_build INPUT_DRY_RUN=false "${generated_inputs[@]}" || fail "real-run build"
new_remote
# Each refusal below passes the local remote too, so one that is not refused
# cannot reach the network. Traced against push.sh's order: the dry-run flag,
# the directory, the name and version, the manifest file, the key, the test
# hook and the remote.
expect_push_fail "a bad dry-run flag" "dry-run must be" INPUT_DRY_RUN=yes SCOOP_BUCKET_TEST_REMOTE="$scratch/bucket.git"
expect_push_fail "a missing directory" "is not a directory" SCOOP_DIRECTORY="$scratch/nope" SCOOP_BUCKET_TEST_REMOTE="$scratch/bucket.git"
expect_push_fail "no name" "SCOOP_NAME and SCOOP_VERSION must be set" SCOOP_NAME= SCOOP_BUCKET_TEST_REMOTE="$scratch/bucket.git"
expect_push_fail "no version" "SCOOP_NAME and SCOOP_VERSION must be set" SCOOP_VERSION= SCOOP_BUCKET_TEST_REMOTE="$scratch/bucket.git"
expect_push_fail "a manifest that was not rendered" "bucket/other.json is not a file" SCOOP_NAME=other SCOOP_BUCKET_TEST_REMOTE="$scratch/bucket.git"
expect_push_fail "no key" "ssh-key is empty" INPUT_SSH_KEY= SCOOP_BUCKET_TEST_REMOTE="$scratch/bucket.git"
expect_push_fail "a key that is not a key" "is not a private key" INPUT_SSH_KEY=hunter2 SCOOP_BUCKET_TEST_REMOTE="$scratch/bucket.git"
expect_push_fail "test checksums never reach the real bucket" "refusing to push to the bucket" \
  SCOOP_BUCKET_TEST_BASE_URL=http://127.0.0.1:1
expect_push_fail "a test remote that is not a local directory" "must be the absolute path of a directory" \
  SCOOP_BUCKET_TEST_REMOTE=ssh://git@example.com/x.git
[ ! -e "$scratch/git-calls" ] || fail "a refusal still ran git clone"
[ -z "$(remote_log 2>/dev/null)" ] || fail "a refusal pushed"
echo "ok: no push refusal reached git"

run_push INPUT_DRY_RUN=true SCOOP_BUCKET_TEST_REMOTE="$scratch/bucket.git" || fail "dry-run push"
check_eq "a dry run pushes nothing" "$(remote_log 2>/dev/null || true)" ""
check_eq "a dry run says so" "$(cat "$scratch/push-outputs")" "pushed=false"
[ ! -e "$scratch/git-calls" ] || fail "a dry run still ran git clone"

# The bucket holds other manifests and a README: the push leaves them.
seed="$scratch/seed"
"$real_git" clone --quiet "$scratch/bucket.git" "$seed" 2>/dev/null
mkdir "$seed/bucket" "$seed/deprecated"
printf '{"version": "1"}\n' >"$seed/bucket/other.json"
printf '{"version": "1"}\n' >"$seed/deprecated/old.json"
printf '# bucket\n' >"$seed/README.md"
"$real_git" -C "$seed" add bucket/other.json deprecated/old.json README.md
"$real_git" -C "$seed" -c user.name=t -c user.email=t@example.invalid commit --quiet -m seed
"$real_git" -C "$seed" push --quiet origin HEAD:main

run_push SCOOP_BUCKET_TEST_REMOTE="$scratch/bucket.git" || fail "first push"
check_eq "the first push's commit message" "$(remote_log | head -n 1)" "fixtool 1.0.0"
check_eq "the first push's files" "$(remote_files)" "README.md bucket/fixtool.json bucket/other.json deprecated/old.json "
check_eq "the first push reports it" "$(cat "$scratch/push-outputs")" "pushed=true"
"$real_git" -C "$scratch/bucket.git" show main:bucket/fixtool.json | cmp - "$scratch/runner/scoop-bucket-out/fixtool/bucket/fixtool.json" ||
  fail "the pushed manifest is not the rendered one"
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
# The pinned keys are GitHub's, for the host the bucket's URL names, and the
# same ones brew-tap pins for the host of its own tap.
[ "$(cut -d' ' -f1 "$action/known_hosts" | sort -u)" = github.com ] || fail "known_hosts holds a host other than github.com"
[ "$(wc -l <"$action/known_hosts")" -ge 3 ] || fail "known_hosts holds fewer than three host keys"
cmp "$action/known_hosts" "$root/brew-tap/known_hosts" || fail "known_hosts is not the one brew-tap pins"
echo "ok: the key is a mode 600 file, absent from the environment, and ssh pins GitHub's host keys"
[ -z "$(find "$scratch/runner" -maxdepth 1 -name 'scoop-bucket-push.*')" ] || fail "the push left its key behind"
echo "ok: the push removed its key"

# A job that already exports SSH_KEY must not hand the key to git: another
# push, to a remote of its own, with SSH_KEY preset and exported.
"$real_git" init --bare --quiet -b main "$scratch/bucket-exported.git"
rm -f "$scratch/git-calls"
run_push SSH_KEY=preset SCOOP_BUCKET_TEST_REMOTE="$scratch/bucket-exported.git" || fail "push with SSH_KEY exported"
grep -qx 'key-in-environment: 0' "$scratch/git-calls" || fail "an exported SSH_KEY handed the key to git"
grep -qx 'key-file-has-marker: 1' "$scratch/git-calls" || fail "the key was not written to its file"
echo "ok: an exported SSH_KEY does not put the key in git's environment"

first=$("$real_git" -C "$scratch/bucket.git" rev-parse main)
run_push SCOOP_BUCKET_TEST_REMOTE="$scratch/bucket.git" || fail "second push"
check_eq "a repeat pushes nothing" "$("$real_git" -C "$scratch/bucket.git" rev-parse main)" "$first"
check_eq "a repeat reports it" "$(cat "$scratch/push-outputs")" "pushed=false"
grep -qF 'Nothing to push' "$out" || fail "a repeat did not say there was nothing to push"

# A manifest that changed pushes a new commit: here without the notes.
rm -rf "$scratch/runner" && mkdir "$scratch/runner"
run_build INPUT_DRY_RUN=false INPUT_BINARIES="fixtool fixtool-extra" INPUT_DEPENDS=nerd-fonts/Hack-NF || fail "changed build"
run_push SCOOP_BUCKET_TEST_REMOTE="$scratch/bucket.git" || fail "third push"
check_eq "a changed manifest pushes a new commit" "$(remote_log | head -n 3 | tr '\n' '|')" "fixtool 1.0.0|fixtool 1.0.0|seed|"
if "$real_git" -C "$scratch/bucket.git" show main:bucket/fixtool.json | grep -q '"notes"'; then fail "the new manifest still has the notes"; fi

# A template's manifest goes to bucket/ the same way.
new_remote
rm -rf "$scratch/runner" && mkdir "$scratch/runner"
run_build INPUT_DRY_RUN=false INPUT_TEMPLATE="$fixtures/template/fixtool.json.in" || fail "template real-run build"
run_push SCOOP_BUCKET_TEST_REMOTE="$scratch/bucket.git" || fail "template push"
check_eq "a template's files" "$(remote_files)" "bucket/fixtool.json "
check_eq "a template's commit message" "$(remote_log)" "fixtool 1.0.0"

echo "all scoop-bucket tests passed"
