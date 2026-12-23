# 07 — refactor: file sizes, seams, names and shell idiom

## Status

**Planned** (2026-12-23), asked for by the owner. Nothing is done, and nothing
starts until the owner says so. The rules are in [AGENTS.md](../../AGENTS.md):
the organisation block and "This project", where the project section wins.

## Survey

The size limits are read as covering workflow YAML and shell. `README.md` is
documentation, so they do not cover it. There is no tracked `.py`, `.mjs` or
`.js` file and no product Rust; the crates in `tests/fixtures/` are test data.

Lines are `wc -l` of 2026-12-23. Scripts and workflows hold no inline tests, so
each count is all production. A slice that changes a listed file measures it
again.

| File                        | Lines | Verdict                                                                                                              |
| --------------------------- | ----: | -------------------------------------------------------------------------------------------------------------------- |
| `.github/workflows/ci.yml`  | 2,136 | split: one reusable workflow per action's tests, `test-<action>.yml`; `ci.yml` keeps lint, the calls and `ci-result` |
| `crates-publish/publish.sh` |   634 | split: `registry.sh`, `compare.sh`, `upload.sh`, `order.sh`                                                          |
| `brew-tap/lib.sh`           |   477 | split: `render.sh`, `check.sh`; the input checks and target helpers stay                                             |
| `brew-tap/build.sh`         |   321 | the formula checks go to `brew-tap/check.sh`                                                                         |
| `aur-bin/build.sh`          |   321 | the `.SRCINFO` checks go to `aur-bin/check.sh`                                                                       |
| `scoop-bucket/build.sh`     |   295 | the manifest checks go to `scoop-bucket/check.sh`                                                                    |
| `aur-bin/lib.sh`            |   208 | split: `render.sh`, `check.sh`                                                                                       |
| `scoop-bucket/lib.sh`       |   146 | leave: short, the helpers of one package format (decision 3)                                                         |
| `alpine-apk/lib.sh`         |   120 | leave: short, the helpers of one package format (decision 3)                                                         |
| `lib/crate-metadata.sh`     |   243 | template filling (`template_uses`, `fill_placeholders`) goes to `lib/template.sh`                                    |
| `lib/package-checks.sh`     |   120 | tag, asset and checksum helpers go to `lib/release.sh`, `unfilled_placeholders` to `lib/template.sh`                 |
| `lib/ssh-push.sh`           |   121 | `set_output` goes to `lib/report.sh`                                                                                 |
| `rust-checks/action.yml`    |   358 | leave the file (declarative steps); its inline shell moves to scripts                                                |

No test file is past the test limit. Every `action.yml`, every script and
library outside `tests/`, and `ci.yml` were read in full. The test scripts were
skimmed (parts read, functions compared by script), as were the headings of
`README.md`. The fixtures were not read. The other files have nothing to split.

### `ci.yml` after the split

A called workflow is one job to its caller, so `needs` in `ci.yml` still reaches
every result through the calling job, and `ci-result` keeps its own `jq`.

| New file                  | Jobs it takes                                                                     | Lines today |
| ------------------------- | --------------------------------------------------------------------------------- | ----------: |
| `test-alpine-apk.yml`     | `test-alpine-apk-script`, `selftest-alpine-apk`, `-refusals`                      |         155 |
| `test-aur-bin.yml`        | `test-aur-bin-script`, `selftest-aur-bin`, `-refusals`                            |         239 |
| `test-brew-tap.yml`       | `test-brew-tap-script`, `test-brew-tap-install`, `selftest-brew-tap`, `-refusals` |         376 |
| `test-scoop-bucket.yml`   | `test-scoop-bucket-script`, `selftest-scoop-bucket`, `-refusals`                  |         341 |
| `test-crates-publish.yml` | `test-crates-publish-script`, `selftest-crates-publish`                           |          74 |
| `test-github-release.yml` | `test-github-release-script`, `selftest-github-release`                           |          60 |
| `test-check-actions.yml`  | `test-check-actions-script`, `selftest-cargo-deny`, `-audit`, `selftest-machete`  |         218 |
| `test-rust-setup.yml`     | `test-rust-actions-script`, the `selftest-rust-setup*` jobs                       |         194 |
| `test-miri.yml`           | `test-miri-script`, `selftest-miri`                                               |          54 |
| `test-rust-checks.yml`    | `test-rust-checks-script`, `selftest-rust-checks`, `-planted`                     |         213 |
| `test-ci-verdict.yml`     | `test-ci-verdict-script`, both `verdict-fixture-*`, `selftest-ci-verdict`         |          95 |

