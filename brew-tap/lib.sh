#!/usr/bin/env bash
# Pure helpers for build.sh, kept apart so tests/brew-tap.sh can source and
# check them without running a build.

# shellcheck source=../lib/package-checks.sh
source "$(dirname "${BASH_SOURCE[0]}")/../lib/package-checks.sh"

# The release targets a formula can download, one tarball each. A formula
# needs a URL on every OS and architecture Homebrew loads it for, so a target
# list holds both architectures of each OS it names (targets_cover_both_arches),
# or is one target, whose url sits outside any OS or CPU branch; the one target
# a release may ship alone is aarch64-apple-darwin (targets_cover_arches).
BREW_TARGETS="aarch64-apple-darwin x86_64-apple-darwin aarch64-unknown-linux-gnu x86_64-unknown-linux-gnu"

# A formula's file name and the class Homebrew derives from it: lower-case
# letters, digits and hyphens, starting with a letter.
is_formula_name() {
  [[ "$1" =~ ^[a-z][a-z0-9]*(-[a-z0-9]+)*$ ]]
}

# The Ruby class of a formula name: tmxr is Tmxr, foo-bar is FooBar.
#   class_of <name>
class_of() {
  local part out=""
  local -a parts=()
  IFS=- read -r -a parts <<<"$1"
  for part in "${parts[@]}"; do
    out+="${part^}"
  done
  printf '%s\n' "$out"
}

# Free text written inside the formula's double quotes: what is_plain_text
# allows, and no `#{` or `#@`, which Ruby interpolates inside double quotes.
is_formula_text() {
  is_plain_text "$1" && [[ "$1" != *'#{'* && "$1" != *'#@'* ]]
}

# Homebrew's rules for a formula's desc, transcribed from
# Library/Homebrew/rubocops/shared/desc_helper.rb in Homebrew/brew at
# 32a8866f741cf6a8768c5ce368005f2c52a9b1f0 (`audit_desc`, the cop `brew style`
# runs). Not transcribed: its \p{So} rule (no Unicode emoji or symbol), which
# POSIX regular expressions cannot name; `brew style` checks that one.
BREW_DESC_MAX=80
# Words a desc may start with in lower case (VALID_LOWERCASE_WORDS).
BREW_DESC_LOWERCASE_WORDS="iOS iPhone macOS"

