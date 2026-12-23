# Print the inline links of a list README of docs-lists, one per line,
# tab-separated: the link's line, the line of the list item holding it (0
# outside one), 1 when the item is that link and nothing else but emphasis and a
# ticket number after it, and the destination. A list item below the first `##`
# also gets a line of its own, after its links: 0, its line, 0, nothing.
#
# Only `[text](target "title")` is read, outside code spans, fenced code and
# HTML comments; a file linked any other way counts as not listed. POSIX awk
# without interval expressions, for the awks of macOS and Ubuntu.

# Where the run of exactly n backticks that closes a code span ends in s, or 0.
function closing(s, n,   at) {
  at = 0
  while (match(s, /`+/)) {
    at += RSTART + RLENGTH - 1
    if (RLENGTH == n) return at
    s = substr(s, RSTART + RLENGTH)
  }
  return 0
}

# The line without its HTML comments; a `<!--` in a code span is not one.
function uncomment(s,   out, c, b, n, end) {
  out = ""
  while (s != "") {
    if (in_comment) {
      c = index(s, "-->")
      if (!c) return out
      s = substr(s, c + 3)
      in_comment = 0
      continue
    }
    c = index(s, "<!--")
    b = index(s, "`")
    if (b && (!c || b < c)) {
      match(substr(s, b), /^`+/)
      n = RLENGTH
      end = closing(substr(s, b + n), n)
      out = out substr(s, 1, b + n - 1 + end)
      s = substr(s, b + n + end)
    } else if (c) {
      out = out substr(s, 1, c - 1)
      s = substr(s, c + 4)
      in_comment = 1
    } else {
      return out s
    }
  }
  return out
}

# Print what the block gathered so far holds, a paragraph or a list item.
function flush(   i, n, c, run, depth, opened, from, first, last, rest, target, head) {
  match(block, /^[ \t]*[*_]*/)
  first = RLENGTH + 1
  match(block, /[*_]*[ \t\n]*$/)
  last = RSTART - 1
  # A ticket number, `(#123)` or `(ABC-123)`, may follow the link.
  rest = substr(block, 1, last)
  if (match(rest, /[ \t\n]+\((#[0-9]+|[A-Z][A-Z0-9]*-[0-9]+)\)$/)) {
    rest = substr(rest, 1, RSTART - 1)
    match(rest, /[*_]*[ \t\n]*$/)
    last = RSTART - 1
  }
  n = length(block)
  depth = 0
  for (i = 1; i <= n; i++) {
    c = substr(block, i, 1)
    if (c == "\\") {
      i++
    } else if (c == "`") {
      match(substr(block, i), /^`+/)
      run = RLENGTH
      i += run - 1 + closing(substr(block, i + run), run)
    } else if (c == "[") {
      opened[++depth] = i
    } else if (c == "]" && depth) {
      from = opened[depth--]
      if (match(substr(block, i + 1), /^\([ \t\n]*[^ \t\n()<]*([ \t\n]+("[^"]*"|'[^']*'))?[ \t\n]*\)/)) {
        target = substr(block, i + 2, RLENGTH - 2)
        i += RLENGTH
        sub(/^[ \t\n]+/, "", target)
        if (match(target, /[ \t\n]/)) target = substr(target, 1, RSTART - 1)
        head = substr(block, 1, from)
        printf "%d\t%d\t%d\t%s\n", start + gsub(/\n/, "", head), item,
          (from == first && i == last), target
      }
    }
  }
  if (item && below) printf "0\t%d\t0\t\n", item
  block = ""
  item = 0
}

# Begin a block; `in_item` is set for a list item.
function begin(text, in_item) {
  flush()
  block = text
  start = NR
  item = in_item ? NR : 0
  gap = 0
}

NR == 1 { sub(/^\357\273\277/, "") }

{ sub(/\r$/, "") }

# A list item stays open over blank lines and takes every indented one, fences
# too, until an unindented line. Each line it takes adds one to the block, so a
# link's line comes out right.
fence != "" {
  s = $0
  sub(/^[ \t]+/, "", s)
  if (s ~ /^(`+|~+)[ \t]*$/ && index(s, fence) == 1) fence = ""
  if (item) block = block "\n"
  next
}

!in_comment && /^[ \t]*(```+[^`]*$|~~~)/ {
  if (item && /^(  |\t)/) block = block "\n..."
  else flush()
  match($0, /`+|~+/)
  fence = substr($0, RSTART, RLENGTH)
  next
}

{ s = uncomment($0) }

# A line that is blank, or only a comment, ends a paragraph, though not yet a
# list item.
s ~ /^[ \t]*$/ {
  block = block "\n"
  gap = 1
  next
}

item && s ~ /^(  |\t)/ {
  block = block "\n" s
  gap = 0
  next
}

s ~ /^ ? ? ?#+([ \t]|$)/ {
  begin(s, 0)
  flush()
  if (s ~ /^ ? ? ?##([ \t]|$)/) below = 1
  next
}

match(s, /^[ \t]*([-*+]|[0-9]+[.)])([ \t]+|$)/) {
  begin(substr(s, RLENGTH + 1), 1)
  next
}

block != "" && !gap {
  block = block "\n" s
  next
}

{ begin(s, 0) }

END { flush() }