`ci.yml` keeps `actionlint`, `shellcheck`, `test-crate-metadata-script` (a
shared library, not an action), the calls and `ci-result`.

Each new workflow starts with `on: workflow_call` and
`permissions: contents: read`, and has **no `concurrency` block**. In a called
workflow `github.workflow` is the caller's name, so a copied block would share
the caller's group and cancel the calling run.

## Long functions

| Function                                                          | Cut at                                                                              |
| ----------------------------------------------------------------- | ----------------------------------------------------------------------------------- |
| `load_crate_metadata` (`lib/crate-metadata.sh`)                   | run `cargo metadata`; check membership; check the kryptic table; read the fields    |
| `publish_crate` (`publish.sh`)                                    | the landed check (the same `case` three times); the 429 wait; the resolver-lag wait |
| `render_generated` (`aur-bin`)                                    | header; sources and checksums; `package()`                                          |
| `render_generated` (`brew-tap`)                                   | header; the url section; `install` and `test`                                       |
| `render_generated` (`alpine-apk`)                                 | header; `package()`                                                                 |
| `build_mode` (`tests/brew-tap.sh`)                                | run the mode; check the metadata lines; check the outputs and the `brew` call       |
| top level of `publish.sh`                                         | `publish_order`, `compare_published`, `rehearse`                                    |
| top level of the `aur-bin`, `brew-tap`, `scoop-bucket` `build.sh` | `check_srcinfo`, `check_formula`, `check_manifest`                                  |

`formula_pairs` stays whole (one `awk` program), as does `render_docs` (mostly
generated text).

## Names

Exceptions stated in "This project" stay: kebab-case inputs, outputs and
metadata keys; `clippy-feature-sets` as `INPUT_FEATURE_SETS`; `token` as
`GH_TOKEN`. Env variables have no one prefix, so none is renamed for its prefix.
Only the two that follow a renamed input change.

### Seen by users

Breaking renames. The callers were read from each sibling repository's
`.github/workflows` at its local `origin/HEAD`. They pin a commit SHA with a
version comment, at releases from v0.6.4 to v0.9.0, so nothing changes for one
until its pin moves.

| Old                 | New               | Kind  | Callers to change                                                                                                                                                                                                                                          |
| ------------------- | ----------------- | ----- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `extra-clippy-args` | `clippy-args`     | input | `rust-checks` in `ci.yml` of crcbl, dsplr, gatr, gpur, grft, heapr, hjkl, hrdr, hudr, inbx, krypt, langr, lyr, pikr, rngr, sqeel, tikr, tmxr, ttyr; dsplr's `.github/scripts/test-scope-pr.py`, which asserts that step's inputs; hrdr's `docs/release.md` |
| `save-if`           | `cache-save-if`   | input | only under `uses: …/rust-checks`: three steps in crcbl's `ci.yml`, one in infr's `ci.yml`. The other `save-if` keys there belong to `Swatinem/rust-cache` and stay                                                                                         |
| `index-wait`        | `index-wait-secs` | input | none passes it; crcbl's backlog plans to pass it                                                                                                                                                                                                           |

`clippy-args` joins `clippy-feature-sets` under one family prefix, as
`nextest-args` is. `cache-save-if` is what `rust-setup` calls the same setting.

A caller changes the key in its `with:`. **An old key left there is a trap:**
GitHub only warns about an unknown input and runs with the default (not tried
here). Clippy would lint without the caller's features, and the cache would be
saved on every ref. See decision 1.

No other input, output, default or metadata key needs a rename. `url`
(`aur-bin`, `alpine-apk`) and `homepage` (`brew-tap`, `scoop-bucket`) follow the
package format each writes.

### Internal