# Prints the first of Homebrew's rules for a formula's desc, in desc_helper.rb's
# order, that a description breaks, and succeeds; fails, printing nothing, when
# it keeps them all.
#   desc_rule_broken <description> <formula name>
desc_rule_broken() {
  local desc="$1" lower="${1,,}" name="${2//-/}" first="" pattern="" i
  local -a words=()
  read -r -a words <<<"$desc" || true
  [ "${#words[@]}" -eq 0 ] || first=${words[0]}
  # name.delete("-").chars.join('[\s\-]?'), matched case-insensitively and
  # followed by a word boundary.
  name=${name,,}
  for ((i = 0; i < ${#name}; i++)); do
    pattern+="${pattern:+[[:space:]-]?}${name:i:1}"
  done
  local command_line='command ?line' article='^(the|an?)[[:space:]]'
  local starts_with_name="^${pattern}([^[:alnum:]_]|$)"
  if [[ "$desc" =~ ^[[:space:]] ]]; then
    echo "it must not start with whitespace"
  elif [[ "$desc" =~ [[:space:]]$ ]]; then
    echo "it must not end with whitespace"
  elif [[ "$lower" =~ $command_line ]]; then
    echo "it must spell \"${BASH_REMATCH[0]}\" as \"command-line\""
  elif [[ "$lower" =~ $article ]]; then
    echo "it must not start with an article (A, An, The)"
  elif [[ " $BREW_DESC_LOWERCASE_WORDS " != *" $first "* && "$desc" =~ ^[a-z] ]]; then
    echo "it must start with a capital letter, unless its first word is one of ${BREW_DESC_LOWERCASE_WORDS}"
  elif [[ "$lower" =~ $starts_with_name ]]; then
    echo "it must not start with the formula name, ${2}"
  elif [[ "$desc" == *. && "$desc" != *etc. ]]; then
    echo "it must not end with a full stop, unless it ends with etc."
  elif [ "${#desc}" -gt "$BREW_DESC_MAX" ]; then
    echo "it must be at most ${BREW_DESC_MAX} characters, and is ${#desc}"
  else
    return 1
  fi
}

# Prints what follows `license` in a formula for whitespace-separated SPDX
# identifiers, several meaning any of them: "MIT", or any_of: ["MIT", "0BSD"].
#   license_value <license>
license_value() {
  local -a words=()
  # `read -d ''` takes the whole string, newlines included.
  read -r -d '' -a words <<<"$1" || true
  if [ "${#words[@]}" -eq 1 ]; then
    printf '"%s"' "${words[0]}"
  else
    printf 'any_of: [%s]' "$(quoted_words "${words[@]}")"
  fi
}

# A non-empty, duplicate-free list of release targets.
is_target_list() {
  local target seen=" "
  [ -n "${1//[[:space:]]/}" ] || return 1
  for target in $1; do
    [[ " $BREW_TARGETS " == *" $target "* ]] || return 1
    [[ "$seen" != *" $target "* ]] || return 1
    seen+="$target "
  done
}

# Success when each OS in a target list has both of its architectures.
#   targets_cover_both_arches <targets>
targets_cover_both_arches() {
  local target
  for target in $1; do
    [[ " $1 " == *" aarch64-${target#*-} "* && " $1 " == *" x86_64-${target#*-} "* ]] || return 1
  done
}

# Success when each OS in a target list has the architectures a release must
# ship for it: aarch64 for both OSes, and x86_64 as well for Linux. macOS may
# leave out x86_64 (a release for Apple Silicon alone), never aarch64.
#   targets_cover_arches <targets>
targets_cover_arches() {
  local target
  for target in $1; do
    [[ " $1 " == *" aarch64-${target#*-} "* ]] || return 1
    [ "$(target_os "$target")" = macos ] || [[ " $1 " == *" x86_64-${target#*-} "* ]] || return 1
  done
}

# Prints the OSes of a target list, each once, in the order they appear.
#   target_oses <targets>
target_oses() {
  local target os oses=""
  for target in $1; do
    os=$(target_os "$target")
    [[ " $oses " == *" $os "* ]] || oses+="${oses:+ }$os"
  done
  printf '%s\n' "$oses"
}

# macos or linux.
#   target_os <target>
target_os() {
  case "$1" in
    *-apple-darwin) echo macos ;;
    *-unknown-linux-gnu) echo linux ;;
    *) return 1 ;;
  esac
}

# arm or intel, the two CPUs of a formula's url choice.
#   target_cpu <target>
target_cpu() {
  case "$1" in
    aarch64-*) echo arm ;;
    x86_64-*) echo intel ;;
    *) return 1 ;;
  esac
}

# The template placeholder holding a target's checksum: the repos' own names,
# {SHA256_AARCH64_DARWIN} and {SHA256_X86_64_DARWIN}, and for Linux
# {SHA256_AARCH64_LINUX} and {SHA256_X86_64_LINUX}.
#   placeholder_of <target>
placeholder_of() {
  local arch=${1%%-*} os
  case "$(target_os "$1")" in
    macos) os=DARWIN ;;
    linux) os=LINUX ;;
  esac
  printf 'SHA256_%s_%s\n' "${arch^^}" "$os"
}

