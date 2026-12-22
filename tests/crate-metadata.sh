#!/usr/bin/env bash
# Tests lib/crate-metadata.sh, which the packaging actions read a package's
# Cargo.toml with: every value it loads from the fixture crates in
# tests/fixtures/crate-metadata, the precedence of an input over Cargo, the
# license split, the version check, the template filling, and each refusal.
# Needs cargo and jq; no network.
set -euo pipefail

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
fixtures="$root/tests/fixtures/crate-metadata"
scratch=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/crate-metadata-test.XXXXXX")
trap 'rm -rf -- "$scratch"' EXIT
out="$scratch/out.log"

fail() {
  echo "FAIL: $*"
  [ ! -f "$out" ] || cat "$out"
  exit 1
}

# shellcheck source=../lib/crate-metadata.sh
source "$root/lib/crate-metadata.sh"

check_eq() {
  [ "$2" = "$3" ] || fail "$1: got '$2', want '$3'"
  echo "ok: $1"
}
# load <package> <directory>: load_crate_metadata, its output in $out.
load() {
  load_crate_metadata "$1" "$2" >"$out" 2>&1 || fail "loading $1 from $2"
}
# refused <what> <fragment> <command...>: the command fails, and says why.
refused() {
  local what="$1" fragment="$2"
  shift 2
  if "$@" >"$out" 2>&1; then fail "$what: expected failure"; fi
  grep -qF -- "$fragment" "$out" || fail "$what: failed, but without '${fragment}'"
  echo "ok: $what"
}

# --- what is read from each fixture ---
load fixtool "$fixtures/workspace"
check_eq "a member's name" "$CRATE_NAME" fixtool
check_eq "a version inherited from [workspace.package]" "$CRATE_VERSION" 1.0.0
check_eq "the description" "$CRATE_DESCRIPTION" "Fixture tool for the kryptic-sh actions, read from Cargo"
check_eq "an inherited license" "$CRATE_LICENSE" "MIT OR Apache-2.0"
check_eq "no license file" "$CRATE_LICENSE_FILE" ""
check_eq "the homepage, over the repository" "$CRATE_HOMEPAGE" "https://www.kryptic.sh/projects/fixtool/"
check_eq "the first of inherited authors" "$CRATE_AUTHOR" "Fixture Maintainer <maintainer@example.com>"
check_eq "every bin target, in order" "$CRATE_BINARIES" "fixtool fixtool-extra"
check_eq "completions from the table" "$CRATE_COMPLETIONS" true
check_eq "man from the table" "$CRATE_MAN" dir
check_eq "the doc binaries" "$CRATE_DOC_BINARIES" "fixtool fixtool-extra"
check_eq "the AUR depends" "$CRATE_AUR_DEPENDS" glibc
check_eq "the AUR optdepends, one per line" "$CRATE_AUR_OPTDEPENDS" \
  $'vulkan-driver: a Vulkan driver\nwl-clipboard: copying on Wayland'
check_eq "the Alpine depends" "$CRATE_ALPINE_DEPENDS" tzdata
check_eq "the Scoop depends" "$CRATE_SCOOP_DEPENDS" nerd-fonts/Hack-NF
check_eq "the Scoop notes" "$CRATE_SCOOP_NOTES" \
  "Enable PowerShell completions: add 'fixtool --completions powershell | Out-String | Invoke-Expression' to your \$PROFILE."
check_eq "the Homebrew description" "$CRATE_BREW_DESCRIPTION" "Fixture tool for the brew-tap action, from Cargo"
grep -qxF "Read fixtool 1.0.0 from \`cargo metadata\` in $fixtures/workspace" "$out" ||
  fail "the load did not say what it read"
# A member's own directory finds the same workspace.
load fixtool "$fixtures/workspace/crates/bare"
check_eq "a member read from another member's directory" "$CRATE_BINARIES" "fixtool fixtool-extra"

