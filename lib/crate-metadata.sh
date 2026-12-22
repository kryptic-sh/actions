#!/usr/bin/env bash
# Reads a workspace package's metadata with `cargo metadata`, for the packaging
# actions' build.sh files, sourced so each action's tests can run it on fixture
# crates without a build.
#
# Each function that can fail prints an `::error::` line and returns non-zero;
# the caller stops on it. They set variables rather than print values, so that
# a failure's message is never captured as a value.

# The keys [package.metadata.kryptic] may hold, and what each holds: a table
# (an object of further keys), `bool` (true or false), `man` (true, false or
# "dir"), `words` (an array of strings without whitespace), `lines` (an array of
# one-line strings) or `text` (a one-line string). Any other key is refused, so
# a typo fails loudly rather than being ignored.
# shellcheck disable=SC2016 # a jq program, not shell
KRYPTIC_TABLE_SCHEMA='{
  completions: "bool",
  man: "man",
  "doc-binaries": "words",
  aur: {depends: "words", optdepends: "lines"},
  alpine: {depends: "words"},
  scoop: {depends: "words", notes: "text"},
  brew: {description: "text"}
}'

# Loads a workspace package's metadata, setting:
#   CRATE_NAME CRATE_VERSION CRATE_DESCRIPTION CRATE_LICENSE CRATE_LICENSE_FILE
#   CRATE_HOMEPAGE (homepage, else repository without a trailing .git, else
#   empty) CRATE_AUTHOR (the first of authors) CRATE_BINARIES (the bin
#   targets, space-separated) and, from [package.metadata.kryptic],
#   CRATE_COMPLETIONS ("true", "false" or empty when not set) CRATE_MAN (the
#   same, or "dir") CRATE_DOC_BINARIES (space-separated)
#   CRATE_AUR_DEPENDS CRATE_ALPINE_DEPENDS CRATE_SCOOP_DEPENDS (space-separated)
#   CRATE_AUR_OPTDEPENDS (one entry per line) CRATE_SCOOP_NOTES
#   CRATE_BREW_DESCRIPTION
# Every variable is empty when the package does not set it.
#   load_crate_metadata <package> <directory>
load_crate_metadata() {
  local package="$1" directory="$2" json problems members
  if ! command -v cargo >/dev/null; then
    echo "::error::cargo is not installed; the action reads ${package}'s metadata with \`cargo metadata\`"
    return 1
  fi
  if ! command -v jq >/dev/null; then
    echo "::error::jq is not installed; the action reads ${package}'s metadata with it"
    return 1
  fi
  if [ ! -d "$directory" ]; then
    echo "::error::working-directory '${directory}' is not a directory"
    return 1
  fi
  json=$(mktemp "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/crate-metadata.XXXXXX")
  if ! (cd -- "$directory" && cargo metadata --no-deps --format-version 1) >"$json" 2>"$json.err"; then
    cat "$json.err"
    rm -f -- "$json" "$json.err"
    echo "::error::\`cargo metadata\` failed in '${directory}'"
    return 1
  fi
  rm -f -- "$json.err"

  # The one workspace member of that name: --no-deps lists members only, but
  # the ids are matched too rather than assumed.
  if ! jq -e --arg p "$package" \
    '[.workspace_members as $m | .packages[] | select(.name == $p and (.id | IN($m[])))] | length == 1' \
    "$json" >/dev/null; then
    members=$(jq -r '[.workspace_members as $m | .packages[] | select(.id | IN($m[])) | .name] | join(" ")' "$json")
    rm -f -- "$json"
    echo "::error::package '${package}' is not a member of the workspace in '${directory}' (members: ${members}); set package to the crate to read"
    return 1
  fi

  # Each problem with [package.metadata.kryptic], one per line.
  problems=$(jq -r --arg p "$package" "$KRYPTIC_TABLE_SCHEMA"' as $schema
    | def check($value; $schema; $path):
        if ($schema | type) == "object" then
          if ($value | type) != "object" then "\($path) must be a table"
          else $value | to_entries[] as $e
            | if $schema | has($e.key) then check($e.value; $schema[$e.key]; "\($path).\($e.key)")
              else "unknown key \($path).\($e.key)" end
          end
        elif $schema == "bool" then
          if ($value | type) == "boolean" then empty else "\($path) must be true or false" end
        elif $schema == "man" then
          if ($value | type) == "boolean" or $value == "dir" then empty
          else "\($path) must be true, false or \"dir\"" end
        elif $schema == "words" then
          if ($value | type) == "array" and all($value[]; type == "string" and test("^[^\\s]+$"))
          then empty else "\($path) must be an array of strings without whitespace" end
        elif $schema == "lines" then
          if ($value | type) == "array" and all($value[]; type == "string" and test("^[^\\p{Cc}]+$"))
          then empty else "\($path) must be an array of one-line strings" end
        else
          if ($value | type) == "string" and ($value | test("^[^\\p{Cc}]+$")) then empty
          else "\($path) must be a one-line string" end
        end;
    .packages[] | select(.name == $p) | (.metadata // {}) as $m
    | if $m | type == "object" and has("kryptic")
      then check($m.kryptic; $schema; "package.metadata.kryptic") else empty end' "$json")
  if [ -n "$problems" ]; then
    rm -f -- "$json"
    while IFS= read -r line; do
      echo "::error::${package}'s Cargo.toml: ${line}"
    done <<<"$problems"
    return 1
  fi

  # field <variable> <jq filter on the package>: the value, or empty.
  field() {
    local value
    value=$(jq -r --arg p "$package" ".packages[] | select(.name == \$p) | ($2) // empty" "$json")
    printf -v "$1" '%s' "$value"
  }
  local kryptic='((.metadata // {}) | .kryptic // {})'
  field CRATE_NAME '.name'
  field CRATE_VERSION '.version'
  field CRATE_DESCRIPTION '.description'
  field CRATE_LICENSE '.license'
  field CRATE_LICENSE_FILE '.license_file'
  field CRATE_HOMEPAGE '.homepage // (.repository | values | sub("\\.git$"; ""))'
  field CRATE_AUTHOR '.authors[0]'
  field CRATE_BINARIES '[.targets[] | select(.kind | index("bin")) | .name] | join(" ") | select(. != "")'
  # `//` treats false as missing, so the flags are read with has().
  field CRATE_COMPLETIONS "$kryptic"' | if has("completions") then .completions | tostring else empty end'
  field CRATE_MAN "$kryptic"' | if has("man") then .man | tostring else empty end'
  field CRATE_DOC_BINARIES "$kryptic"'."doc-binaries" | values | join(" ")'
  field CRATE_AUR_DEPENDS "$kryptic"'.aur.depends | values | join(" ")'
  field CRATE_AUR_OPTDEPENDS "$kryptic"'.aur.optdepends | values | join("\n")'
  field CRATE_ALPINE_DEPENDS "$kryptic"'.alpine.depends | values | join(" ")'
  field CRATE_SCOOP_DEPENDS "$kryptic"'.scoop.depends | values | join(" ")'
  field CRATE_SCOOP_NOTES "$kryptic"'.scoop.notes'
  field CRATE_BREW_DESCRIPTION "$kryptic"'.brew.description'
  unset -f field
  rm -f -- "$json"
  echo "Read ${CRATE_NAME} ${CRATE_VERSION} from \`cargo metadata\` in ${directory}"
}

# Sets a variable that holds an input to a value from Cargo when the input is
# empty, and fails naming the Cargo key to add when both are.
#   from_crate <variable> <input name> <cargo value> <cargo key>
from_crate() {
  [ -n "${!1}" ] && return 0
  if [ -n "$3" ]; then
    printf -v "$1" '%s' "$3"
    return 0
  fi
  echo "::error::$2 is not set: pass the $2 input, or add \`$4\` to ${CRATE_NAME}'s Cargo.toml"
  return 1
}

# Splits an SPDX expression of identifiers joined by OR into a list, setting
# CRATE_LICENSE_LIST to the identifiers, space-separated. Fails for anything
# else (AND, WITH, parentheses, a lone OR), which has no list form.
#   license_alternatives <expression>
license_alternatives() {
  local word expect=id out=""
  local -a words=()
  read -r -d '' -a words <<<"$1" || true
  for word in "${words[@]}"; do
    if [ "$expect" = id ]; then
      [[ "$word" =~ ^[A-Za-z0-9][A-Za-z0-9.+-]*$ && "$word" != OR && "$word" != AND && "$word" != WITH ]] || break
      out+="${out:+ }$word"
      expect=or
    else
      [ "$word" = OR ] || { expect=bad; break; }
      expect=id
    fi
  done
  if [ "${#words[@]}" -eq 0 ] || [ "$expect" != or ]; then
    echo "::error::license '$1' in ${CRATE_NAME}'s Cargo.toml is not identifiers joined by OR; AND, WITH and parentheses have no package form here, so pass the license input"
    return 1
  fi
  CRATE_LICENSE_LIST=$out
}

# The license of a package, as identifiers that are alternatives, from the
# license input (whitespace-separated, used as given) or else Cargo's license.
# Sets the variable to the space-separated identifiers. A crate with only a
# license-file has no identifier to give, so it fails, as does one with no
# license at all.
#   resolve_license <variable>
resolve_license() {
  [ -n "${!1}" ] && return 0
  if [ -z "$CRATE_LICENSE" ]; then
    if [ -n "$CRATE_LICENSE_FILE" ]; then
      echo "::error::license is not set: ${CRATE_NAME}'s Cargo.toml has only \`license-file\`, which has no SPDX identifier; pass the license input, or add \`license\`"
    else
      echo "::error::license is not set: pass the license input, or add \`license\` to ${CRATE_NAME}'s Cargo.toml"
    fi
    return 1
  fi
  license_alternatives "$CRATE_LICENSE" || return 1
  printf -v "$1" '%s' "$CRATE_LICENSE_LIST"
}

# Fails a real run whose Cargo version is not the tag without its v; warns on a
# dry run, which may rehearse an older release.
#   check_crate_version <tag> <dry-run>
check_crate_version() {
  local want=${1#v}
  [ "$CRATE_VERSION" = "$want" ] && return 0
  if [ "$2" = true ]; then
    echo "::warning::${CRATE_NAME}'s Cargo.toml has version '${CRATE_VERSION}', not the tag '$1' without its 'v'; a real run fails here"
    return 0
  fi
  echo "::error::${CRATE_NAME}'s Cargo.toml has version '${CRATE_VERSION}', not the tag '$1' without its 'v'"
  return 1
}

# Success when a template holds {<KEY>}.
#   template_uses <template> <KEY>
template_uses() {
  grep -qF "{$2}" -- "$1"
}

# Prints a file with each {KEY} of the KEY=value pairs replaced by its value,
# taken literally (no character in it is special). One pass over the file: a
# value is never scanned again, so one holding a {KEY} keeps it as written.
#   fill_placeholders <file> <KEY=value>...
fill_placeholders() {
  local rest out="" pair found
  # The x keeps the file's trailing newlines, which $( ) would drop.
  rest=$(
    cat -- "$1"
    printf x
  )
  rest=${rest%x}
  shift
  while [[ "$rest" == *"{"* ]]; do
    out+=${rest%%"{"*}
    rest=${rest#*"{"}
    found=false
    for pair in "$@"; do
      if [[ "$rest" == "${pair%%=*}}"* ]]; then
        out+=${pair#*=}
        rest=${rest#"${pair%%=*}}"}
        found=true
        break
      fi
    done
    [ "$found" = true ] || out+="{"
  done
  printf '%s' "$out$rest"
}