# Prints one `<os> <cpu> <url> <sha256>` line per url line of a formula, in
# file order: where the url sits, then its value and the value of the sha256
# line that follows it, or `-` where the next line of either kind is another
# url or there is no sha256. <os> is macos or linux inside an `on_macos` or
# `on_linux` block, <cpu> is arm or intel inside an `on_arm` or `on_intel`
# block or the branch of an `if Hardware::CPU.arm?` (or `intel?`) and its
# `else`; either is `any` outside such a block. A value is what sits between
# the double quotes on the line, so an interpolated or unquoted url is read as
# it is written and fails the comparison. Nesting is followed by counting the
# Ruby blocks that open (`class`, `def`, `if`, `unless`, `case`, `... do`) and
# `end`, and heredoc bodies, comments and trailing comments are skipped; every
# `elsif` and `else` takes the CPU opposite to the `if`'s.
#   formula_pairs <file>
formula_pairs() {
  awk '
    function value(line) {
      sub(/^[^"]*"/, "", line)
      sub(/"[^"]*$/, "", line)
      return line
    }
    function where(kind,    i, found) {
      found = "any"
      for (i = depth; i >= 1; i--) {
        if (substr(stack[i], 1, length(kind) + 1) == kind "=") {
          return substr(stack[i], length(kind) + 2)
        }
      }
      return found
    }
    function emit_url() {
      if (url != "") print urlos, urlcpu, url, "-"
    }
    /^[[:space:]]*#/ { next }
    {
      if (heredoc != "") {
        trimmed = $0
        gsub(/^[[:space:]]+|[[:space:]]+$/, "", trimmed)
        if (trimmed == heredoc) heredoc = ""
        next
      }
      # A trailing comment, so a `do` or `end` in it is not a block.
      sub("[[:space:]]+#[^\"" q "]*$", "")
      if (match($0, "<<[~-]?[\"" q "]?[A-Za-z_]+")) {
        word = substr($0, RSTART, RLENGTH)
        sub("^<<[~-]?[\"" q "]?", "", word)
        heredoc = word
      }
    }
    /^[[:space:]]*(class|def|if|unless|case)[[:space:]]/ || /[[:space:]]do([[:space:]]*\|[^|]*\|)?[[:space:]]*$/ {
      label = "-"
      if ($0 ~ /^[[:space:]]*on_macos[[:space:]]+do/) label = "os=macos"
      else if ($0 ~ /^[[:space:]]*on_linux[[:space:]]+do/) label = "os=linux"
      else if ($0 ~ /^[[:space:]]*on_arm[[:space:]]+do/) label = "cpu=arm"
      else if ($0 ~ /^[[:space:]]*on_intel[[:space:]]+do/) label = "cpu=intel"
      else if ($0 ~ /^[[:space:]]*if[[:space:]]+Hardware::CPU\.arm\?/) label = "cpu=arm"
      else if ($0 ~ /^[[:space:]]*if[[:space:]]+Hardware::CPU\.intel\?/) label = "cpu=intel"
      stack[++depth] = label
      opened[depth] = label
      next
    }
    /^[[:space:]]*(else|elsif[[:space:]].*)[[:space:]]*$/ {
      # The opposite of what the `if` opened with, never of the branch before:
      # in `if arm? ... elsif x ... else ...` the else runs on intel only.
      if (opened[depth] == "cpu=arm") stack[depth] = "cpu=intel"
      else if (opened[depth] == "cpu=intel") stack[depth] = "cpu=arm"
      next
    }
    /^[[:space:]]*end[[:space:]]*$/ {
      if (depth > 0) depth--
      next
    }
    /^[[:space:]]*url[[:space:]]/ {
      emit_url()
      url = value($0)
      urlos = where("os")
      urlcpu = where("cpu")
      next
    }
    /^[[:space:]]*sha256[[:space:]]/ {
      if (url == "") print "any", "any", "-", value($0)
      else print urlos, urlcpu, url, value($0)
      url = ""
      next
    }
    END { emit_url() }
  ' q="'" "$1"
}

# Prints any "{PLACEHOLDER}" left in a rendered formula. A Ruby `#{...}` is an
# interpolation, not a placeholder. Success when there is none.
unfilled_formula_placeholders() {
  ! grep -nE '(^|[^#])\{[A-Z][A-Z0-9_]*\}' "$1"
}

# Prints the url and sha256 blocks of one target, indented by <indent>.
#   url_block <indent> <url> <sha256>
url_block() {
  printf '%surl "%s"\n%ssha256 "%s"\n' "$1" "$2" "$1" "$3"
}