load fixtool "$fixtures/single"
check_eq "a single crate's version" "$CRATE_VERSION" 1.0.0
check_eq "a single crate's license" "$CRATE_LICENSE" MIT
check_eq "no homepage and no repository" "$CRATE_HOMEPAGE" ""
check_eq "a single crate's bin target" "$CRATE_BINARIES" fixtool
check_eq "no table, no completions" "$CRATE_COMPLETIONS" ""
check_eq "no table, no man" "$CRATE_MAN" ""
check_eq "no table, no doc binaries" "$CRATE_DOC_BINARIES" ""
check_eq "no table, no depends" "$CRATE_AUR_DEPENDS" ""
# Nothing is left over from the package read before.
check_eq "no table, no Homebrew description" "$CRATE_BREW_DESCRIPTION" ""

load license-file "$fixtures/workspace"
check_eq "a license file" "$CRATE_LICENSE_FILE" LICENSE
check_eq "no SPDX license beside it" "$CRATE_LICENSE" ""
check_eq "the repository without .git, for a homepage" "$CRATE_HOMEPAGE" "https://github.com/kryptic-sh/fixtool"
check_eq "a library has no bin target" "$CRATE_BINARIES" ""

load bare "$fixtures/workspace"
check_eq "no description" "$CRATE_DESCRIPTION" ""
check_eq "no authors" "$CRATE_AUTHOR" ""
check_eq "no license" "$CRATE_LICENSE" ""

# --- an input wins, then Cargo, then a failure naming the Cargo key ---
load fixtool "$fixtures/workspace"
description="Given"
from_crate description description "$CRATE_DESCRIPTION" description >"$out" 2>&1 || fail "an input was refused"
check_eq "an input wins over Cargo" "$description" Given
description=""
from_crate description description "$CRATE_DESCRIPTION" description >"$out" 2>&1 || fail "Cargo's value was refused"
check_eq "Cargo fills an empty input" "$description" "Fixture tool for the kryptic-sh actions, read from Cargo"
license=""
resolve_license license >"$out" 2>&1 || fail "Cargo's license was refused"
check_eq "Cargo's OR license as alternatives" "$license" "MIT Apache-2.0"
license="0BSD"
resolve_license license >"$out" 2>&1 || fail "a license input was refused"
check_eq "a license input wins over Cargo" "$license" 0BSD

load bare "$fixtures/workspace"
description=""
refused "no description anywhere" "description is not set: pass the description input, or add \`description\` to bare's Cargo.toml" \
  from_crate description description "$CRATE_DESCRIPTION" description
# shellcheck disable=SC2034 # set by name in from_crate
maintainer=""
refused "no maintainer anywhere" "add \`authors\` to bare's Cargo.toml" \
  from_crate maintainer maintainer "$CRATE_AUTHOR" authors
license=""
refused "no license anywhere" "license is not set: pass the license input, or add \`license\` to bare's Cargo.toml" \
  resolve_license license
load license-file "$fixtures/workspace"
license=""
refused "a license file alone" "has only \`license-file\`, which has no SPDX identifier" resolve_license license

# --- the license split ---
CRATE_NAME=fixtool
# alternatives <expression> <want>: the split, or a failure for an empty want.
alternatives() {
  CRATE_LICENSE_LIST=""
  if [ -n "$2" ]; then
    license_alternatives "$1" >"$out" 2>&1 || fail "'$1' was refused"
    check_eq "'$1' splits" "$CRATE_LICENSE_LIST" "$2"
  else
    refused "'$1' is refused" "is not identifiers joined by OR" license_alternatives "$1"
  fi
}
alternatives MIT MIT
alternatives "MIT OR Apache-2.0" "MIT Apache-2.0"
alternatives "MIT OR Apache-2.0 OR 0BSD" "MIT Apache-2.0 0BSD"
alternatives "MIT AND Apache-2.0" ""
alternatives "Apache-2.0 WITH LLVM-exception" ""
alternatives "(MIT OR Apache-2.0)" ""
alternatives "MIT/Apache-2.0" ""
alternatives "MIT OR" ""
alternatives "OR MIT" ""
alternatives "MIT or Apache-2.0" ""
alternatives "MIT Apache-2.0" ""
alternatives "" ""

# --- the version check ---
CRATE_VERSION=1.0.0
check_crate_version v1.0.0 false >"$out" 2>&1 || fail "a matching version was refused"
[ ! -s "$out" ] || fail "a matching version printed something"
echo "ok: a matching version passes in silence"
refused "a real run whose Cargo version is not the tag's" \
  "fixtool's Cargo.toml has version '1.0.0', not the tag 'v2.0.0' without its 'v'" check_crate_version v2.0.0 false
