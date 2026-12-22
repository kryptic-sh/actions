#!/usr/bin/env bash
# Tests brew-tap: its helpers, the generated formula against tmxr's own
# template, every refusal, the metadata read from the fixture crates in
# tests/fixtures/crate-metadata, real runs of the build on generated and
# template formulas for macOS, Linux and both and on one generated from Cargo
# alone, and the push against a local bare repository standing in for the tap.
# The release's .sha256 files come from a local server, and `brew` is a shim
# that records how it was called: the real `brew style` runs in the CI
# self-test.
# Needs python3, curl, git, cargo and jq.
set -euo pipefail

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
action="$root/brew-tap"
fixtures="$root/tests/fixtures/brew-tap"
crates="$root/tests/fixtures/crate-metadata"
scratch=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/brew-tap-test.XXXXXX")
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

# shellcheck source=../brew-tap/lib.sh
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

messy=$'\n  MIT \t Apache-2.0\r\n'
normalize_lists messy
check_eq "a list loses its blank lines, repeats and ends" "[$messy]" "[MIT Apache-2.0]"
check_eq "version of a tag" "$(version_of_tag v1.2.3)" 1.2.3
check_no "a tag without v has no version" version_of_tag 1.2.3
check_ok "formula name" is_formula_name tmxr
check_ok "formula name with a hyphen and digits" is_formula_name foo-bar2
check_no "formula name with a capital" is_formula_name Tmxr
check_no "formula name starting with a digit" is_formula_name 1tmxr
check_no "formula name starting with a hyphen" is_formula_name -tmxr
check_no "formula name with two hyphens" is_formula_name a--b
check_no "formula name with an underscore" is_formula_name a_b
check_no "formula name with a slash" is_formula_name a/b
check_no "empty formula name" is_formula_name ""
check_eq "class of a name" "$(class_of tmxr)" Tmxr
check_eq "class of a hyphenated name" "$(class_of foo-bar)" FooBar
check_eq "class of a name with digits" "$(class_of a1-b2)" A1B2
check_ok "plain version" is_release_version 1.2.3
check_ok "version with a plus and an underscore" is_release_version 1.2.3_rc1+git
check_no "hyphenated version" is_release_version 1.2.3-rc1
check_no "version with a quote" is_release_version '1.2"3'
check_no "empty version" is_release_version ""
check_ok "formula text with a hash" is_formula_text 'A C# editor'
check_no "formula text with an interpolation" is_formula_text 'a #{b}'
check_no "formula text with an instance variable interpolation" is_formula_text 'a #@b'
check_no "formula text with a quote" is_formula_text 'a "b"'
check_no "formula text with a dollar" is_formula_text "a \$b"
check_no "empty formula text" is_formula_text ""
check_ok "licence identifier" is_license_id Apache-2.0
check_no "licence with a quote" is_license_id "MIT'"
check_ok "default asset pattern" is_asset_pattern '{NAME}-v{VERSION}-{TARGET}.tar.gz'
check_ok "asset pattern without a name" is_asset_pattern 'buffr-{VERSION}-{TARGET}.tar.gz'
check_no "asset pattern without a target" is_asset_pattern '{NAME}-v{VERSION}.tar.gz'
check_no "asset pattern with an architecture and no target" is_asset_pattern '{NAME}-v{VERSION}-{ARCH}.tar.gz'
check_no "asset pattern without a version" is_asset_pattern '{NAME}-{TARGET}.tar.gz'
check_no "asset pattern with a slash" is_asset_pattern '../{NAME}-{VERSION}-{TARGET}'
check_eq "asset name" "$(expand_asset '{NAME}-v{VERSION}-{TARGET}.tar.gz' tmxr 1.2.3 aarch64-apple-darwin)" tmxr-v1.2.3-aarch64-apple-darwin.tar.gz
check_ok "the macOS targets" is_target_list "aarch64-apple-darwin x86_64-apple-darwin"
check_ok "all four targets" is_target_list "aarch64-apple-darwin x86_64-apple-darwin aarch64-unknown-linux-gnu x86_64-unknown-linux-gnu"
check_ok "one target is a list" is_target_list aarch64-apple-darwin
check_no "no target" is_target_list ""
check_no "an unknown target" is_target_list "x86_64-pc-windows-msvc"
check_no "a repeated target" is_target_list "aarch64-apple-darwin aarch64-apple-darwin"
check_ok "both architectures of macOS" targets_cover_both_arches "aarch64-apple-darwin x86_64-apple-darwin"
check_ok "both architectures of Linux, in the other order" targets_cover_both_arches "x86_64-unknown-linux-gnu aarch64-unknown-linux-gnu"
check_no "one architecture of macOS" targets_cover_both_arches aarch64-apple-darwin
check_no "both of macOS and one of Linux" targets_cover_both_arches "aarch64-apple-darwin x86_64-apple-darwin x86_64-unknown-linux-gnu"
check_ok "Apple Silicon macOS alone covers its architectures" targets_cover_arches aarch64-apple-darwin
check_ok "both architectures of macOS cover them" targets_cover_arches "x86_64-apple-darwin aarch64-apple-darwin"
check_ok "all four targets cover them" targets_cover_arches "aarch64-apple-darwin x86_64-apple-darwin aarch64-unknown-linux-gnu x86_64-unknown-linux-gnu"
check_ok "Apple Silicon macOS and both of Linux cover them" targets_cover_arches "aarch64-apple-darwin aarch64-unknown-linux-gnu x86_64-unknown-linux-gnu"
check_no "Intel macOS alone" targets_cover_arches x86_64-apple-darwin
check_no "aarch64 Linux alone" targets_cover_arches aarch64-unknown-linux-gnu
check_no "x86_64 Linux alone" targets_cover_arches x86_64-unknown-linux-gnu
check_no "both of macOS and one of Linux cover them" targets_cover_arches "aarch64-apple-darwin x86_64-apple-darwin x86_64-unknown-linux-gnu"
check_eq "Homebrew's name for aarch64" "$(brew_arch_of aarch64-apple-darwin)" arm64
check_eq "Homebrew's name for x86_64" "$(brew_arch_of x86_64-apple-darwin)" x86_64
check_eq "OS of a macOS target" "$(target_os aarch64-apple-darwin)" macos
check_eq "OS of a Linux target" "$(target_os x86_64-unknown-linux-gnu)" linux
check_eq "arm" "$(target_cpu aarch64-unknown-linux-gnu)" arm
check_eq "intel" "$(target_cpu x86_64-apple-darwin)" intel
check_eq "placeholder of aarch64 macOS" "$(placeholder_of aarch64-apple-darwin)" SHA256_AARCH64_DARWIN
check_eq "placeholder of x86_64 macOS" "$(placeholder_of x86_64-apple-darwin)" SHA256_X86_64_DARWIN
check_eq "placeholder of aarch64 Linux" "$(placeholder_of aarch64-unknown-linux-gnu)" SHA256_AARCH64_LINUX
check_eq "placeholder of x86_64 Linux" "$(placeholder_of x86_64-unknown-linux-gnu)" SHA256_X86_64_LINUX
check_no "doc-binaries that the package installs" doc_binaries_problem "a b" "c b a"
check_eq "a doc binary the package does not install" "$(doc_binaries_problem "a b" "a bc")" \
  "completions and man run 'b' from the tarball (doc-binaries, by default the name), but binaries does not install it"
