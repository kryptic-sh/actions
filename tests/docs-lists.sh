#!/usr/bin/env bash
# Checks docs-lists/check.sh and links.awk on scratch repositories: what passes,
# what fails, and that each failure names its file, line and reason. No network,
# no tools beyond bash, awk and find; CI runs it on Linux, macOS and Windows.
# The action itself runs in the CI self-test.
set -euo pipefail

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
script="$root/docs-lists/check.sh"

scratch=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/docs-lists-test.XXXXXX")
trap 'rm -rf -- "$scratch"' EXIT
out="$scratch/out.log"
repo="$scratch/repo"
case_number=0

# fresh: an empty repository, the current case.
fresh() {
  case_number=$((case_number + 1))
  repo="$scratch/$case_number"
  mkdir -p "$repo"
}

# file <path> [line...]: a file of the current repository with these lines.
file() {
  local path="$repo/$1"
  shift
  mkdir -p "$(dirname "$path")"
  if [ $# -eq 0 ]; then
    : >"$path"
  else
    printf '%s\n' "$@" >"$path"
  fi
}

backlog() { file docs/backlog/README.md "$@"; }
plans() { file docs/plan/README.md "$@"; }
item() { file "docs/backlog/$1.md" "# $1"; }
plan() { file "docs/plan/$1.md" "# $1"; }

# run [working-directory]
run() {
  (cd "$repo" && INPUT_WORKING_DIRECTORY=${1:-.} bash "$script") >"$out" 2>&1
}

fail() {
  echo "FAIL: $1"
  cat "$out"
  exit 1
}

# says <label> <line>: the last run printed exactly this line.
says() {
  grep -qxF -- "$2" "$out" || fail "$1: no line '$2'"
}

# passes <label> [line...]: the current repository passes, and prints each line.
passes() {
  local label=$1 want
  shift
  run || fail "$label was refused"
  if grep -q '::error' "$out"; then fail "$label passed with an error"; fi
  for want in "$@"; do says "$label" "$want"; done
  echo "ok: $label"
}

# refused <label> <problem>...: the current repository fails with exactly these
# problems, each `file:line: reason`.
refused() {
  local label=$1 want file line
  shift
  if run; then fail "$label was accepted"; fi
  for want in "$@"; do
    file=${want%%:*}
    line=${want#*:}
    says "$label" "::error file=$file,line=${line%%:*}::$want"
  done
  says "$label" "::error::docs-lists found problems: $#"
  echo "ok: $label refused"
}

nothing_backlog="::notice::found no docs/backlog/ or docs/backlog.md: no backlog list to check"
nothing_plan="::notice::found no docs/plan/: no plan list to check"

fresh
passes "a repository with neither directory" "$nothing_backlog" "$nothing_plan"

fresh
file docs/backlog.md "- something"
file docs/plan/00-index.md "- [one](01-one.md)"
plan 01-one
passes "the old layout" \
  "::notice::found docs/backlog.md, the old layout: no backlog list to check" \
  "::notice::found docs/plan/00-index.md, the old layout: no plan list to check"

fresh
backlog "# Backlog"
plans "# Plans"
passes "empty lists" "docs/backlog: ok, files listed: 0" "docs/plan: ok, files listed: 0"

fresh
item one
backlog "- [One](one.md)"
file docs/backlog.md "- something"
passes "a backlog directory beside the old file" \
  "::notice::docs/backlog.md is still there; only docs/backlog/ is checked" \
  "docs/backlog: ok, files listed: 1"

# Every form that is read, in one pair of lists, and broken links where nothing
# is read.
good() {
  fresh
  item one
  item two
  item three
  item four
  item five
  item a-long-title
  item 3d-view
  item bracket
  plan first
  plan second
  file docs/topic.md "# Topic"
  file "docs/50% off.md" "# Percent"
  file ../outside.md "# Above the repository"
  file docs/backlog/area/Deep_note.md "# Not an item"
  file docs/backlog/assets.txt
  backlog \
    "# Backlog, after [the topic](../topic.md)" \
    "" \
    "Prose with [an external link](https://example.com/x.md), [mail](mailto:a@b.c)," \
    "[another host](//example.com/x.md), [a heading here](#next), [root](/docs/topic.md)," \
    "[an anchor](../topic.md#a-heading), [a query](../topic.md?plain=1)," \
    "[encoded](../50%%20off.md), [above](../../../outside.md), \\[not](gone.md)," \
    "foo[1](see the note), m[i][j], a \`[code](gone.md)\` span, \`a span" \
    "[over lines](gone.md)\` and <!-- [a comment](gone.md) --> too." \
    "" \
    "Intro lists are free:" \
    "" \
    "- decisions first, see [the topic](../topic.md)" \
    "- read [the format](README.md) and [deeper](area/Deep_note.md) notes" \
    "- [elsewhere](https://example.com/issue)" \
    "- the [other files](assets.txt) there" \
    "" \
    "A \`<!--\` in code opens no comment, and \`\`one \` tick [is](gone.md)\`\` is code." \
    "" \
    "## Next" \
    "" \
    "- [One](one.md)" \
    "- **[Two \`[x]\`](./two.md \"A title\")**" \
    "* _[Three](three.md 'Another')_ <!-- a note on the line -->" \
    "+ [Four [4] \\]](four.md)" \
    "1. [Five](" \
    "   five.md)" \
    "2) [A very long title that prettier wraps over" \
    "   two lines](a-long-title.md)" \
    "## A heading ends a list line" \
    "- [3D view](../backlog/3d-view.md)" \
    "\`\`\`\`markdown" \
    "\`\`\`" \
    "- [Fenced](gone.md) and more" \
    "\`\`\`\`" \
    "~~~" \
    "[Tilde](gone.md)" \
    "~~~" \
    "  \`\`\`" \
    "\`\`\`not the end" \
    "[Still fenced](gone.md)" \
    "  \`\`\`" \
    "Prose right after a fence." \
    "<!--" \
    "\`\`\`" \
    "- [Removed](gone.md)" \
    "-->" \
    "- [Bracket](bracket.md)"
  plans \
    "# Plans" \
    "" \
    "- [First](first.md): in progress, after [the second](second.md)," \
    "  and a second line." \
    "- [Second](second.md): waiting on [the first](first.md)." \
    "- Zeroth: done"
}

good
passes "every form that is read" "docs/backlog: ok, files listed: 8" "docs/plan: ok, files listed: 2"

good
for path in "$repo/docs/backlog/README.md" "$repo/docs/plan/README.md"; do
  { printf '\357\273\277'; awk '{ printf "%s\r\n", $0 }' "$path"; } >"$path.crlf"
  mv "$path.crlf" "$path"
done
passes "CRLF and a byte order mark" "docs/backlog: ok, files listed: 8" "docs/plan: ok, files listed: 2"

more="the list line holds more than its link"

fresh
for name in one two three four five; do item "$name"; done
backlog \
  "- [One](one.md) (#123)" \
  "- [Two](two.md) (ABC-123)" \
  "- **[Three](three.md)** (A1B2-4)" \
  "- **[Four](four.md) (#5)**" \
  "- [A title long enough to wrap](five.md)" \
  "  (#6)"
passes "a ticket number after the link" "docs/backlog: ok, files listed: 5"

# Unstripped, the mark would hide the first list line.
fresh
item one
mkdir -p "$repo/docs/backlog"
printf '\357\273\277- [One](one.md): waiting\n' >"$repo/docs/backlog/README.md"
refused "a list line after a byte order mark" "docs/backlog/README.md:1: $more"

# Files the list does not link.
fresh
item one
item two
backlog "- [One](one.md)"
plan first
plans "# Plans"
refused "an unlisted item and plan" \
  "docs/backlog/two.md:1: is not linked from docs/backlog/README.md" \
  "docs/plan/first.md:1: is not linked from docs/plan/README.md"

fresh
for name in comment span fenced reference angle html; do item "$name"; done
backlog \
  "<!-- [a](comment.md) -->" \
  "\`[b](span.md)\`" \
  "\`\`\`" \
  "[c](fenced.md)" \
  "\`\`\`" \
  "[d][ref] and [ref]" \
  "[e](<angle.md>)" \
  "<a href=\"html.md\">f</a>" \
  "" \
  "[ref]: reference.md"
refused "links that are not read" \
  "docs/backlog/comment.md:1: is not linked from docs/backlog/README.md" \
  "docs/backlog/span.md:1: is not linked from docs/backlog/README.md" \
  "docs/backlog/fenced.md:1: is not linked from docs/backlog/README.md" \
  "docs/backlog/reference.md:1: is not linked from docs/backlog/README.md" \
  "docs/backlog/angle.md:1: is not linked from docs/backlog/README.md" \
  "docs/backlog/html.md:1: is not linked from docs/backlog/README.md"

fresh
item one
plan first
refused "a directory without a list" \
  "docs/backlog/README.md:1: is missing, so nothing in docs/backlog/ is listed" \
  "docs/plan/README.md:1: is missing, so nothing in docs/plan/ is listed"

fresh
item one
file docs/backlog/readme.md "- [One](one.md)"
refused "a list spelled otherwise" \
  "docs/backlog/README.md:1: is missing, so nothing in docs/backlog/ is listed"

fresh
mkdir -p "$repo/docs/backlog/README.md"
refused "a directory as the list" \
  "docs/backlog/README.md:1: is missing, so nothing in docs/backlog/ is listed"

fresh
plan first
file docs/plan/00-index.md "- [First](first.md)"
plans "- [First](first.md)"
refused "the old index beside a new list" \
  "docs/plan/00-index.md:1: the file name must be kebab-case without a leading number, such as 'some-plan.md'" \
  "docs/plan/00-index.md:1: is not linked from docs/plan/README.md"

# Windows copies here instead of linking, which passes all the same.
fresh
file elsewhere/two.md "# Two"
file elsewhere/README.md "# Backlog"
mkdir -p "$repo/docs"
ln -s ../elsewhere "$repo/docs/backlog"
refused "an unlisted item in a linked directory" \
  "docs/backlog/two.md:1: is not linked from docs/backlog/README.md"

# Links to nothing.
fresh
item one
backlog \
  "# Backlog" \
  "- [One](one.md)" \
  "- [Gone](gone.md)" \
  "" \
  "See [a topic](../gone.md#part) and ![shot](shot.png) and" \
  "[a wrapped link" \
  "text](wrapped.md) and [case](One.md) and [root](/one.md)." \
  "\`\`\` inline \`\`\` then [after](after.md)" \
  "[encoded](100%.md%20)"
plans "[Gone](gone.md \"title\")"
refused "links to files that do not exist" \
  "docs/backlog/README.md:3: link to 'gone.md', which does not exist" \
  "docs/backlog/README.md:5: link to '../gone.md#part', which does not exist" \
  "docs/backlog/README.md:5: link to 'shot.png', which does not exist" \
  "docs/backlog/README.md:6: link to 'wrapped.md', which does not exist" \
  "docs/backlog/README.md:7: link to 'One.md', which does not exist" \
  "docs/backlog/README.md:7: link to '/one.md', which does not exist" \
  "docs/backlog/README.md:8: link to 'after.md', which does not exist" \
  "docs/backlog/README.md:9: link to '100%25.md%2520', which does not exist" \
  "docs/plan/README.md:1: link to 'gone.md', which does not exist"

fresh
item one
item two
backlog \
  "- [One](one.md)" \
  "- [Two](two.md)" \
  "" \
  "## Again" \
  "" \
  "- [One again](./one.md#part)"
refused "an item listed twice" \
  "docs/backlog/README.md:6: 'docs/backlog/one.md' is listed twice, first at line 1"

# File names.
fresh
for name in Upper under_score 12-numbered 7 -dash trailing- double--dash; do item "$name"; done
file docs/backlog/shout.MD "# shout"
for name in 01-first 1-first 12-numbered 7 Upper under_score; do plan "$name"; done
backlog \
  "- [a](Upper.md)" \
  "- [b](under_score.md)" \
  "- [c](12-numbered.md)" \
  "- [d](7.md)" \
  "- [e](-dash.md)" \
  "- [f](trailing-.md)" \
  "- [g](double--dash.md)" \
  "- [h](shout.MD)"
plans "[a](01-first.md) [b](1-first.md) [c](12-numbered.md) [d](7.md) [e](Upper.md) [f](under_score.md)"
kebab="the file name must be kebab-case without a leading number, such as 'some-item.md'"
form="the file name must be kebab-case without a leading number, such as 'some-plan.md'"
refused "file names in the wrong form" \
  "docs/backlog/Upper.md:1: $kebab" "docs/backlog/under_score.md:1: $kebab" \
  "docs/backlog/12-numbered.md:1: $kebab" "docs/backlog/7.md:1: $kebab" \
  "docs/backlog/-dash.md:1: $kebab" "docs/backlog/trailing-.md:1: $kebab" \
  "docs/backlog/double--dash.md:1: $kebab" "docs/backlog/shout.MD:1: $kebab" \
  "docs/plan/01-first.md:1: $form" "docs/plan/1-first.md:1: $form" \
  "docs/plan/12-numbered.md:1: $form" "docs/plan/7.md:1: $form" \
  "docs/plan/Upper.md:1: $form" "docs/plan/under_score.md:1: $form"

# List lines that link an item and hold more.
# holds_more <label> <list line...>: the problem is at line 3.
holds_more() {
  local label=$1
  shift
  fresh
  item one
  item two
  backlog "[Two](two.md)" "" "$@"
  refused "$label" "docs/backlog/README.md:3: $more"
}

holds_more "text after the link" "- [One](one.md): waiting"
holds_more "text before the link" "- Next: [One](one.md)"
holds_more "two links" "- [One](one.md), [Two](two.md)"
holds_more "a task box" "- [ ] [One](one.md)"
holds_more "an image of an item" "- ![One](one.md)"
holds_more "a wrapped note" "- [One](one.md)" "  waiting on upstream"
holds_more "a lazy continuation" "- [One](one.md)" "waiting on upstream"
holds_more "a star list line" "* [One](one.md) soon"
holds_more "a plus list line" "+ [One](one.md) soon"
holds_more "an ordered list line" "1. [One](one.md) soon"
holds_more "a parenthesis list line" "1) [One](one.md) soon"
holds_more "a status in parentheses" "- [One](one.md) (done)"
holds_more "a ticket number with a letter" "- [One](one.md) (#12a)"
holds_more "text after a ticket number" "- [One](one.md) (#12) soon"
holds_more "a ticket key in small letters" "- [One](one.md) (abc-12)"
holds_more "a ticket key that starts with a digit" "- [One](one.md) (1AB-12)"
holds_more "a ticket number before the link" "- (#12) [One](one.md)"
holds_more "a nested line" "- [One](one.md)" "  - waiting on upstream"
holds_more "an indented paragraph" "- [One](one.md)" "" "  Waiting on upstream."
holds_more "a paragraph indented by a tab" "- [One](one.md)" "" $'\tWaiting on upstream.'
holds_more "an indented fence" "- [One](one.md)" "  \`\`\`" "  x" "  \`\`\`"
holds_more "an indented fence after a blank line" "- [One](one.md)" "" "  ~~~" "  ~~~"
holds_more "an indented line past a comment" "- [One](one.md)" "<!-- a note -->" "  waiting"

fresh
item one
item two
backlog \
  "- [One](one.md)" \
  "" \
  "Prose after a blank line." \
  "" \
  "- [Two](two.md)" \
  "<!-- a note -->" \
  "Prose after a comment."
passes "an unindented line ends the list line" "docs/backlog: ok, files listed: 2"

fresh
item one
backlog \
  "- [One](one.md)" \
  "" \
  "  \`\`\`" \
  "  x" \
  "  \`\`\`" \
  "<!--" \
  "-->" \
  "" \
  "  see [this](gone.md)"
refused "line numbers inside a list line" \
  "docs/backlog/README.md:1: $more" \
  "docs/backlog/README.md:9: link to 'gone.md', which does not exist"

# Below the first `##`, every list line links an item.
none="the list line links no item"
fresh
item one
file docs/backlog/area/deep.md "# Deep"
backlog \
  "# Backlog" \
  "" \
  "- an intro line" \
  "" \
  "## Next" \
  "" \
  "- [One](one.md)" \
  "- Fix the frobnicator: waiting on upstream" \
  "- [elsewhere](https://example.com/issue)" \
  "- [the format](README.md)" \
  "- [deeper](area/deep.md)" \
  "-" \
  "- [Gone](gone.md)" \
  "" \
  "### Area" \
  "" \
  "1. another"
refused "list lines without an item" \
  "docs/backlog/README.md:8: $none" "docs/backlog/README.md:9: $none" \
  "docs/backlog/README.md:10: $none" "docs/backlog/README.md:11: $none" \
  "docs/backlog/README.md:12: $none" \
  "docs/backlog/README.md:13: link to 'gone.md', which does not exist" \
  "docs/backlog/README.md:17: $none"

fresh
item one
plan first
backlog "# Backlog" "- an intro line" "### Not a second-level heading" "- another" "- [One](one.md)"
plans "# Plans" "## Done" "- Zeroth: done" "- [First](first.md): open"
passes "lists above the first ## and plan lines are free"

# What the scanner skips is not checked, and indented code is not skipped.
fresh
backlog "[a](<gone.md>) [b][r] [d](gone(1).md)" "" "[r]: gone.md"
passes "dead links in forms that are not read"

fresh
backlog "An example:" "" "    [a](gone.md)"
refused "a dead link in indented code" \
  "docs/backlog/README.md:3: link to 'gone.md', which does not exist"

# Nothing in a link or a file name starts a workflow command: `%` and carriage
# returns are escaped, and `,` and `:` in the file property. Git Bash has no
# file names with a carriage return or a colon.
fresh
backlog $'[x](a\rb.md)'
refused "a carriage return in a link" \
  "docs/backlog/README.md:1: link to 'a%0Db.md', which does not exist"

fresh
backlog "# Backlog"
item "a,b%c"
if run; then fail "bad names were accepted"; fi
says "a comma and a percent" \
  "::error file=docs/backlog/a%2Cb%25c.md,line=1::docs/backlog/a,b%25c.md:1: is not linked from docs/backlog/README.md"
echo "ok: a comma and a percent in a file name"

case ${OSTYPE:-} in
  msys* | cygwin*) echo "skip: a carriage return and a colon in a file name" ;;
  *)
    fresh
    backlog "# Backlog"
    item $'a:\rb'
    if run; then fail "a bad name was accepted"; fi
    says "a carriage return and a colon" \
      "::error file=docs/backlog/a%3A%0Db.md,line=1::docs/backlog/a:%0Db.md:1: is not linked from docs/backlog/README.md"
    echo "ok: a carriage return and a colon in a file name"
    ;;
