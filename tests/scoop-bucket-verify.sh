#!/usr/bin/env bash
# Checks what the scoop-bucket action rendered for the fixture package, against
# literals written here and not read back from the action or the fixtures'
# checksum files. Used by tests/scoop-bucket.sh and by the CI self-test.
#   scoop-bucket-verify.sh <generated|template|all-targets|template-all|arm64|
#     cargo> <directory>
# <directory> is the action's `directory` output. "generated" expects the
# manifest the self-test's inputs make for the x86_64 target and "template"
# the fixture template's, which adds a `shortcuts` entry the inputs cannot
# make; "all-targets" and "template-all" are the same for both targets, and
# "arm64" is the generated one for the aarch64 target alone. "cargo" is the
# generated one for the x86_64 target with no metadata input at all, from the
# workspace fixture crate in tests/fixtures/crate-metadata.
set -euo pipefail

mode=${1:?usage: scoop-bucket-verify.sh <generated|template|all-targets|template-all|arm64|cargo> <directory>}
dir=${2:?}
case "$mode" in
  generated | template | all-targets | template-all | arm64 | cargo) ;;
  *)
    echo "mode must be generated, template, all-targets, template-all, arm64 or cargo, got '${mode}'"
    exit 2
    ;;
esac

# sha256 of "fixture-<target>" plus a newline.
sum_x86_64=ad89dff4ba17c95e6d989c557d3ba864d38c6f1d68b48c28617ea9a07df0c7da
sum_aarch64=aefbb252344925871c6cb33a277eaa73ae618b0a5b4224f0609bfd5cbb383674

fail() {
  echo "FAIL: $*"
  exit 1
}

manifest=$dir/bucket/fixtool.json
[ -s "$manifest" ] || fail "no manifest in ${dir}/bucket"
[ "$(find "$dir/bucket" -type f | wc -l)" -eq 1 ] || fail "${dir}/bucket holds more than the one manifest"
if grep -qE '(^|[^$])\{[A-Z][A-Z0-9_]*\}' "$manifest"; then fail "the manifest has an unfilled placeholder"; fi

base=https://github.com/kryptic-sh/actions/releases/download
x64_zip=fixtool-v1.0.0-x86_64-pc-windows-msvc.zip
arm_zip=fixtool-v1.0.0-aarch64-pc-windows-msvc.zip
x64_auto="fixtool-v\$version-x86_64-pc-windows-msvc.zip"
arm_auto="fixtool-v\$version-aarch64-pc-windows-msvc.zip"
notes="Enable PowerShell completions: add 'fixtool --completions powershell | Out-String | Invoke-Expression' to your \$PROFILE."

# The architectures and what the manifest says about them, per mode, as JSON
# object bodies.
x64_arch="\"64bit\": {\"url\": \"$base/v1.0.0/$x64_zip\", \"hash\": \"$sum_x86_64\"}"
arm_arch="\"arm64\": {\"url\": \"$base/v1.0.0/$arm_zip\", \"hash\": \"$sum_aarch64\"}"
x64_update="\"64bit\": {\"url\": \"$base/v\$version/$x64_auto\"}"
arm_update="\"arm64\": {\"url\": \"$base/v\$version/$arm_auto\"}"
license=MIT
description="Fixture tool for the scoop-bucket action"
homepage=https://github.com/kryptic-sh/actions
shortcuts=false
case "$mode" in
  cargo)
    architecture="$x64_arch"
    update="$x64_update"
    license='MIT|Apache-2.0'
    description="Fixture tool for the kryptic-sh actions, read from Cargo"
    homepage=https://www.kryptic.sh/projects/fixtool/
    ;;
  generated | template)
    architecture="$x64_arch"
    update="$x64_update"
    ;;
  all-targets | template-all)
    architecture="$x64_arch, $arm_arch"
    update="$x64_update, $arm_update"
    license='MIT|Apache-2.0'
    ;;
  arm64)
    architecture="$arm_arch"
    update="$arm_update"
    ;;
esac
case "$mode" in
  template | template-all) shortcuts=true ;;
esac

expected=$(jq -n -S --arg notes "$notes" --arg license "$license" --argjson shortcuts "$shortcuts" \
  --arg description "$description" --arg homepage "$homepage" \
  --argjson architecture "{$architecture}" --argjson update "{$update}" --arg hash_url '$url.sha256' '
  {
    version: "1.0.0",
    description: $description,
    homepage: $homepage,
    license: $license,
    architecture: $architecture,
    depends: "nerd-fonts/Hack-NF",
    bin: ["fixtool.exe", "fixtool-extra.exe"],
    notes: $notes,
    checkver: {github: "https://github.com/kryptic-sh/actions"},
    autoupdate: {architecture: $update, hash: {url: $hash_url}}
  } + (if $shortcuts then {shortcuts: [["fixtool.exe", "Fixtool"]]} else {} end)')
jq -S . "$manifest" | diff - <(printf '%s\n' "$expected") ||
  fail "the ${mode} manifest is not the one expected (diff above: rendered, expected)"

# Whatever the layout, the architectures come in a fixed order, and a generated
# manifest's keys in a fixed one.
case "$mode" in
  all-targets | template-all)
    [ "$(jq -c '.architecture | keys_unsorted' "$manifest")" = '["64bit","arm64"]' ] ||
      fail "the architectures are not 64bit, then arm64"
    ;;
esac
case "$mode" in
  generated | all-targets | arm64 | cargo)
    [ "$(jq -c 'keys_unsorted' "$manifest")" = '["version","description","homepage","license","architecture","depends","bin","notes","checkver","autoupdate"]' ] ||
      fail "the generated manifest's keys are not in the fixed order"
    ;;
esac
echo "verified the ${mode} manifest in ${dir}"