check_eq "a doc binary listed twice" "$(doc_binaries_problem "a b a" "a b")" "doc-binaries lists 'a' twice"
check_eq "a doc binary with a slash" "$(doc_binaries_problem ../a ../a)" "'../a' is not a valid binary name in doc-binaries"
check_eq "checksum for a target" "$(checksum_for aarch64-apple-darwin 'x86_64-apple-darwin=aa aarch64-apple-darwin=bb')" bb
check_no "no checksum for a missing target" checksum_for aarch64-apple-darwin 'x86_64-apple-darwin=aa'

sum=$(printf 'x' | sha256sum | cut -d' ' -f1)
printf '%s  some-file.tar.gz\n' "$sum" >"$scratch/good.sha256"
check_eq "checksum of a .sha256 file" "$(checksum_of_file "$scratch/good.sha256")" "$sum"
: >"$scratch/empty.sha256"
check_no "an empty .sha256 file has no checksum" checksum_of_file "$scratch/empty.sha256"
printf '<html>Not Found</html>\n' >"$scratch/html.sha256"
check_no "an error page has no checksum" checksum_of_file "$scratch/html.sha256"

# The url and sha256 pairs of a formula, in file order.
printf '%s\n' '  on_arm do' '    url "https://x/a"' '    sha256 "aa"' '  end' '  head do' '    url "https://x/b"' '  end' \
  '    url "https://x/c"' '    sha256 "cc"' '    sha256 "dd"' >"$scratch/pairs.rb"
check_eq "url and sha256 pairs" "$(formula_pairs "$scratch/pairs.rb" | tr '\n' '|')" 'any arm https://x/a aa|any any https://x/b -|any any https://x/c cc|any any - dd|'
printf '    url "https://x/#{version}/a.tar.gz"\n    sha256 "aa"\n' >"$scratch/interp.rb"
check_eq "an interpolated url is read as written" "$(formula_pairs "$scratch/interp.rb")" 'any any https://x/#{version}/a.tar.gz aa'
# Where a url sits: its OS block, and the CPU of its on_arm or if branch, with
# a heredoc and a comment that look like blocks in the way.
printf '%s\n' 'class X < Formula' '  # a comment that ends in do' '  # a comment that opens a heredoc, <<~NOPE' '  on_macos do # a trailing comment, end' '    if Hardware::CPU.arm?' '      url "https://x/ma"' \
  '      sha256 "1"' '    else' '      url "https://x/mi"' '      sha256 "2"' '    end' '  end' '  on_linux do' '    on_intel do' \
  '      url "https://x/li"' '      sha256 "3"' '    end' '    on_arm do' '      url "https://x/la"' '      sha256 "4"' '    end' '  end' \
  '  def caveats' "    <<~'EOS'" '      if x do' '    EOS' '  end' '  url "https://x/top"' '  sha256 "5"' 'end' >"$scratch/context.rb"
check_eq "where each url sits" "$(formula_pairs "$scratch/context.rb" | tr '\n' '|')" \
  'macos arm https://x/ma 1|macos intel https://x/mi 2|linux intel https://x/li 3|linux arm https://x/la 4|any any https://x/top 5|'
printf '%s\n' 'if Hardware::CPU.arm?' '  url "https://x/a"' '  sha256 "1"' 'elsif x' '  url "https://x/b"' '  sha256 "2"' 'end' >"$scratch/elsif.rb"
check_eq "an elsif swaps the CPU like else" "$(formula_pairs "$scratch/elsif.rb" | tr '\n' '|')" 'any arm https://x/a 1|any intel https://x/b 2|'
# The else after an elsif is the opposite of the if, not of the elsif: the
# aarch64 url in it must not read as arm.
printf '%s\n' 'if Hardware::CPU.arm?' '  url "https://x/a"' '  sha256 "1"' 'elsif x' '  url "https://x/b"' '  sha256 "2"' \
  'else' '  url "https://x/c"' '  sha256 "3"' 'end' >"$scratch/elsif-else.rb"
check_eq "an else after an elsif is the opposite of the if" "$(formula_pairs "$scratch/elsif-else.rb" | tr '\n' '|')" \
  'any arm https://x/a 1|any intel https://x/b 2|any intel https://x/c 3|'

# --- the generated formula against tmxr's own template ---
sum_aarch64_darwin=1111111111111111111111111111111111111111111111111111111111111111
sum_x86_64_darwin=2222222222222222222222222222222222222222222222222222222222222222
sum_aarch64_linux=3333333333333333333333333333333333333333333333333333333333333333
sum_x86_64_linux=4444444444444444444444444444444444444444444444444444444444444444
mac_targets="aarch64-apple-darwin x86_64-apple-darwin"
linux_targets="aarch64-unknown-linux-gnu x86_64-unknown-linux-gnu"
mac_sums="aarch64-apple-darwin=$sum_aarch64_darwin x86_64-apple-darwin=$sum_x86_64_darwin"
linux_sums="aarch64-unknown-linux-gnu=$sum_aarch64_linux x86_64-unknown-linux-gnu=$sum_x86_64_linux"
pattern='{NAME}-v{VERSION}-{TARGET}.tar.gz'
tmxr_desc='Tmux-style terminal multiplexer for Linux, macOS and Windows'
# What a formula installs and says, not how it picks a url: the header fields,
# the install and test blocks without comments or blank lines, and the sorted
# url and sha256 pairs. tmxr's own template picks the url with on_arm and
# on_intel, which the generated formula does not use (Homebrew's style cops
# refuse url there), so the two differ in layout and must not in content.
# tmxr's template also passes `shells: [:bash, :zsh, :fish]`, which are
# generate_completions_from_executable's default shells, so the generated
# formula leaves it out (the FormulaAudit/RedundantGenerateCompletionsShells
# cop refuses it); the argument is dropped from the template's side here, and
# the installed completions are the same three. The generated formula also
# refuses an empty file, which tmxr's template does not: that check is left out
# here, and has its own below.
content_of() {
  grep -E '^  (desc|homepage|version|license|depends_on) ' "$1"
  sed -n '/^  def install$/,/^  end$/p;/^  test do$/,/^  end$/p' "$1" |
    sed -z 's/,\n *shells: \[:bash, :zsh, :fish\])/)/g' | sed '/^    \[$/,/^    end$/d' | grep -vE '^[[:space:]]*(#|$)'
  formula_pairs "$1" | cut -d' ' -f3- | sort
}
render_generated tmxr 1.2.3 "$tmxr_desc" https://github.com/kryptic-sh/tmxr MIT tmxr true true \
  kryptic-sh/tmxr "$pattern" "$mac_targets" "$mac_sums" >"$scratch/tmxr-generated"
render_template "$fixtures/tmxr/tmxr.rb.in" 1.2.3 "$mac_sums" >"$scratch/tmxr-template"
content_of "$scratch/tmxr-generated" >"$scratch/tmxr-generated.code"
content_of "$scratch/tmxr-template" >"$scratch/tmxr-template.code"
[ "$(wc -l <"$scratch/tmxr-template.code")" -gt 12 ] || fail "no content found in tmxr's template"
diff "$scratch/tmxr-template.code" "$scratch/tmxr-generated.code" >"$out" ||
  fail "tmxr: the generated formula differs from the template's"
