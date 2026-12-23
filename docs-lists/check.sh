#!/usr/bin/env bash
# Check the lists of docs/backlog and docs/plan against their files, for the
# docs-lists action. Run from the repository's root; links.awk reads the
# markdown.
#
#   INPUT_WORKING_DIRECTORY  that root relative to the checkout, only to name
#                            files in the annotations (default ".")
#
# Every problem is reported with its file and line before the script fails. A
# directory that is not there, or is still on the old layout, is a notice.
#
# Written for Linux, macOS (bash 3.2, BSD awk) and Windows (Git Bash); CI runs
# tests/docs-lists.sh on all three.
set -euo pipefail
export LC_ALL=C

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)

prefix=${INPUT_WORKING_DIRECTORY:-.}
prefix=${prefix#./}
prefix=${prefix%/}
if [ "$prefix" = . ] || [ -z "$prefix" ]; then
  prefix=
else
  prefix=$prefix/
fi

problems=0

# problem <file> <line> <message>: an error annotation that also reads in the
# log. `%` and carriage returns are escaped, so neither a link nor a file name
# can start a workflow command of its own, and in the file property `,` and `:`
# too.
problem() {
  local file=$prefix$1 property message="$prefix$1:$2: $3"
  property=${file//\%/%25}
  property=${property//$'\r'/%0D}
  property=${property//,/%2C}
  property=${property//:/%3A}
  message=${message//\%/%25}
  message=${message//$'\r'/%0D}
  printf '::error file=%s,line=%s::%s\n' "$property" "$2" "$message"
  problems=$((problems + 1))
}

notice() {
  printf '::notice::%s\n' "$1"
}

# decode <path>: each `%HH` as its byte, as GitHub reads it. Any other `%` stays.
pair='^([^%]*)%([0-9A-Fa-f][0-9A-Fa-f])?(.*)$'
decode() {
  local rest=$1 out='' byte
  while [[ $rest =~ $pair ]]; do
    byte=%
    [ -z "${BASH_REMATCH[2]}" ] || printf -v byte '%b' "\\x${BASH_REMATCH[2]}"
    out+=${BASH_REMATCH[1]}$byte
    rest=${BASH_REMATCH[3]}
  done
  printf '%s\n' "$out$rest"
}

# normalise <path>: the path without `.`, empty and `..` parts; a `..` that
# climbs above the start stays.
normalise() {
  local rest=$1 out='' part
  while [ -n "$rest" ]; do
    part=${rest%%/*}
    if [ "$part" = "$rest" ]; then rest=; else rest=${rest#*/}; fi
    case $part in
      '' | .) ;;
      ..)
        case $out in
          '' | .. | */..) out=${out:+$out/}.. ;;
          */*) out=${out%/*} ;;
          *) out= ;;
        esac
        ;;
      *) out=${out:+$out/}$part ;;
    esac
  done
  printf '%s\n' "${out:-.}"
}

# exists <path>: whether it exists with exactly this spelling. macOS and Windows
# ignore case in `-e`, which would pass a link that is broken on GitHub.
exists() {
  local rest=$1 dir=. part entry found
  while [ -n "$rest" ]; do
    part=${rest%%/*}
    if [ "$part" = "$rest" ]; then rest=; else rest=${rest#*/}; fi
    [ -e "$dir/$part" ] || return 1
    if [ "$part" != . ] && [ "$part" != .. ]; then
      found=
      for entry in "$dir"/* "$dir"/.*; do
        if [ "${entry##*/}" = "$part" ]; then
          found=1
          break
        fi
      done
      [ -n "$found" ] || return 1
    fi
    dir=$dir/$part
  done
}

external='^([A-Za-z][A-Za-z0-9+.-]+:|//)'

# check <directory> <name pattern> <what a name must be> <strict>: the
# directory's README.md against its .md files. With <strict> set, a list line
# that links one of them holds that link, with at most a ticket number after it,
# no file has two, and below the first `##` every list line links one.
check() {
  local dir=$1 pattern=$2 form=$3 strict=$4
  local readme=$1/README.md records files line item whole value path file name
  # Newline-delimited: the targets linked, and `target<TAB>line` of the list
  # lines. Space-delimited: the list lines already reported, and those with a
  # link to an item or to nothing.
  local linked=$'\n' listed=$'\n' flagged=' ' named=' ' first count=0 before=$problems

  if ! exists "$readme" || [ ! -f "$readme" ]; then
    problem "$readme" 1 "is missing, so nothing in $dir/ is listed"
    return
  fi

  records=$(awk -f "$here/links.awk" "$readme")
  while IFS=$'\t' read -r line item whole value; do
    # A list line below the first `##`, after the links it holds.
    if [ "$line" = 0 ]; then
      if [ -n "$strict" ] && [[ $named != *" $item "* ]]; then
        problem "$readme" "$item" "the list line links no item"
      fi
      continue
    fi
    if [ -z "$line" ] || [[ $value =~ $external ]]; then continue; fi
    path=$(decode "${value%%[#?]*}")
    # A leading `/` is the repository's root, which is where the script runs.
    case $path in
      /*) ;;
      *) path=$dir/$path ;;
    esac
    path=$(normalise "$path")
    if ! exists "$path"; then
      problem "$readme" "$line" "link to '$value', which does not exist"
      named+="$item "
      continue
    fi
    linked+=$path$'\n'

    # The rest is about list lines that link a file of the directory.
    if [ -z "$strict" ] || [ "$item" = 0 ] || [ "$path" = "$readme" ] ||
      [ "${path%/*}" != "$dir" ] || [[ $path != *.[mM][dD] ]]; then
      continue
    fi
    named+="$item "
    if [ "$whole" = 0 ]; then
      case $flagged in
        *" $item "*) ;;
        *)
          problem "$readme" "$item" "the list line holds more than its link"
          flagged+="$item "
          ;;
      esac
    fi
    case $listed in
      *$'\n'"$path"$'\t'*)
        first=${listed#*$'\n'"$path"$'\t'}
        problem "$readme" "$line" "'$path' is listed twice, first at line ${first%%$'\n'*}"
        ;;
      *) listed+=$path$'\t'$line$'\n' ;;
    esac
  done <<<"$records"

  files=$(find -H "$dir" -maxdepth 1 -name '*.[mM][dD]' | sort)
  while IFS= read -r file; do
    if [ -z "$file" ] || [ "$file" = "$readme" ]; then continue; fi
    count=$((count + 1))
    name=${file##*/}
    if ! [[ $name =~ $pattern ]] || { [ -n "$strict" ] && [[ $name =~ ^[0-9]+[-.] ]]; }; then
      problem "$file" 1 "the file name must be $form"
    fi
    case $linked in
      *$'\n'"$file"$'\n'*) ;;
      *) problem "$file" 1 "is not linked from $readme" ;;
    esac
  done <<<"$files"

  if [ "$problems" -eq "$before" ]; then
    echo "$dir: ok, files listed: $count"
  fi
}

if exists docs/backlog && [ -d docs/backlog ]; then
  if exists docs/backlog.md; then
    notice "docs/backlog.md is still there; only docs/backlog/ is checked"
  fi
  check docs/backlog '^[a-z0-9]+(-[a-z0-9]+)*\.md$' \
    "kebab-case without a leading number, such as 'some-item.md'" 1
elif exists docs/backlog.md; then
  notice "found docs/backlog.md, the old layout: no backlog list to check"
else
  notice "found no docs/backlog/ or docs/backlog.md: no backlog list to check"
fi

if exists docs/plan && [ -d docs/plan ]; then
  if ! exists docs/plan/README.md && exists docs/plan/00-index.md; then
    notice "found docs/plan/00-index.md, the old layout: no plan list to check"
  else
    check docs/plan '^[0-9][0-9]-[a-z0-9]+(-[a-z0-9]+)*\.md$' \
      "NN-kebab-name.md, such as '01-some-plan.md'" ''
  fi
else
  notice "found no docs/plan/: no plan list to check"
fi

if [ "$problems" -ne 0 ]; then
  echo "::error::docs-lists found problems: $problems"
  exit 1
fi