| Old                                           | New                                                | Kind                 |
| --------------------------------------------- | -------------------------------------------------- | -------------------- |
| `MAX_ATTEMPTS`                                | `RATE_LIMIT_ATTEMPTS`                              | constant             |
| `FALLBACK_WAIT_SECS`                          | `RATE_LIMIT_RETRY_DELAY_SECS`                      | constant             |
| `SERVER_ERROR_WAIT_SECS`                      | `SERVER_ERROR_RETRY_DELAY_SECS`                    | constant             |
| `LAG_RETRY_SECS`                              | `LAG_RETRY_DELAY_SECS`                             | constant             |
| `APK_DESCRIPTION_MAX`, `BREW_DESC_MAX`        | `APK_DESCRIPTION_MAX_CHARS`, `BREW_DESC_MAX_CHARS` | constant             |
| `on` (`rust-checks/run.sh`)                   | `is_on`                                            | function             |
| `is_version` (`alpine-apk`)                   | `is_apk_version`                                   | function (and tests) |
| `quoted_words` (`aur-bin`, `brew-tap`)        | `bash_words`, `ruby_words`                         | function             |
| `published_cksum`                             | `index_version_entry`                              | function             |
| `INPUT_INDEX_WAIT`, `INPUT_EXTRA_CLIPPY_ARGS` | `INPUT_INDEX_WAIT_SECS`, `INPUT_CLIPPY_ARGS`       | env, with the inputs |

## Shell and Python idiom

There is no `.py` file. The only Python is a one-line free-port program and
`python3 -m http.server`; `git grep -o 'python3 -c' -- .github tests` finds the
program 10 times. Slices 1 and 22 leave one.

Every executable script outside the fixtures sets `set -euo pipefail`
(`build-in-alpine.sh` is POSIX `sh` with `set -eu`), and sourced libraries
rightly set nothing. What is left:

- **Repeated helpers.** `fail` in 7 scripts
  (`git grep -c '^fail() {' -- ':!tests'`), `set_output` in 2
  (`git grep -c '^set_output() {'`), `uses` in 4 `build.sh`
  (`git grep -c '^uses() '`), `fetch_checksum` in 3
  (`git grep -c '^fetch_checksum() {'`), the localhost test-URL check in 4 files
  (`git grep -c 'must be an http://127.0.0.1' -- ':!tests'`), the tag-to-version
  block in 4
  (`git grep -c "does not start with 'v'; set version" -- ':!tests'`).
  `is_asset_pattern` and `expand_asset` have `{ARCH}` twins in `aur-bin/lib.sh`.
  Each becomes one helper in `lib/`.
- **Hidden parameters.** `uses` reads the caller's `template`; `render_docs`
  reads `completions` and `man`; `ssh_push` needs the caller to define `fail`.
  They become arguments, or the helper's library provides them.
- **Unquoted list loops.** 38 loops
  (`git grep -nE '^\s*for [a-z_]+ in (\$[A-Za-z0-9_{]+ ?)+; do' -- ':!tests' | wc -l`)
  split a string and also expand globs. Each list is read once into an array.
  Where an unvalidated input goes through one, it is a bug (slice 27).
- **Booleans as strings.** `rust-checks` does not validate `fmt`, `doc`,
  `audit`, `deny`, `machete` or `doc-tests`
  ([backlog](../backlog/rust-checks-misspelt-boolean.md)). The fix is a bug fix,
  and lands before slice 1.
- **Shell inside `action.yml`,** which neither shellcheck nor actionlint reads:
  the toolchain sync step, twice (`rust-setup`, `rust-checks`), and the
  `RUSTDOCFLAGS` lines of the `doc` step. They become
  `rust-setup/sync-toolchain.sh` and part of `rust-checks/run.sh`.
- **Shared test harness.** `check_eq` is defined in 5 test scripts
  (`git grep -c '^check_eq() {' -- tests`), and `fail`, `check_ok`, `check_no`,
  `cleanup` and the local release server are copied beside it. They move to
  `tests/harness.sh`.
- **Small ones.** Two `shellcheck disable=SC2016` lines give no reason (one in
  `tests/aur-bin.sh`, one in `tests/rust-checks.sh`). `line` in
  `load_crate_metadata` is not `local`.

## Slices, in build order

Each slice is one coder and one review. A move commit only moves, one move per
commit. A moved function keeps its old path: the old file sources the new one.
The two bug fixes are backlog items
([boolean](../backlog/rust-checks-misspelt-boolean.md),
[formula test](../backlog/brew-tap-formula-test-binary.md)), placed here because
of their order. Each comes with a test seen to fail first and a changelog line.