esac

# The annotation names the file as a path of the checkout. A leading `./` and a
# trailing slash are not part of it.
dot_slash=./
fresh
backlog "[Gone](gone.md)"
for directory in . "$dot_slash" sub/dir "${dot_slash}sub/dir/"; do
  if run "$directory"; then fail "a broken link was accepted"; fi
  want=docs/backlog/README.md
  [[ $directory == *sub/dir* ]] && want=sub/dir/$want
  says "working-directory '$directory'" \
    "::error file=$want,line=1::$want:1: link to 'gone.md', which does not exist"
done
echo "ok: annotations"

# A tool that fails, fails the check: it does not read as nothing to report.
# broken <tool> <repository lines...>
broken() {
  local tool=$1 bin
  shift
  fresh
  backlog "$@"
  mkdir -p "$scratch/fake-$tool"
  printf '#!/bin/sh\nexit 3\n' >"$scratch/fake-$tool/$tool"
  chmod +x "$scratch/fake-$tool/$tool"
  # As PATH wants it: Git Bash splits a `D:\` path at the colon.
  bin=$(cd "$scratch/fake-$tool" && pwd)
  if (PATH="$bin:$PATH" && run); then fail "a failing $tool was accepted"; fi
  echo "ok: a failing $tool refused"
}
broken awk "[Gone](gone.md)"
broken find "# Backlog"

echo "all docs-lists tests passed"