grep -q '^::error::' "$out" || fail "the real run's mismatch is not an error"
check_crate_version v2.0.0 true >"$out" 2>&1 || fail "a dry run's mismatch failed"
grep -qF "::warning::fixtool's Cargo.toml has version '1.0.0', not the tag 'v2.0.0'" "$out" ||
  fail "a dry run's mismatch did not warn"
echo "ok: a dry run's mismatch warns"

# --- templates ---
# shellcheck disable=SC2016 # the template's own shell variable
printf '%s\n' 'name={NAME}' 'desc="{DESCRIPTION}"' 'keep ${pkgver} and {VERSION}' '' >"$scratch/t.in"
template_uses "$scratch/t.in" DESCRIPTION || fail "a placeholder that is there was not found"
if template_uses "$scratch/t.in" MAINTAINER; then fail "a placeholder that is not there was found"; fi
echo "ok: a template's placeholders are found"
fill_placeholders "$scratch/t.in" NAME=tool 'DESCRIPTION=A & B / C \1 \ D' UNUSED=x >"$scratch/t.out"
# shellcheck disable=SC2016 # the template's own shell variable
printf '%s\n' 'name=tool' 'desc="A & B / C \1 \ D"' 'keep ${pkgver} and {VERSION}' '' >"$scratch/t.want"
cmp "$scratch/t.out" "$scratch/t.want" >"$out" 2>&1 || {
  diff "$scratch/t.want" "$scratch/t.out" || true
  fail "a filled template is not the template with its values, trailing blank line and all"
}
echo "ok: values are filled in literally, and nothing else changes"
# One pass: a value holding a placeholder, known or not, is not filled again.
printf '%s\n' 'desc="{DESCRIPTION}"' 'by {MAINTAINER} {NAME}' >"$scratch/t.in"
fill_placeholders "$scratch/t.in" 'DESCRIPTION=Says {MAINTAINER} and {OTHER}' MAINTAINER=me 'NAME={DESCRIPTION}' \
  >"$scratch/t.out"
printf '%s\n' 'desc="Says {MAINTAINER} and {OTHER}"' 'by me {DESCRIPTION}' >"$scratch/t.want"
cmp "$scratch/t.out" "$scratch/t.want" >"$out" 2>&1 || {
  diff "$scratch/t.want" "$scratch/t.out" || true
  fail "a placeholder inside a value was filled"
}
echo "ok: a placeholder inside a value comes out as written"

# --- refusals while loading ---
# A PATH holding only what the load needs besides the tool left out.
for tool in cargo jq; do
  mkdir "$scratch/no-$tool"
  for other in cargo jq mktemp cat rm; do
    [ "$other" = "$tool" ] || ln -s "$(command -v "$other")" "$scratch/no-$tool/$other"
  done
done
# shellcheck disable=SC2016 # expanded by the bash that runs it
load_script='source "$1" && load_crate_metadata fixtool "$2"'
refused "no cargo" "cargo is not installed" env PATH="$scratch/no-cargo" "$BASH" -c \
  "$load_script" _ "$root/lib/crate-metadata.sh" "$fixtures/single"
refused "no jq" "jq is not installed" env PATH="$scratch/no-jq" "$BASH" -c \
  "$load_script" _ "$root/lib/crate-metadata.sh" "$fixtures/single"
refused "a missing directory" "working-directory '$scratch/nope' is not a directory" \
  load_crate_metadata fixtool "$scratch/nope"
refused "a package that is not a member" \
  "package 'nope' is not a member of the workspace in '$fixtures/workspace' (members: bare fixtool license-file)" \
  load_crate_metadata nope "$fixtures/workspace"
mkdir "$scratch/no-crate"
refused "a directory with no Cargo.toml" "\`cargo metadata\` failed in '$scratch/no-crate'" \
  load_crate_metadata fixtool "$scratch/no-crate"