**Fix A, before slice 1 and any rename:** `rust-checks` refuses a misspelt
boolean. `fmt`, `doc`, `audit`, `deny` and `machete` take `true`, `false` or
empty. `doc-tests` takes `true` or `false` only: it defaults to `true`, so an
empty value would turn it off.

Then two slices that the `ci.yml` moves need: the server step is copied into six
jobs, so it becomes one script before those jobs move; and the split opens gaps
that only a check closes.

1. **`tests/serve-release.sh`** (cut): the "Serve the fixture release's
   checksums" step of the six `aur-bin`, `brew-tap` and `scoop-bucket` self-test
   jobs. Proof: the script's body against the old step; the six jobs green.
   Keep: the three `*_TEST_BASE_URL` names in `GITHUB_ENV`.
2. **`tests/ci-wiring.sh`** (new check, with its job): every `test-*.yml` is
   called by `ci.yml`; every job of `ci.yml` but `ci-result` and the two
   `verdict-fixture-*` is in its `needs`; no job in a `test-*.yml` has an `if:`
   beyond the two of the `ci-verdict` jobs; every `test-*.yml` has
   `on: workflow_call`, `permissions: contents: read` and no `concurrency`.
   Proof: seen to fail on each.
3. **Packaging workflows** (4 moves): `alpine-apk`, `aur-bin`, `brew-tap`,
   `scoop-bucket`. Proof: each job block compared byte for byte by script; the
   run lists the same jobs and matrix legs. Keep: job ids and names.
4. **The other workflows** (7 moves): `crates-publish`, `github-release`,
   `check-actions`, `rust-setup`, `miri`, `rust-checks`, `ci-verdict`. As
   slice 3. Keep: the real `needs` of `selftest-ci-verdict`, and the skipped
   fixture. Then remove the `verdict-fixture-*` exception from
   `tests/ci-wiring.sh`.

Next, `publish.sh`. A file that reads a variable set elsewhere fails shellcheck
when checked alone (SC2154 for `workdir`, `token` and `verify_args`), so its
functions take them first.

5. **`publish.sh`** (refactor): the functions that read `workdir`, `token` or
   `verify_args` take them as arguments. Proof: `tests/crates-publish.sh` green.
   Keep: the token never leaves the publish call.

Moves, one source file each. Proof for each: old and new lines compared by a
script first shown to catch a planted change; the sorted `ok:` lines of the
action's test scripts the same before and after, duplicates counted; shellcheck
on every new file.

6. **`publish.sh`** (3 moves): `registry.sh` (`USER_AGENT`, `test_url`, the
   index and API URLs, `INDEX_POLL_SECS`, the reads, `wait_for_index`),
   `compare.sh` (`differing_files`, and `DOWNLOAD_URL`, which only it reads),
   `upload.sh` (retry constants, `check_landed`, `publish_crate`). Keep:
   `lib.sh` stays pure. `DOWNLOAD_URL` is set through `test_url`, so
   `publish.sh` sources `registry.sh` first, where the URLs are set today: a bad
   test URL is still reported before the other input checks. The shared
   `readonly INDEX_URL API_URL DOWNLOAD_URL` line is split between the two
   files.

**Fix B, before slice 7:** the generated `brew-tap` formula's `test` block runs
only a binary the formula installs.

7. **`brew-tap/lib.sh`**: `render.sh` (`license_value`, `quoted_words`,
   `url_block`, `os_blocks`, `brew_arch_of`, `render_docs`, `render_generated`,
   `render_template`) and `check.sh` (`formula_pairs`,
   `unfilled_formula_placeholders`). `placeholder_of`, `target_os` and
   `target_cpu` stay. Keep: `tests/brew-tap*.sh` still source `lib.sh`.
8. **`aur-bin/lib.sh`**: `render.sh` (`quoted_words`, `emit_generated_file`,
   `render_generated`, `render_aur_license`, `render_template`) and `check.sh`
   (`srcinfo_values`). `is_dependency`, `is_arch_list` and the two `{ARCH}`
   asset helpers stay in `lib.sh`.
9. **`lib/crate-metadata.sh`**: `lib/template.sh`.
10. **`lib/package-checks.sh`**: `lib/release.sh`, and `unfilled_placeholders`
    into `lib/template.sh`.

Cuts. Proof for each: the reviewer puts the pieces back and compares them with
the old code; the action's tests green; error messages word for word, since
tests assert them. A function cut into another file takes what it reads as
arguments (SC2154 again).