echo "ok: tmxr's generated formula installs what its template does, filled"
# The comparison must be able to fail: leaving the man page out has to show.
render_generated tmxr 1.2.3 "$tmxr_desc" https://github.com/kryptic-sh/tmxr MIT tmxr true false \
  kryptic-sh/tmxr "$pattern" "$mac_targets" "$mac_sums" >"$scratch/no-man"
content_of "$scratch/no-man" >"$scratch/no-man.code"
check_no "the comparison notices a missing man page" diff "$scratch/tmxr-template.code" "$scratch/no-man.code"
# And so must a wrong checksum.
render_generated tmxr 1.2.3 "$tmxr_desc" https://github.com/kryptic-sh/tmxr MIT tmxr true true \
  kryptic-sh/tmxr "$pattern" "$mac_targets" "aarch64-apple-darwin=$sum_x86_64_darwin x86_64-apple-darwin=$sum_aarch64_darwin" >"$scratch/swapped"
content_of "$scratch/swapped" >"$scratch/swapped.code"
check_no "the comparison notices swapped checksums" diff "$scratch/tmxr-template.code" "$scratch/swapped.code"
# The generated formula keeps url and sha256 out of on_arm and on_intel.
if grep -qE '^[[:space:]]*on_(arm|intel) do' "$scratch/tmxr-generated"; then fail "the generated formula has an on_arm or on_intel block"; fi
echo "ok: the generated formula picks its url with Hardware::CPU.arm?"
check_eq "tmxr generated: each url sits under its CPU" "$(formula_pairs "$scratch/tmxr-generated" | cut -d' ' -f1,2 | tr '\n' '|')" 'any arm|any intel|'

has() { grep -qxF -- "$2" "$1" || fail "$(basename "$1") lacks the line: $2"; }
lacks() { if grep -qF -- "$2" "$1"; then fail "$(basename "$1") has: $2"; fi; }
has "$scratch/tmxr-generated" 'class Tmxr < Formula'
has "$scratch/tmxr-generated" '  depends_on :macos'

# What install does for completions and man pages, line for line; the formula
# itself is run by tests/brew-tap-install.sh, with a real Homebrew.
# install_docs_of <completions> <man> [<doc-binaries>]
install_docs_of() {
  render_generated tmxr 1.2.3 "$tmxr_desc" https://x.invalid MIT "tmxr tmxr-sync" "$1" "$2" \
    kryptic-sh/tmxr "$pattern" aarch64-apple-darwin "aarch64-apple-darwin=$sum_aarch64_darwin" "${3:-}" >"$scratch/docs.rb"
  sed -n '/^  def install$/,/^  end$/p' "$scratch/docs.rb" | sed '1d;$d' | grep -vE '^    (#|bin\.install )' || true
}
check_eq "neither completions nor man pages" "$(install_docs_of false false)" ""
check_eq "completions and man of one binary, none of them empty" "$(install_docs_of true true)" \
  '    generate_completions_from_executable(bin/"tmxr", "--completions")
    (man1/"tmxr.1").write Utils.safe_popen_read(bin/"tmxr", "--man")
    [
      bash_completion/"tmxr",
      zsh_completion/"_tmxr",
      fish_completion/"tmxr.fish",
      man1/"tmxr.1",
    ].each do |file|
      raise "#{file} is empty" unless file.size?
    end'
check_eq "man of two binaries" "$(install_docs_of false true "tmxr tmxr-sync")" \
  '    (man1/"tmxr.1").write Utils.safe_popen_read(bin/"tmxr", "--man")
    (man1/"tmxr-sync.1").write Utils.safe_popen_read(bin/"tmxr-sync", "--man")
    [
      man1/"tmxr.1",
      man1/"tmxr-sync.1",
    ].each do |file|
      raise "#{file} is empty" unless file.size?
    end'
check_eq "every page of two binaries" "$(install_docs_of false dir $'tmxr\ntmxr-sync')" \
  '    %w[tmxr tmxr-sync].each do |binary|
      man_dir = buildpath/"man-dir"/binary
      man_dir.mkpath
      system bin/binary, "--man-dir", man_dir
      raise "#{binary}: --man-dir wrote no #{binary}.1" unless (man_dir/"#{binary}.1").size?

      man_dir.children.sort.each do |page|
        file = page.basename.to_s
        section = file[/\A[^.].*\.([1-9])\z/m, 1]
        is_page = page.file? && !page.symlink? && page.size?
        raise "#{binary}: --man-dir wrote '"'#{file}'"', which is not a man page" if section.nil? || !is_page

        section_dir = man/"man#{section}"
        if (section_dir/file).exist?
          raise "#{binary}: --man-dir wrote '"'#{file}'"', which another binary already installed"
        end

        section_dir.install page
      end
    end'

# A Linux-only release, a release for both, and several licences.
render_generated hjkl 0.9.0 'An editor' https://hjkl.kryptic.sh/ 'MIT Apache-2.0' "hjkl hjkl-extra" false false \
  kryptic-sh/hjkl 'hjkl-{VERSION}-{TARGET}.tgz' "$linux_targets" "$linux_sums" >"$scratch/hjkl-linux"
has "$scratch/hjkl-linux" '  homepage "https://hjkl.kryptic.sh/"'
has "$scratch/hjkl-linux" '  license any_of: ["MIT", "Apache-2.0"]'
has "$scratch/hjkl-linux" '  depends_on :linux'
has "$scratch/hjkl-linux" '    url "https://github.com/kryptic-sh/hjkl/releases/download/v0.9.0/hjkl-0.9.0-aarch64-unknown-linux-gnu.tgz"'
has "$scratch/hjkl-linux" "    sha256 \"$sum_x86_64_linux\""
has "$scratch/hjkl-linux" '    bin.install "hjkl-extra"'
lacks "$scratch/hjkl-linux" 'macos'
lacks "$scratch/hjkl-linux" 'darwin'
lacks "$scratch/hjkl-linux" '--completions'
lacks "$scratch/hjkl-linux" '--man'
render_generated hjkl 0.9.0 'An editor' https://x.invalid MIT hjkl false false kryptic-sh/hjkl \
  "$pattern" "$mac_targets $linux_targets" "$mac_sums $linux_sums" >"$scratch/hjkl-all"
has "$scratch/hjkl-all" '  on_macos do'
has "$scratch/hjkl-all" '  on_linux do'
has "$scratch/hjkl-all" '    if Hardware::CPU.arm?'
check_eq "both OSes: each url sits under its OS and CPU" "$(formula_pairs "$scratch/hjkl-all" | cut -d' ' -f1,2 | tr '\n' '|')" \
  'macos arm|macos intel|linux arm|linux intel|'
