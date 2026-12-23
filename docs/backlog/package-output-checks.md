# Published packaging files are only partly checked

2026-12-14

What reaches the tap, the bucket and the AUR passes the actions' own checks and,
for a formula, `brew style`. Real releases have pushed all three; nothing checks
them further.

- **`brew audit` is not run.** It takes a formula in a tap, so it needs a
  throwaway tap (`brew tap-new --no-git`, copy, `brew audit --formula`). Whether
  it loads a `depends_on :macos` formula on Linux, and whether `--strict` and
  `--online` suit a release that exists only at publish time, is not known.
- **A Scoop manifest is never run through Scoop:** not its `schema.json`, not
  `scoop checkver` or `scoop install`. Options: a pinned schema and a JSON
  Schema validator (a new dependency), or a Windows job that installs from a
  local bucket.
- **A `scoop-bucket` template keeps what the checks do not forbid:** unknown
  top-level keys, a top-level `url` or `hash` beside `architecture`, duplicate
  keys (`jq` keeps the last; that Scoop does is assumed).
- **`scoop-bucket` joins several licenses with `|`** from memory of Scoop's
  convention. No publishing repository has more than one; check Scoop's docs
  before the first one does.
- **A template's completions and man output are not checked.** The generated
  files refuse a failing binary and an empty output; a `template` is used as
  written. One that pipes into `install -Dm644 /dev/stdin`, as
  `tests/fixtures/alpine-apk/tmxr` does, installs an empty file when the binary
  fails (abuild runs `package()` with errexit and without pipefail: read in
  `abuild.in`, not run). No repository's template pipes today.