11. **`brew-tap/build.sh`**: `check_formula` into `check.sh`.
12. **`scoop-bucket/build.sh`**: `check_manifest` into a new `check.sh`.
13. **`aur-bin/build.sh`**: `check_srcinfo` into `check.sh`. It sets `pkgname`,
    `srcinfo_pkgver` and `srcinfo_pkgrel`, which `build.sh` writes as outputs.
    It does not print them, so a failure's message is never captured as a value.
14. **`publish.sh`**: `publish_order` (in `order.sh`), `compare_published` (in
    `compare.sh`), `rehearse`. Call each bare, never in an `if` or left of `||`:
    that would turn `errexit` off inside it. Keep: every `set_output` still
    happens.
15. **`upload.sh`**: `publish_crate` at the steps above. Keep: `errexit` is off
    in a function called left of `||`, so each step still returns explicitly.
16. **Reporting and templates**: first move `set_output` from `lib/ssh-push.sh`
    into `lib/report.sh`, in its own commit; then one `fail` and `set_output`
    there, and `uses` becomes `template_wants <template> <KEY>` in
    `lib/template.sh`.
17. **Tag, URL and flag helpers** in `lib/release.sh`: flag checks, tag to
    version, the release base URL with its test hook. Keep: `alpine-apk` still
    refuses `+`.
18. **Checksum and asset helpers** in `lib/release.sh`: `fetch_checksum`, one
    asset pattern helper for `{ARCH}` and `{TARGET}`. Point the `curl -fsSL`
    greps of `tests/aur-bin.sh`, `tests/brew-tap.sh` and `tests/scoop-bucket.sh`
    at `lib/release.sh`, and see each still fail without the flag.
19. **`load_crate_metadata`** at the steps above, with `local line`.
20. **`render_generated`** (`aur-bin`, `brew-tap`, `alpine-apk`; one commit
    each). `render_docs` takes `completions` and `man` as arguments. Proof: the
    rendered files of every test fixture byte identical.
21. **Inline `action.yml` shell** into `sync-toolchain.sh` and `run.sh`. Keep:
    `tests/rust-checks.sh` still finds the two actions' setup steps alike.
22. **`tests/harness.sh`**: the shared helpers, and the two missing disable
    reasons. `serve-release.sh` uses the harness's server. Proof: the same `ok:`
    lines; one test broken on purpose still fails.
23. **`build_mode`** (`tests/brew-tap.sh`) at the steps above. Proof: the same
    `ok:` lines.

Renames, one commit each, all proven by the tests green and `git grep -w` of the
old name finding only the changelog and any refusal of it.

24. **Internal names**: the constants and functions of the internal table.
25. **`rust-checks`** `clippy-args` and `cache-save-if`, with `Breaking`
    changelog entries and `README.md`. If decision 1 keeps the old names to
    refuse them, the refusal is a step before `install`, with an id that
    `SETUP_OUTCOMES` lists. `tests/rust-checks.sh` compares those steps with
    `rust-setup`'s, so it must be told to expect it.
26. **`crates-publish`** `index-wait-secs`, the same way. Ship 25 and 26 in one
    minor release.

Idiom.

27. **List loops into arrays.** A test with a glob in `binaries` and `depends`,
    seen to fail first. The bug: the `for word in $binaries` and `$depends`
    loops of the `build.sh` files (and `$license`, and `doc_binaries_problem`)
    expand globs against the working directory, while the rendered file takes
    the text as written, so `lib?` passes when a file `libs` exists and `lib?`
    is what gets written (bash behaviour checked with a stand-alone loop). It
    needs a matching file and an odd input. `aur-bin`'s `files` loop expands
    globs too, so a changelog line says `files` no longer does.

## What breaks silently here

- **The shellcheck line in `ci.yml`** names each directory, and `tests/*.sh`
  does not reach a subdirectory. A new directory must be added there and in
  `AGENTS.md`'s copy of the line. New `.sh` files in listed directories are
  covered.
- **A new library checked alone** can raise SC2154 or SC2034 for a variable set
  or read in another file. Pass it as an argument before reaching for a disable.
- **A workflow that `ci.yml` does not call never runs,** and a call missing from
  `ci-result`'s `needs` gates nothing.