has "$scratch/hjkl-all" '      sha256 "'"$sum_aarch64_linux"'"'
has "$scratch/hjkl-all" '  license "MIT"'
lacks "$scratch/hjkl-all" 'depends_on'
# The branches come in a fixed order, aarch64 then x86_64, whatever the order
# of targets.
render_generated hjkl 0.9.0 'An editor' https://x.invalid MIT hjkl false false kryptic-sh/hjkl \
  "$pattern" "x86_64-unknown-linux-gnu x86_64-apple-darwin aarch64-unknown-linux-gnu aarch64-apple-darwin" \
  "$mac_sums $linux_sums" >"$scratch/hjkl-shuffled"
check_eq "branches are in a fixed order" "$(formula_pairs "$scratch/hjkl-shuffled" | cut -d' ' -f1-2 | tr '\n' '|')" \
  'macos arm|macos intel|linux arm|linux intel|'
# A newline-separated list is the whole list, not its first line.
render_generated hjkl 0.9.0 'An editor' https://x.invalid $'MIT\nApache-2.0' $'hjkl\nhjkl-extra' false false kryptic-sh/hjkl \
  "$pattern" "$mac_targets $linux_targets" "$mac_sums $linux_sums" >"$scratch/hjkl-lines"
has "$scratch/hjkl-lines" '  license any_of: ["MIT", "Apache-2.0"]'
has "$scratch/hjkl-lines" '    bin.install "hjkl-extra"'
echo "ok: generated formulas for Linux, for both OSes, and with several licences"
# A release for Apple Silicon alone: its one url, version and sha256 in the
# header, in brew style's order, and no branch.
render_generated tmxr 1.2.3 "$tmxr_desc" https://github.com/kryptic-sh/tmxr MIT tmxr true true \
  kryptic-sh/tmxr "$pattern" aarch64-apple-darwin "aarch64-apple-darwin=$sum_aarch64_darwin" >"$scratch/tmxr-arm"
check_eq "Apple Silicon alone: the header" "$(sed -n '/^  homepage /,/^  license /p' "$scratch/tmxr-arm" | tr '\n' '|')" \
  '  homepage "https://github.com/kryptic-sh/tmxr"|  url "https://github.com/kryptic-sh/tmxr/releases/download/v1.2.3/tmxr-v1.2.3-aarch64-apple-darwin.tar.gz"|  version "1.2.3"|  sha256 "'"$sum_aarch64_darwin"'"|  license "MIT"|'
check_eq "Apple Silicon alone: the url sits in no branch" "$(formula_pairs "$scratch/tmxr-arm" | cut -d' ' -f1,2)" 'any any'
has "$scratch/tmxr-arm" '  depends_on arch: :arm64'
has "$scratch/tmxr-arm" '  depends_on :macos'
lacks "$scratch/tmxr-arm" 'x86_64'
lacks "$scratch/tmxr-arm" 'Hardware::CPU'
# It installs and tests what the formula for both does.
diff <(sed -n '/^  def install$/,$p' "$scratch/tmxr-generated") <(sed -n '/^  def install$/,$p' "$scratch/tmxr-arm") >"$out" ||
  fail "Apple Silicon alone: the install and test blocks differ from the formula for both"
echo "ok: a generated formula for Apple Silicon alone"