# crate <directory> <TOML after [package]>: a crate of its own, with a binary.
crate() {
  mkdir -p "$1/src"
  printf '[package]\nname = "fixtool"\nversion = "1.0.0"\nedition = "2024"\n%s\n' "$2" >"$1/Cargo.toml"
  echo 'fn main() {}' >"$1/src/main.rs"
}
crate "$scratch/broken" 'description = "unterminated'
refused "a Cargo.toml cargo cannot read" "\`cargo metadata\` failed in '$scratch/broken'" \
  load_crate_metadata fixtool "$scratch/broken"

# table <what> <fragment> <TOML>: a [package.metadata] that is refused.
n=0
table() {
  n=$((n + 1))
  crate "$scratch/table$n" "$3"
  refused "$1" "$2" load_crate_metadata fixtool "$scratch/table$n"
  grep -qF "::error::fixtool's Cargo.toml: " "$out" || fail "$1: the refusal does not name the crate"
}
table "an unknown key" "unknown key package.metadata.kryptic.completion" \
  $'[package.metadata.kryptic]\ncompletion = true'
table "an unknown key in a section" "unknown key package.metadata.kryptic.aur.depend" \
  $'[package.metadata.kryptic.aur]\ndepend = ["glibc"]'
table "an unknown section" "unknown key package.metadata.kryptic.deb" \
  $'[package.metadata.kryptic.deb]\ndepends = ["libc6"]'
table "a flag that is a string" "package.metadata.kryptic.completions must be true or false" \
  $'[package.metadata.kryptic]\ncompletions = "true"'
table "completions with man's third value" "package.metadata.kryptic.completions must be true or false" \
  $'[package.metadata.kryptic]\ncompletions = "dir"'
table "a man that is another string" 'package.metadata.kryptic.man must be true, false or "dir"' \
  $'[package.metadata.kryptic]\nman = "true"'
table "doc-binaries that is a string" "package.metadata.kryptic.doc-binaries must be an array of strings without whitespace" \
  $'[package.metadata.kryptic]\ndoc-binaries = "fixtool"'
table "depends that is a string" "package.metadata.kryptic.alpine.depends must be an array of strings without whitespace" \
  $'[package.metadata.kryptic.alpine]\ndepends = "tzdata"'
table "depends with a space in one" "package.metadata.kryptic.scoop.depends must be an array of strings without whitespace" \
  $'[package.metadata.kryptic.scoop]\ndepends = ["a b"]'
table "optdepends of numbers" "package.metadata.kryptic.aur.optdepends must be an array of one-line strings" \
  $'[package.metadata.kryptic.aur]\noptdepends = [1]'
table "optdepends with a newline" "package.metadata.kryptic.aur.optdepends must be an array of one-line strings" \
  $'[package.metadata.kryptic.aur]\noptdepends = ["a: b\\nc"]'
table "notes that are a number" "package.metadata.kryptic.scoop.notes must be a one-line string" \
  $'[package.metadata.kryptic.scoop]\nnotes = 3'
table "a section that is a value" "package.metadata.kryptic.brew must be a table" \
  $'[package.metadata.kryptic]\nbrew = "x"'
table "a table that is a value" "package.metadata.kryptic must be a table" \
  $'[package.metadata]\nkryptic = 1'
# Every problem is named, not only the first.
crate "$scratch/two" $'[package.metadata.kryptic]\nman = 1\ncompletion = true'
refused "two problems" "unknown key package.metadata.kryptic.completion" load_crate_metadata fixtool "$scratch/two"
grep -qF 'package.metadata.kryptic.man must be true, false or "dir"' "$out" || fail "the second problem was not named"
# Other tools' tables, and false flags, are fine.
crate "$scratch/others" $'[package.metadata.docs.rs]\nall-features = true\n[package.metadata.kryptic]\ncompletions = false'
load fixtool "$scratch/others"
check_eq "a false flag is read, not dropped" "$CRATE_COMPLETIONS" false
check_eq "an unset flag stays empty" "$CRATE_MAN" ""
for man in true false; do
  crate "$scratch/man-$man" $'[package.metadata.kryptic]\nman = '"$man"
  load fixtool "$scratch/man-$man"
  check_eq "man = $man" "$CRATE_MAN" "$man"
done

echo "all crate-metadata tests passed"