- **A skipped job inside a called workflow** leaves the calling job successful,
  where today a skipped needed job turns `ci-result` red (not tried here). Slice
  2 guards it.
- **A `concurrency` block copied into a called workflow** cancels the calling
  run. Slice 2 guards it.
- **The `brew-tap`, `aur-bin` and `scoop-bucket` tests grep `build.sh` for
  `curl -fsSL`,** which slice 18 moves.
- **CI runs on pull requests, pushes to `main` and `v*` tags only.** A pushed
  branch alone proves nothing: each slice needs a pull request before it lands.
- **Check names change** to `<call> / <job>`. The repository's rulesets require
  no status check on `main` (read 2026-12-23: deletion and non-fast-forward
  only), so no merge rule breaks.
- **Tests read `action.yml` by `sed` and `awk`:** `tests/alpine-apk.sh` and
  `tests/aur-bin.sh` (default image), `tests/brew-tap.sh` (default targets),
  `tests/check-actions.sh` and `rust-checks/tools.sh` (version defaults),
  `tests/check-fixtures.sh` (the command), `tests/rust-actions.sh` (pins),
  `tests/rust-checks.sh` (steps compared with `rust-setup`'s, and the
  `SETUP_OUTCOMES` and `OUTCOMES` blocks by name). The self-test jobs do too.
- **`source` paths** are relative to `BASH_SOURCE`, with a
  `# shellcheck source=` line that must follow a move. `aur-bin` and
  `alpine-apk` mount their own directory into a container.
- **Docs:** `README.md` (input tables, "Development"), `action.yml`
  descriptions, the env headers atop each script, and `AGENTS.md`'s project
  section, which names `ci.yml`'s jobs and lines. Update in the same commit.

## Checks

Per slice: `actionlint` v1.7.12 and the shellcheck line from `AGENTS.md`;
`tests/<name>.sh` for every action whose files changed, and all of them for a
change in `lib/` or the harness; prettier on changed markdown.

Only CI proves: the self-test jobs (the only thing that runs `action.yml`), the
macOS and Windows legs, and the reusable-workflow wiring. `tests/alpine-apk.sh`
and `tests/aur-bin.sh` need docker, and `tests/brew-tap-install.sh` Homebrew. No
slice can prove a real push or publish; only a caller's release does.

## Order against other plans and open branches

No branch but `main` and no pull request is open (2026-12-23).

- [04 — `release-verify`](04-release-verify.md): do slices 1 to 4 first, so its
  self-test starts as `test-release-verify.yml`. After slice 16 it uses
  `lib/report.sh`.
- Slices 25 and 26 change callers. Land them early, before more repositories
  copy the old names; each caller renames the key in the commit that moves its
  pin.

## Left alone

- `README.md` and `CHANGELOG.md`: documentation, outside the size limits.
- Test scripts: all under the test limit.
- `ci-result`'s inline `jq`: [declined](../declined.md) records why.
- `github-release/release.sh`, `resolve-toolchain.sh`, the verdict scripts: one
  job each, read top to bottom.
- The `${{ a || b }}` output chains in the self-tests: a move changes nothing,
  and one step per mode keeps each mode readable.
- The [downgrade and push race](../backlog/publish-downgrade-and-race.md):
  behaviour, not structure.

## Decisions for the owner

1. **Old input names.** (a) Rename and say so in the changelog; (b) also keep
   the old input declared, only to fail with a message naming the new one, until
   every caller has moved. Their pins range from v0.6.4 to v0.9.0, so one
   release is not enough. A refusal is not an alias. Recommendation: (b) for
   `extra-clippy-args` and `save-if`, whose silence weakens a caller's CI; (a)
   for `index-wait`, which no caller passes.
2. **Rename `extra-clippy-args` at all?** It has the most callers. (a) Rename
   now; (b) keep it. Recommendation: (a), since it only gets dearer.
3. **`scoop-bucket/lib.sh` and `alpine-apk/lib.sh`.** Each holds input checks
   and rendering. (a) Leave them whole, as short helpers of one package format;
   (b) split off `render.sh`, as for the other two, reading "split once you can
   name a second responsibility" strictly. Recommendation: (a).
4. **Assertion labels.** Shell test labels such as "plain version" are not
   sentences. (a) Rename them all; (b) apply the rule when a line is touched.
   Recommendation: (b).