# The checks in build.sh read a formula's url and sha256 lines; the ones it
# writes for every OS layout have to be readable by them.
for layout in hjkl-linux hjkl-all tmxr-generated tmxr-arm; do
  [ "$(formula_pairs "$scratch/$layout" | grep -c ' [0-9a-f]\{64\}$')" -eq "$(grep -c 'url "' "$scratch/$layout")" ] ||
    fail "$layout: a url has no sha256 right after it"
done
echo "ok: every generated url is followed by its sha256"

printf '%s\n' 'version "{VERSION}"' 'sha256 "{SHA256_AARCH64_DARWIN}"' 'sha256 "{SHA256_X86_64_DARWIN}"' \
  '  assert_match version.to_s, shell_output("#{bin}/x --version #{HOMEBREW_PREFIX}")' >"$scratch/t.in"
render_template "$scratch/t.in" 9.9.9 "$mac_sums" >"$scratch/t.out"
has "$scratch/t.out" 'version "9.9.9"'
has "$scratch/t.out" "sha256 \"$sum_aarch64_darwin\""
check_ok "a filled template has no placeholder left, and Ruby interpolations are not placeholders" unfilled_formula_placeholders "$scratch/t.out"
printf 'sha256 "%s"\n' '{SHA256_RISCV64_DARWIN}' >"$scratch/bad.out"
check_no "an unknown placeholder is found" unfilled_formula_placeholders "$scratch/bad.out"
# A Linux placeholder is left unfilled when the targets are the macOS ones.
printf 'sha256 "%s"\n' '{SHA256_AARCH64_LINUX}' >"$scratch/linux.in"
render_template "$scratch/linux.in" 9.9.9 "$mac_sums" >"$scratch/linux.out"
check_no "a Linux placeholder is left when targets are the macOS ones" unfilled_formula_placeholders "$scratch/linux.out"

# --- the release's .sha256 files, from a local server ---
port=$(python3 -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')
python3 -m http.server "$port" --bind 127.0.0.1 --directory "$fixtures/assets" >"$scratch/server.log" 2>&1 &
server_pid=$!
for _ in $(seq 50); do
  curl -fsS -o /dev/null "http://127.0.0.1:${port}/" 2>/dev/null && break
  sleep 0.1
done
curl -fsS -o /dev/null "http://127.0.0.1:${port}/" || fail "the local server did not start"

# --- the build's refusals, which stop before brew style runs ---
mkdir "$scratch/cwd" "$scratch/bin" "$scratch/runner"
# A brew that records how it was called, and fails when told to.
cat >"$scratch/bin/brew" <<SHIM
#!/usr/bin/env bash
{
  echo "args: \$*"
  echo "auto-update: \${HOMEBREW_NO_AUTO_UPDATE:-}"
  echo "formula-exists: \$([ -f "\${2:-}" ] && echo yes || echo no)"
} >>"$scratch/brew-calls"
[ -z "\${BREW_SHIM_FAIL:-}" ] || { echo "Error: offenses detected"; exit 1; }
SHIM
chmod +x "$scratch/bin/brew"

run_build() {
  : >"$scratch/outputs"
  (cd "$scratch/cwd" && env PATH="$scratch/bin:$PATH" RUNNER_TEMP="$scratch/runner" \
    INPUT_NAME=fixtool INPUT_WORKING_DIRECTORY="$crates/single" INPUT_TAG=v1.0.0 \
    INPUT_DESCRIPTION="Fixture tool for the brew-tap action" \
    INPUT_LICENSE=MIT INPUT_ASSET='{NAME}-v{VERSION}-{TARGET}.tar.gz' INPUT_DRY_RUN=true \
    INPUT_TARGETS="$mac_targets" GITHUB_REPOSITORY=kryptic-sh/actions \
    BREW_TAP_TEST_BASE_URL="http://127.0.0.1:${port}" BREW_TAP_TEST_BREW="$scratch/bin/brew" \
    GITHUB_OUTPUT="$scratch/outputs" "$@" bash "$action/build.sh") >"$out" 2>&1
}
expect_fail() {
  local what="$1" fragment="$2"
  shift 2
  if run_build "$@"; then fail "$what: expected failure"; fi
  grep -qF -- "$fragment" "$out" || fail "$what: failed, but without '${fragment}'"
  echo "ok: $what"
}

expect_fail "bad dry-run flag" "dry-run must be 'true' or 'false'" INPUT_DRY_RUN=yes
expect_fail "bad completions flag" "completions must be 'true' or 'false'" INPUT_COMPLETIONS=1
expect_fail "bad man flag" "man must be 'true', 'false' or 'dir', got 'on'" INPUT_MAN=on
expect_fail "repository that is not owner/name" "is not owner/name" GITHUB_REPOSITORY=fixtool
expect_fail "name with a slash" "is not a formula name" INPUT_NAME=a/b
expect_fail "name with a capital" "is not a formula name" INPUT_NAME=Fixtool
expect_fail "no target" "targets '' must be" INPUT_TARGETS=
expect_fail "an unknown target" "must be aarch64 and x86_64 with apple-darwin or unknown-linux-gnu" \
  INPUT_TARGETS="aarch64-apple-darwin riscv64-apple-darwin"
expect_fail "a repeated target" "must be aarch64 and x86_64 with apple-darwin or unknown-linux-gnu" \
  INPUT_TARGETS="aarch64-apple-darwin aarch64-apple-darwin"
arch_rule="must hold aarch64 for each OS it names, and x86_64 as well for Linux"
expect_fail "Intel macOS alone" "$arch_rule" INPUT_TARGETS=x86_64-apple-darwin
expect_fail "one architecture of Linux" "$arch_rule" INPUT_TARGETS=aarch64-unknown-linux-gnu
expect_fail "Intel Linux alone" "$arch_rule" INPUT_TARGETS=x86_64-unknown-linux-gnu
expect_fail "both of one OS and one of another" "$arch_rule" INPUT_TARGETS="$mac_targets aarch64-unknown-linux-gnu"
expect_fail "Apple Silicon macOS beside Linux" "lists macOS for aarch64 alone beside Linux" \
  INPUT_TARGETS="aarch64-apple-darwin $linux_targets"
expect_fail "asset without a target" "must be a file name with {VERSION} and {TARGET}" INPUT_ASSET='{NAME}-v{VERSION}.tar.gz'
expect_fail "asset with an architecture and no target" "must be a file name with {VERSION} and {TARGET}" \
  INPUT_ASSET='{NAME}-v{VERSION}-{ARCH}.tar.gz'
expect_fail "real run on a tag without v" "does not start with 'v'" INPUT_DRY_RUN=false INPUT_TAG=1.0.0
expect_fail "real run on a tag without v whose version matches" "does not start with 'v'" \
  INPUT_DRY_RUN=false INPUT_TAG=1.0.0 INPUT_VERSION=1.0.0
expect_fail "real run on an empty tag" "does not start with 'v'" INPUT_DRY_RUN=false INPUT_TAG=
expect_fail "version that is not the tag's" "is not the tag 'v1.0.0'" INPUT_DRY_RUN=false INPUT_VERSION=2.0.0
expect_fail "hyphenated tag" "is not a formula version" INPUT_TAG=v1.0.0-rc1
expect_fail "dry run with no tag and no version" "set version" INPUT_TAG=main
expect_fail "missing template" "template '$scratch/nope.rb.in' does not exist" INPUT_TEMPLATE="$scratch/nope.rb.in"
# The bare fixture crate has no description, authors or license.
bare=("INPUT_WORKING_DIRECTORY=$crates/workspace" INPUT_PACKAGE=bare)
expect_fail "no description in the input or Cargo" \
  "description is not set: pass the description input, or add \`description\` to bare's Cargo.toml" \
  "${bare[@]}" INPUT_DESCRIPTION=
expect_fail "description with a dollar" "description has a quote" $'INPUT_DESCRIPTION=A $(b)'
expect_fail "description with an interpolation" "description has a quote" 'INPUT_DESCRIPTION=A #{b}'
# Homebrew's rules for desc, each named, in desc_helper.rb's order.
desc_rule() { expect_fail "a description that $1" "breaks Homebrew's rules for desc: $2" "INPUT_DESCRIPTION=$3"; }
desc_rule "starts with a space" "it must not start with whitespace" " Fixture tool"
desc_rule "ends with a space" "it must not end with whitespace" "Fixture tool "
desc_rule "says command line" 'it must spell "command line" as "command-line"' "Fixture command line tool"
desc_rule "says commandline" 'it must spell "commandline" as "command-line"' "Commandline fixture"
desc_rule "starts with A" "it must not start with an article (A, An, The)" "A fixture tool"
desc_rule "starts with An" "it must not start with an article" "An odd tool"
desc_rule "starts with The" "it must not start with an article" "The fixture tool"
desc_rule "starts lower-case" "it must start with a capital letter" "fixture tool"
desc_rule "starts with a lower-case word Homebrew does not list" "it must start with a capital letter" "macos tool"
desc_rule "starts with the formula's name" "it must not start with the formula name, fixtool" "Fixtool does things"
desc_rule "is the formula's name" "it must not start with the formula name" "Fixtool"
desc_rule "starts with the name and a hyphen" "it must not start with the formula name" "Fixtool-style tool"
desc_rule "spells the name with a space in it" "it must not start with the formula name" "Fix tool kit"
desc_rule "ends with a full stop" "it must not end with a full stop" "Fixture tool."
desc_rule "is too long" "it must be at most 80 characters, and is 81" "F$(printf 'x%.0s' $(seq 80))"
# A hyphenated formula name matches with or without its hyphens, or with spaces.
for desc in "Foo-bar tool" "Foobar tool" "Foo bar tool" "FOO-BAR" "Fo-ob ar tool"; do
  [ "$(desc_rule_broken "$desc" foo-bar)" = "it must not start with the formula name, foo-bar" ] ||
    fail "'${desc}' was not refused as starting with foo-bar"
done
echo "ok: a hyphenated formula name is found in each spelling"
# What Homebrew allows: a word that only begins with an article or the name,
# a listed lower-case first word, "etc." at the end, command-line, and exactly
# the longest length.
for desc in "Another tool" "Theming tool" "Fixtools for fixtures" "F$(printf 'x%.0s' $(seq 79))" \
  "Tool for macOS" "macOS menu bar tool" "iOS simulator helper" "iPhone backup tool" \
  "Tools for files, folders, etc." "Fixture command-line tool"; do
  desc_rule_broken "$desc" fixtool >/dev/null && fail "'${desc}' was refused"
done
desc_rule_broken "Foobarbaz tool" foo-bar >/dev/null && fail "'Foobarbaz tool' was refused for foo-bar"
echo "ok: descriptions Homebrew allows pass"
expect_fail "homepage with a quote" "homepage has a quote" 'INPUT_HOMEPAGE=https://x.invalid/"y'
expect_fail "no license in the input or Cargo" \
  "license is not set: pass the license input, or add \`license\` to bare's Cargo.toml" \
  "${bare[@]}" INPUT_LICENSE=
expect_fail "a license file and no license" "has only \`license-file\`" \
  "INPUT_WORKING_DIRECTORY=$crates/workspace" INPUT_PACKAGE=license-file INPUT_LICENSE=
expect_fail "a package that is not in the workspace" "package 'nope' is not a member of the workspace" \
  INPUT_PACKAGE=nope
expect_fail "a real run whose Cargo version is not the tag's" \
  "fixtool's Cargo.toml has version '1.0.0', not the tag 'v2.0.0' without its 'v'" \
  INPUT_DRY_RUN=false INPUT_TAG=v2.0.0
# A dry run on another release warns and goes on, to the checksum v2.0.0 lacks.
expect_fail "a dry run whose Cargo version is not the tag's" \
  "::warning::fixtool's Cargo.toml has version '1.0.0', not the tag 'v2.0.0'" INPUT_TAG=v2.0.0
grep -qF "does not start with a SHA-256" "$out" || fail "the dry run stopped at the version, not the checksum"
# A template needs only the values it holds.
expect_fail "a template with a description placeholder, and no description" "description is not set" \
  "${bare[@]}" INPUT_DESCRIPTION= INPUT_TARGETS=aarch64-apple-darwin \
  INPUT_TEMPLATE="$fixtures/template-metadata/fixtool.rb.in"
expect_fail "a template's description that breaks Homebrew's rules" "breaks Homebrew's rules for desc" \
  INPUT_DESCRIPTION="the fixture" INPUT_TARGETS=aarch64-apple-darwin \
  INPUT_TEMPLATE="$fixtures/template-metadata/fixtool.rb.in"
expect_fail "bad license" "is not an SPDX identifier" "INPUT_LICENSE=MIT'x"
expect_fail "binary with a slash" "not a valid binary name" INPUT_BINARIES=../x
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
expect_fail "a test base URL that is not local" "must be an http://127.0.0.1 or http://localhost URL" \
  BREW_TAP_TEST_BASE_URL=https://example.com
expect_fail "no brew" "brew is not installed (looked for '$scratch/nope')" BREW_TAP_TEST_BREW="$scratch/nope"
expect_fail "a release with no checksums" "could not download" INPUT_TAG=v9.9.9
expect_fail "a release with no Linux checksum" \
  "could not download http://127.0.0.1:${port}/fixtool-v5.0.0-aarch64-unknown-linux-gnu.tar.gz.sha256" \
  INPUT_TAG=v5.0.0 "INPUT_TARGETS=$mac_targets $linux_targets"
expect_fail "an empty checksum" "does not start with a SHA-256" INPUT_TAG=v2.0.0
expect_fail "an error page for a checksum" "does not start with a SHA-256" INPUT_TAG=v3.0.0
expect_fail "a template without a placeholder for a listed target" \
  "has no {SHA256_X86_64_DARWIN}, but targets lists x86_64-apple-darwin" \
  INPUT_TEMPLATE="$fixtures/template-noplaceholder/fixtool.rb.in"
expect_fail "a template with a placeholder for an unlisted target" \
  "has {SHA256_AARCH64_LINUX}, but targets does not list aarch64-unknown-linux-gnu" \
  INPUT_TEMPLATE="$fixtures/template-all/fixtool.rb.in"
expect_fail "a template for both macOS targets, for Apple Silicon alone" \
  "has {SHA256_X86_64_DARWIN}, but targets does not list x86_64-apple-darwin" \
  INPUT_TARGETS=aarch64-apple-darwin INPUT_TEMPLATE="$fixtures/template/fixtool.rb.in"
expect_fail "a template with a hard-coded Intel download, for Apple Silicon alone" \
  "the formula downloads fixtool-v1.0.0-x86_64-apple-darwin.tar.gz, but targets does not list x86_64-apple-darwin" \
  INPUT_TARGETS=aarch64-apple-darwin INPUT_TEMPLATE="$fixtures/template-noplaceholder/fixtool.rb.in"
expect_fail "unfilled template placeholder" "unfilled placeholder" INPUT_TEMPLATE="$fixtures/template-bad/fixtool.rb.in"
expect_fail "a template for another class" "does not declare exactly one 'class Fixtool < Formula'" \
  INPUT_TEMPLATE="$fixtures/template-badclass/fixtool.rb.in"
expect_fail "a template with no version line" "must have exactly one version \"...\" line, it has 0" \
  INPUT_TEMPLATE="$fixtures/template-noversion/fixtool.rb.in"
expect_fail "a template with a hard-coded version" "the formula's version '0.0.1' is not the release's '1.0.0'" \
  INPUT_TEMPLATE="$fixtures/template-stale/fixtool.rb.in"
expect_fail "a template with a third url" "the formula has 3 url and sha256 pairs, but targets lists 2" \
  INPUT_TEMPLATE="$fixtures/template-extraurl/fixtool.rb.in"
expect_fail "a template whose url names another file" \
  "the formula does not download fixtool-v1.0.0-aarch64-apple-darwin.tar.gz" \
  INPUT_TEMPLATE="$fixtures/template-wrongurl/fixtool.rb.in"
expect_fail "a template with the arm and intel downloads swapped" \
  "the url for fixtool-v1.0.0-aarch64-apple-darwin.tar.gz is not under its own branch: it sits under os 'any' and cpu 'intel', want os 'macos' and cpu 'arm'" \
  INPUT_TEMPLATE="$fixtures/template-swapped/fixtool.rb.in"
# The only target's url sits in no branch, or Homebrew finds no URL on the
# machines the branch leaves out.
expect_fail "a template for Apple Silicon alone with its url in a CPU branch" \
  "it sits under os 'any' and cpu 'arm', want os 'any' and cpu 'any'" \
  INPUT_TARGETS=aarch64-apple-darwin INPUT_TEMPLATE="$fixtures/template-arm-branch/fixtool.rb.in"
expect_fail "a template for Apple Silicon alone with its url in on_macos" \
  "it sits under os 'macos' and cpu 'any', want os 'any' and cpu 'any'" \
  INPUT_TARGETS=aarch64-apple-darwin INPUT_TEMPLATE="$fixtures/template-arm-onmacos/fixtool.rb.in"
expect_fail "a template with a hard-coded checksum" \
  "the formula's sha256 for fixtool-v1.0.0-x86_64-apple-darwin.tar.gz is not its checksum from the release" \
  INPUT_TEMPLATE="$fixtures/template-nosum/fixtool.rb.in"
[ ! -e "$scratch/brew-calls" ] || fail "a refusal still ran brew: $(cat "$scratch/brew-calls")"
echo "ok: no refusal ran brew"
# brew style's own failure is a refusal too, after everything above passed.
expect_fail "offenses from brew style" "brew style found offenses in the formula" BREW_SHIM_FAIL=1
grep -qxF 'formula-exists: yes' "$scratch/brew-calls" || fail "brew style was not given a file that exists"
rm "$scratch/brew-calls"
# The checksums were fetched the way the docs say: curl -fsSL, with the URL of
# the release directory the test hook names.
run_build || fail "valid build"
grep -qF "Downloading http://127.0.0.1:${port}/fixtool-v1.0.0-aarch64-apple-darwin.tar.gz.sha256" "$out" ||
  fail "no download of the aarch64 checksum was logged"
grep -qE '(^|[^-])curl [^|]*-fsSL' "$action/build.sh" || fail "build.sh does not download with curl -fsSL"
if grep -E '(^|[^-a-z])curl ' "$action/build.sh" | grep -vq -- '-fsSL'; then fail "build.sh has a curl without -fsSL"; fi
# A template needs only the values it holds: the bare crate's missing
# description and license do not matter to one without their placeholders.
run_build "${bare[@]}" INPUT_DESCRIPTION= INPUT_LICENSE= INPUT_TEMPLATE="$fixtures/template/fixtool.rb.in" ||
  fail "a template without the missing values' placeholders"
echo "ok: a template without the missing values' placeholders"

# --- successful builds, each checked against literals ---
# The action's default targets, read from action.yml, as a caller who passes
# none gets them.
default_targets=$(awk '/^  targets:$/ { t = 1 } t && /^    default:/ { sub(/^    default: */, ""); print; exit }' "$action/action.yml")
check_eq "targets defaults to Apple Silicon macOS alone" "$default_targets" aarch64-apple-darwin
has_line() { grep -qxF -- "$2" "$1" || fail "$(basename "$1") lacks the line: $2"; }
# build_mode <generated|template|arm|template-arm|all-targets|all-targets-lines|
#   template-all|linux|cargo|template-cargo|template-inputs>
build_mode() {
  local mode="$1" verify="$1"
  rm -rf "$scratch/runner" && mkdir "$scratch/runner"
  : >"$scratch/brew-calls"
  case "$mode" in
    generated)
      run_build INPUT_BINARIES="fixtool fixtool-extra" INPUT_COMPLETIONS=true INPUT_MAN=true || fail "${mode} build"
      ;;
    template)
      run_build INPUT_TEMPLATE="$fixtures/template/fixtool.rb.in" || fail "${mode} build"
      ;;
    arm)
      run_build "INPUT_TARGETS=$default_targets" INPUT_BINARIES="fixtool fixtool-extra" INPUT_COMPLETIONS=true \
        INPUT_MAN=true || fail "${mode} build"
      ;;
    template-arm)
      run_build "INPUT_TARGETS=$default_targets" INPUT_TEMPLATE="$fixtures/template-arm/fixtool.rb.in" ||
        fail "${mode} build"
      ;;
    all-targets)
      run_build "INPUT_TARGETS=$mac_targets $linux_targets" "INPUT_LICENSE=MIT Apache-2.0" \
        INPUT_BINARIES="fixtool fixtool-extra" || fail "${mode} build"
      ;;
    all-targets-lines)
      verify=all-targets
      run_build "INPUT_TARGETS=aarch64-apple-darwin x86_64-apple-darwin"$'\n'"aarch64-unknown-linux-gnu"$'\t'"x86_64-unknown-linux-gnu" \
        "INPUT_LICENSE=MIT"$'\n'"Apache-2.0" "INPUT_BINARIES=fixtool"$'\n'"fixtool-extra" || fail "${mode} build"
      ;;
    template-all)
      verify=all-targets
      run_build "INPUT_TARGETS=$mac_targets $linux_targets" \
        INPUT_TEMPLATE="$fixtures/template-all/fixtool.rb.in" || fail "${mode} build"
      ;;
    linux)
      run_build "INPUT_TARGETS=$linux_targets" INPUT_BINARIES="fixtool" || fail "${mode} build"
      ;;
    cargo)
      # No metadata input at all, and the default targets: everything from the
      # workspace fixture crate.
      run_build "INPUT_TARGETS=$default_targets" "INPUT_WORKING_DIRECTORY=$crates/workspace" \
        INPUT_DESCRIPTION= INPUT_LICENSE= || fail "${mode} build"
      ;;
    template-cargo | template-inputs)
      if [ "$mode" = template-cargo ]; then
        run_build "INPUT_TARGETS=$default_targets" "INPUT_WORKING_DIRECTORY=$crates/workspace" \
          INPUT_DESCRIPTION= INPUT_LICENSE= INPUT_TEMPLATE="$fixtures/template-metadata/fixtool.rb.in" ||
          fail "${mode} build"
      else
        # The single crate's license is MIT: the inputs win over it, as given.
        # A placeholder in a value is the caller's text, not an unfilled one.
        run_build "INPUT_TARGETS=$default_targets" "INPUT_LICENSE=0BSD MIT" \
          "INPUT_DESCRIPTION=Fixture tool {HOMEPAGE} {OTHER}" \
          INPUT_HOMEPAGE=https://x.invalid/ INPUT_TEMPLATE="$fixtures/template-metadata/fixtool.rb.in" ||
          fail "${mode} build"
      fi
      verify=""
      formula="$scratch/runner/brew-tap-out/fixtool/Formula/fixtool.rb"
      if [ "$mode" = template-cargo ]; then
        has_line "$formula" '  desc "Fixture tool for the brew-tap action, from Cargo"'
        has_line "$formula" '  homepage "https://www.kryptic.sh/projects/fixtool/"'
        has_line "$formula" '  license any_of: ["MIT", "Apache-2.0"]'
      else
        has_line "$formula" '  desc "Fixture tool {HOMEPAGE} {OTHER}"'
        has_line "$formula" '  homepage "https://x.invalid/"'
        has_line "$formula" '  license any_of: ["0BSD", "MIT"]'
      fi
      has_line "$formula" '    bin.install "fixtool"'
      has_line "$formula" '    assert_match version.to_s, shell_output("#{bin}/fixtool --version")'
      ;;
  esac
  directory=$(sed -n 's/^directory=//p' "$scratch/outputs")
  [ "$directory" = "$scratch/runner/brew-tap-out/fixtool" ] || fail "${mode}: directory output is '${directory}'"
  if [ -n "$verify" ]; then
    "$root/tests/brew-tap-verify.sh" "$verify" "$directory" >"$out" 2>&1 || fail "${mode}: rendered files"
  else
    echo "checked the ${mode} formula's metadata lines" >"$out"
  fi
  grep -qxF "formula=$directory/Formula/fixtool.rb" "$scratch/outputs" || fail "${mode}: formula output"
  grep -qxF "name=fixtool" "$scratch/outputs" || fail "${mode}: name output"
  grep -qxF "version=1.0.0" "$scratch/outputs" || fail "${mode}: version output"
  # brew style ran once, on the formula under Formula/, with Homebrew's
  # self-update off.
  check_eq "${mode}: how brew was called" "$(cat "$scratch/brew-calls")" \
    "args: style $directory/Formula/fixtool.rb