# Prints the url and sha256 of one OS's two targets, the arm one when
# Homebrew runs on arm and the intel one otherwise, indented by <indent>:
#   if Hardware::CPU.arm?
#     url ...
#     sha256 ...
#   else
#     url ...
#     sha256 ...
#   end
# Homebrew's style cops refuse url and sha256 inside on_arm and on_intel.
#   os_blocks <indent> <os> <base-url> <name> <version> <asset-pattern>
#     <targets> <checksums>
os_blocks() {
  local indent="$1" os="$2" base="$3" name="$4" version="$5" pattern="$6"
  local targets="$7" checksums="$8" target asset cpu
  for cpu in arm intel; do
    for target in $targets; do
      [ "$(target_os "$target")" = "$os" ] && [ "$(target_cpu "$target")" = "$cpu" ] || continue
      asset=$(expand_asset "$pattern" "$name" "$version" "$target")
      if [ "$cpu" = arm ]; then
        printf '%sif Hardware::CPU.arm?\n' "$indent"
      else
        printf '%selse\n' "$indent"
      fi
      url_block "$indent  " "${base}/${asset}" "$(checksum_for "$target" "$checksums")"
    done
  done
  printf '%send\n' "$indent"
}

# The architecture Homebrew's `depends_on arch:` names for a target: arm64 or
# x86_64.
#   brew_arch_of <target>
brew_arch_of() {
  case "$(target_cpu "$1")" in
    arm) echo arm64 ;;
    intel) echo x86_64 ;;
  esac
}

# Prints words as a Ruby array body: "a", "b".
quoted_words() {
  local word out=""
  for word in "$@"; do
    out+="${out:+, }\"${word}\""
  done
  printf '%s' "$out"
}

# Prints the formula's install lines for completions and man pages, which the
# installed binaries generate. Homebrew's helpers stop on a failing binary but
# write what an exit 0 printed, nothing included, so the files are checked after.
#   render_docs <binary>... (with completions and man set by the caller)
render_docs() {
  local bin
  local -a files=()
  for bin in "$@"; do
    if [ "$completions" = true ]; then
      cat <<FORMULA
    # Default shells and shell_parameter_format: bash, zsh and fish, with the
    # shell name appended: \`$bin --completions bash|zsh|fish\`.
    generate_completions_from_executable(bin/"$bin", "--completions")
FORMULA
      files+=("bash_completion/\"$bin\"" "zsh_completion/\"_$bin\"" "fish_completion/\"$bin.fish\"")
    fi
    if [ "$man" = true ]; then
      echo "    (man1/\"$bin.1\").write Utils.safe_popen_read(bin/\"$bin\", \"--man\")"
      files+=("man1/\"$bin.1\"")
    fi
  done
  if [ "${#files[@]}" -gt 0 ]; then
    echo "    # A binary that exits 0 and prints nothing leaves an empty file."
    echo "    ["
    printf '      %s,\n' "${files[@]}"
    cat <<'FORMULA'
    ].each do |file|
      raise "#{file} is empty" unless file.size?
    end
FORMULA
  fi
  if [ "$man" = dir ]; then
    echo "    # Every man page \`<binary> --man-dir\` writes, each in its own section."
    echo "    %w[$*].each do |binary|"
    cat <<'FORMULA'
      man_dir = buildpath/"man-dir"/binary
      man_dir.mkpath
      system bin/binary, "--man-dir", man_dir
      raise "#{binary}: --man-dir wrote no #{binary}.1" unless (man_dir/"#{binary}.1").size?

      man_dir.children.sort.each do |page|
        file = page.basename.to_s
        section = file[/\A[^.].*\.([1-9])\z/m, 1]
        is_page = page.file? && !page.symlink? && page.size?
        raise "#{binary}: --man-dir wrote '#{file}', which is not a man page" if section.nil? || !is_page

        section_dir = man/"man#{section}"
        if (section_dir/file).exist?
          raise "#{binary}: --man-dir wrote '#{file}', which another binary already installed"
        end

        section_dir.install page
      end
    end
FORMULA
  fi
}

