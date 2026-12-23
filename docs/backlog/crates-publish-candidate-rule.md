# The `crates-publish` release candidate rule misses two cases

2026-12-14

A dry run is strict when some published crate is missing at its tree version
([README](../../README.md#crates-publish) describes the rule).

- A repository that bumps crates one by one is a candidate as soon as any one is
  bumped, and an unbumped changed sibling then fails its dry run; with a shared
  workspace version that is the cut itself.
- A cut that only adds a new crate while another published crate changed without
  a bump is not a candidate: the dry run passes with warnings, and the real run
  fails at its preflight, before any upload (safe, but late).

A crate name reserved with an older version, or taken by someone else, also
counts as bumped; the preflight `::notice::` names it. None of these has come
up. A fix needs a rule for a "new" crate other than "no version on the index".