auto-update: 1
formula-exists: yes"
  echo "ok: ${mode} build, $(cat "$out")"
}
build_mode generated
build_mode template
build_mode arm
build_mode template-arm
build_mode all-targets
build_mode all-targets-lines
build_mode template-all
build_mode linux
build_mode cargo
build_mode template-cargo
build_mode template-inputs
rm "$scratch/brew-calls"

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
    INPUT_SSH_KEY="$secret" INPUT_DRY_RUN=false BREW_DIRECTORY="$(output_of directory)" \
    BREW_NAME="$(output_of name)" BREW_VERSION="$(output_of version)" \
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
  rm -rf "$scratch/tap.git" && "$real_git" init --bare --quiet -b main "$scratch/tap.git"
}
remote_log() { "$real_git" -C "$scratch/tap.git" log --format=%s main; }
remote_files() { "$real_git" -C "$scratch/tap.git" ls-tree -r --name-only main | tr '\n' ' '; }

# A real run of the build, as a tagged release: the generated formula.
rm -rf "$scratch/runner" && mkdir "$scratch/runner"
run_build INPUT_DRY_RUN=false INPUT_COMPLETIONS=true INPUT_MAN=true || fail "real-run build"
new_remote
expect_push_fail "a bad dry-run flag" "dry-run must be" INPUT_DRY_RUN=yes BREW_TAP_TEST_REMOTE="$scratch/tap.git"
expect_push_fail "a missing directory" "is not a directory" BREW_DIRECTORY="$scratch/nope" BREW_TAP_TEST_REMOTE="$scratch/tap.git"
expect_push_fail "no name" "BREW_NAME and BREW_VERSION must be set" BREW_NAME= BREW_TAP_TEST_REMOTE="$scratch/tap.git"
expect_push_fail "no version" "BREW_NAME and BREW_VERSION must be set" BREW_VERSION= BREW_TAP_TEST_REMOTE="$scratch/tap.git"
expect_push_fail "a formula that was not rendered" "Formula/other.rb is not a file" BREW_NAME=other BREW_TAP_TEST_REMOTE="$scratch/tap.git"
expect_push_fail "no key" "ssh-key is empty" INPUT_SSH_KEY= BREW_TAP_TEST_REMOTE="$scratch/tap.git"
expect_push_fail "a key that is not a key" "is not a private key" INPUT_SSH_KEY=hunter2 BREW_TAP_TEST_REMOTE="$scratch/tap.git"
expect_push_fail "test checksums never reach the real tap" "refusing to push to the tap" \
  BREW_TAP_TEST_BASE_URL=http://127.0.0.1:1