# Prints the generated formula.
#   render_generated <name> <version> <description> <homepage> <license>
#     <binaries> <completions> <man> <repository> <asset-pattern> <targets>
#     <checksums> [<doc-binaries>]
# <license>, <binaries> and <doc-binaries> are whitespace-separated, several
# licenses meaning any of them; <checksums> is whitespace-separated
# `<target>=<sha256>` pairs, one per target; <completions> is "true" or "false",
# and <man> either or "dir"; <doc-binaries>, those the two run, is <name> when
# empty.
render_generated() {
  local name="$1" version="$2" description="$3" homepage="$4" license="$5"
  local binaries="$6" completions="$7" man="$8" repository="$9"
  local pattern="${10}" targets="${11}" checksums="${12}" doc_binaries="${13:-$1}"
  local bin os only_os="" oses base one=""
  local -a words=()
  # `read -d ''` takes the whole string, newlines included, as the lists are
  # whitespace-separated; plain `read` stops at the first newline.
  base="https://github.com/${repository}/releases/download/v${version}"

  oses=$(target_oses "$targets")
  [[ "$oses" == *" "* ]] || only_os=$oses
  read -r -d '' -a words <<<"$targets" || true
  [ "${#words[@]}" -ne 1 ] || one=${words[0]}

  cat <<FORMULA
# Auto-generated by kryptic-sh/actions (brew-tap). Source: https://github.com/$repository
# Edits made directly to this file in the tap will be overwritten on the
# next release. To change this formula, change the upstream repo's release job.
class $(class_of "$name") < Formula
  desc "$description"
  homepage "$homepage"
FORMULA
  # A formula for one target has its url and sha256 among the header fields,
  # in the order brew style's FormulaAudit/ComponentsOrder cop asks for.
  [ -z "$one" ] || printf '  url "%s/%s"\n' "$base" "$(expand_asset "$pattern" "$name" "$version" "$one")"
  printf '  version "%s"\n' "$version"
  [ -z "$one" ] || printf '  sha256 "%s"\n' "$(checksum_for "$one" "$checksums")"
  printf '  license %s\n\n' "$(license_value "$license")"
  if [ -n "$one" ]; then
    cat <<FORMULA
  # Homebrew loads each formula for every OS and architecture when it taps
  # the tap, and refuses the whole tap if one has no URL there, so the one URL
  # sits outside any OS or CPU branch; the depends_on lines keep it to the
  # architecture and OS it was built for.
  depends_on arch: :$(brew_arch_of "$one")
  depends_on :$only_os
FORMULA
  elif [ -n "$only_os" ]; then
    # Only the platform's own blocks have URLs, but Homebrew loads the formula
    # on every OS.
    cat <<FORMULA
  # Homebrew loads each formula for every OS and architecture when it taps
  # the tap, and refuses the whole tap if one has no URL there, so the URLs
  # stay outside \`on_$only_os\`; \`depends_on :$only_os\` keeps it to $only_os.
  depends_on :$only_os

FORMULA
    os_blocks "  " "$only_os" "$base" "$name" "$version" "$pattern" "$targets" "$checksums"
  else
    for os in macos linux; do
      printf '  on_%s do\n' "$os"
      os_blocks "    " "$os" "$base" "$name" "$version" "$pattern" "$targets" "$checksums"
      printf '  end\n'
    done
  fi
  printf '\n  def install\n'
  read -r -d '' -a words <<<"$binaries" || true
  for bin in "${words[@]}"; do
    printf '    bin.install "%s"\n' "$bin"
  done
  read -r -d '' -a words <<<"$doc_binaries" || true
  render_docs "${words[@]}"
  cat <<FORMULA
  end

  test do
    assert_match version.to_s, shell_output("#{bin}/$name --version")
  end
end
FORMULA
}

# Prints a repo's formula template with {VERSION} and a {SHA256_<ARCH>_<OS>}
# for each target filled in. A placeholder for a target not listed stays, for
# unfilled_formula_placeholders to find.
#   render_template <template> <version> <checksums>
# <checksums> is whitespace-separated `<target>=<sha256>` pairs.
render_template() {
  local pair
  local -a expressions=(-e "s/{VERSION}/$2/g")
  for pair in $3; do
    expressions+=(-e "s/{$(placeholder_of "${pair%%=*}")}/${pair#*=}/g")
  done
  sed "${expressions[@]}" "$1"
}