expect_push_fail "an unstyled formula never reaches the real tap" "brew style did not run; refusing to push to the tap" \
  BREW_TAP_TEST_BREW="$scratch/bin/brew"
expect_push_fail "a test remote that is not a local directory" "must be the absolute path of a directory" \
  BREW_TAP_TEST_REMOTE=ssh://git@example.com/x.git
[ ! -e "$scratch/git-calls" ] || fail "a refusal still ran git clone"
[ -z "$(remote_log 2>/dev/null)" ] || fail "a refusal pushed"
echo "ok: no push refusal reached git"

run_push INPUT_DRY_RUN=true BREW_TAP_TEST_REMOTE="$scratch/tap.git" || fail "dry-run push"
check_eq "a dry run pushes nothing" "$(remote_log 2>/dev/null || true)" ""
check_eq "a dry run says so" "$(cat "$scratch/push-outputs")" "pushed=false"
[ ! -e "$scratch/git-calls" ] || fail "a dry run still ran git clone"

# The tap holds other formulas, a cask and a README: the push leaves them.
seed="$scratch/seed"
"$real_git" clone --quiet "$scratch/tap.git" "$seed" 2>/dev/null
mkdir "$seed/Formula" "$seed/Casks"
printf 'class Other < Formula\nend\n' >"$seed/Formula/other.rb"
printf 'cask "x" do\nend\n' >"$seed/Casks/x.rb"
printf '# tap\n' >"$seed/README.md"
"$real_git" -C "$seed" add Formula/other.rb Casks/x.rb README.md
"$real_git" -C "$seed" -c user.name=t -c user.email=t@example.invalid commit --quiet -m seed
"$real_git" -C "$seed" push --quiet origin HEAD:main

run_push BREW_TAP_TEST_REMOTE="$scratch/tap.git" || fail "first push"
check_eq "the first push's commit message" "$(remote_log | head -n 1)" "fixtool 1.0.0"
check_eq "the first push's files" "$(remote_files)" "Casks/x.rb Formula/fixtool.rb Formula/other.rb README.md "
check_eq "the first push reports it" "$(cat "$scratch/push-outputs")" "pushed=true"
"$real_git" -C "$scratch/tap.git" show main:Formula/fixtool.rb | cmp - "$scratch/runner/brew-tap-out/fixtool/Formula/fixtool.rb" ||
  fail "the pushed formula is not the rendered one"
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
# The pinned keys are GitHub's, for the host the tap's URL names.
[ "$(cut -d' ' -f1 "$action/known_hosts" | sort -u)" = github.com ] || fail "known_hosts holds a host other than github.com"
[ "$(wc -l <"$action/known_hosts")" -ge 3 ] || fail "known_hosts holds fewer than three host keys"
echo "ok: the key is a mode 600 file, absent from the environment, and ssh pins GitHub's host keys"
[ -z "$(find "$scratch/runner" -maxdepth 1 -name 'brew-tap-push.*')" ] || fail "the push left its key behind"
echo "ok: the push removed its key"

# A job that already exports SSH_KEY must not hand the key to git: another
# push, to a remote of its own, with SSH_KEY preset and exported.
"$real_git" init --bare --quiet -b main "$scratch/tap-exported.git"
rm -f "$scratch/git-calls"
run_push SSH_KEY=preset BREW_TAP_TEST_REMOTE="$scratch/tap-exported.git" || fail "push with SSH_KEY exported"
grep -qx 'key-in-environment: 0' "$scratch/git-calls" || fail "an exported SSH_KEY handed the key to git"
grep -qx 'key-file-has-marker: 1' "$scratch/git-calls" || fail "the key was not written to its file"
echo "ok: an exported SSH_KEY does not put the key in git's environment"

first=$("$real_git" -C "$scratch/tap.git" rev-parse main)
run_push BREW_TAP_TEST_REMOTE="$scratch/tap.git" || fail "second push"
check_eq "a repeat pushes nothing" "$("$real_git" -C "$scratch/tap.git" rev-parse main)" "$first"
check_eq "a repeat reports it" "$(cat "$scratch/push-outputs")" "pushed=false"
grep -qF 'Nothing to push' "$out" || fail "a repeat did not say there was nothing to push"

# A formula that changed pushes a new commit: here without the man page.
rm -rf "$scratch/runner" && mkdir "$scratch/runner"
run_build INPUT_DRY_RUN=false INPUT_COMPLETIONS=true || fail "changed build"
run_push BREW_TAP_TEST_REMOTE="$scratch/tap.git" || fail "third push"
check_eq "a changed formula pushes a new commit" "$(remote_log | head -n 3 | tr '\n' '|')" "fixtool 1.0.0|fixtool 1.0.0|seed|"
"$real_git" -C "$scratch/tap.git" show main:Formula/fixtool.rb | grep -q -- '--man' && fail "the new formula still has the man page"

# A template's formula goes to Formula/ the same way.
new_remote
rm -rf "$scratch/runner" && mkdir "$scratch/runner"
run_build INPUT_DRY_RUN=false INPUT_TEMPLATE="$fixtures/template/fixtool.rb.in" || fail "template real-run build"
run_push BREW_TAP_TEST_REMOTE="$scratch/tap.git" || fail "template push"
check_eq "a template's files" "$(remote_files)" "Formula/fixtool.rb "
check_eq "a template's commit message" "$(remote_log)" "fixtool 1.0.0"

echo "all brew-tap tests passed"
