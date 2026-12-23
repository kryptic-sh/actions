# actions backlog

Open decisions, deferred work, declined alternatives and coverage notes. When an
item ships, delete it here rather than marking it done (`CHANGELOG.md` and
`git log` hold shipped history).

## Write a refactor plan: file sizes, seams and names (asked by the owner, 2026-12-23)

The organisation rules in `AGENTS.md` (File size, Finding a seam, Splitting is a
move) apply here to the workflow and the shell scripts. This asks for a plan in
`docs/plan/`, listed in its index, not for the refactor itself. No earlier entry
or plan covers a split.

Measured with `wc -l` on 2026-12-23; measure again when planning.

- `.github/workflows/ci.yml`, 2136: past the limit at which production code is
  split, with several responsibilities: linting, the script test jobs, a
  self-test per action with its inputs and assertions, the `verdict-fixture-*`
  jobs and the `ci-result` gate. The step serving a fixture release's checksums
  is copied through the `aur-bin`, `brew-tap` and `scoop-bucket` self-tests.
- `crates-publish/publish.sh`, 634: over the comfortable size, holding input
  checks, the publish order, the crates.io index and API client, the comparison
  with a published crate (`differing_files`), the retries (`publish_crate`) and
  the preflight, dry run and publish flow.
- `brew-tap/lib.sh`, 477: under it, but holding name and target checks, formula
  rendering and reading a formula back (`formula_pairs`, `url_block`).
- `aur-bin/build.sh` (321), `brew-tap/build.sh` (321) and
  `scoop-bucket/build.sh` (295): each runs its phases as one top-level script,
  and each defines its own `fail`, `uses` and `fetch_checksum`.
- `README.md`, 1469: documentation, with a section per action.
- The test scripts are all under the test limit; the largest is
  `tests/brew-tap.sh` at 800.

The plan must settle:

- Whether the size limits cover workflow YAML and `README.md`.
- How `ci.yml` splits: reusable workflows per action, shell moved into `tests/`,
  or both. `needs` only reaches jobs of the same workflow, so `ci-result` has to
  keep seeing every result, and it keeps its own `jq` (see Considered and
  declined). Moved jobs may be reported under other names: check what the
  repository settings require, which the tree does not show.
- Whether the copied server step becomes one script first, in its own commit.
- The seams and shared state for `publish.sh` and `brew-tap/lib.sh`
  (`tests/brew-tap.sh` sources the latter), and whether the `build.sh` files are
  cut at their phases, with shared helpers in `lib/`.
- Names for the new files, one or two words for what each owns, and the slices,
  one source file each.
- The proof for each slice: the same jobs, matrix legs and checks before and
  after, the test scripts green, and the shellcheck line in `ci.yml` covering
  every new directory (`tests/*.sh` does not reach a subdirectory).

## Next up (left at the 2026-12-13 wrap-up)

- **Migration wave 0 (plan 06):** hjkl, hodl, inbx and sqeel are migrated, and
  none has released through the shared actions yet. inbx is red on
  RUSTSEC-2026-0620 (`pgp` blocks curve25519-dalek 5; see inbx's own backlog).
  Their AUR, Homebrew and Scoop jobs are moving onto `aur-bin`, `brew-tap` and
  `scoop-bucket`, and move to v0.6.2 once it is tagged: v0.6.0's generated
  PKGBUILD can install empty completions or man pages (fixed in v0.6.1).
  Separately, any repo running `rust-setup` on Windows with a toolchain file
  needs v0.6.2. infr is told about each tag.
- **Follow-ups now that v0.6.0 ships the `crates-publish` hardening** (index
  wait, server-error and resolver-lag retries, `verify`, mid-cycle new crates):
  crcbl can replace `tools/publish-crates.sh` with the action using
  `verify: false` (its `package` job verifies every crate from its tarball) and
  `index-wait: 7200`, and give its rehearsal a crates dry run, since a crate
  added between cuts no longer turns it red (its backlog item says so). lyr,
  tmxr, gpur, dsplr and sqeel need nothing but the pin bump: they get the longer
  index wait and the retries by default, and keep `verify` true unless their
  `package` job builds every crate.
- **sqeel: move its crates to `version.workspace = true`.** Decided by the owner
  (it avoids unbumped-crate publishes entirely, at the cost of changing
  sqeel-config's and the other libraries' version numbers). Still open: sqeel
  migrated without it (sqeel-config is still 0.4.0 and sqeel-core 0.6.0 on its
  main). Do it in the bump commit of sqeel's next cut, which publishes all its
  crates.
- **Publish secrets move into each repo's `release` environment.** Decided by
  the owner: repo- and org-level secrets reach every job, and the environment's
  `v*` tag policy only decides which jobs count as deployments, so only
  environment secrets protect them. The owner sets the values, which cannot be
  read back: `gh secret set <NAME> --env release -R kryptic-sh/<repo>`. gatr,
  grft, hrdr, hudr, hjkl and sqeel (each has a `release` environment today) need
  `AUR_SSH_KEY`, `BREW_SSH_KEY`, `SCOOP_SSH_KEY` and `CARGO_REGISTRY_TOKEN`;
  hodl and inbx need `AUR_SSH_KEY` and `BREW_SSH_KEY`. Other repos get theirs
  when they migrate. An environment secret takes precedence over a repo secret
  and over an org secret of the same name (the org's `CARGO_REGISTRY_TOKEN`,
  `AUR_SSH_KEY`, `BREW_SSH_KEY` and `SCOOP_SSH_KEY` are visible to all repos,
  and a repo secret of the same name wins over them), so a repo uses its
  environment value once it is set. Deleting or narrowing the repo- and
  org-level copies afterwards is a separate destructive step that needs the
  owner's go-ahead; values cannot be read back to compare, so do it repo by repo
  once a release has proven the environment value works.

## Decisions and deferred work

- **The README's "Development" list omits test scripts CI runs:**
  `tests/brew-tap.sh`, `tests/scoop-bucket.sh` and `tests/crate-metadata.sh`.
- **The brew-tap README's per-repo migration notes are stale.** (2026-12-22.)
  The "Generated" and "Template" bullets in the brew-tap section, and the notes
  near them, still say gatr's, hudr's and grft's templates use `on_arm` and
  `on_intel` and must move to the `if Hardware::CPU.arm?` layout. All three are
  arm-only since the Intel macOS drop (one url outside any branch), and the
  repos are moving their channel values to Cargo in the v0.8.0 repin. Rewrite or
  drop those notes once the repins land, so they describe the repos as they are.
- **Tag pins are trusted, not enforced.** Callers pin `kryptic-sh/actions` by
  exact tag (the owner's decision), so a re-pointed tag here would reach a
  caller's `publish-crates` job, which holds `CARGO_REGISTRY_TOKEN`, and the
  jobs that hand `AUR_SSH_KEY`, `BREW_SSH_KEY` and `SCOOP_SSH_KEY` to the
  `ssh-key` input of `aur-bin`, `brew-tap` and `scoop-bucket`. Tags are never
  moved by policy, and nothing enforces it. Option, the owner's call: a tag
  protection rule (or ruleset) on `v*` forbidding update and deletion.
- **`rust-setup` has no macOS self-test.** The self-test job runs a toolchain
  file on `ubuntu-latest` and `windows-latest` only; the README's runner note
  says so. Nothing in the script looks GNU-only (`pwd -P`, `dirname --`, POSIX
  `grep`), but macOS is unverified here. The other `rust-setup` self-test jobs
  (moving channel, warnings, inputs) and `miri` run on Linux only.

## Coverage gaps

- **`github-release` on a failed upload is unverified.** With assets,
  `gh release create` makes a draft, uploads, then publishes (from memory, not
  checked against `gh`'s source); whether `gh` deletes that draft when an upload
  fails is unknown, and it may leave one. On a re-run
  `github-release/release.sh` finds the release with `gh release view` and runs
  `gh release edit` (title, notes and `--prerelease`, but no `--draft=false`)
  and `gh release upload`, so a draft left behind would stay a draft: its assets
  would 404 for the AUR, Homebrew and Scoop downloads. The callers' comments
  claiming that a failure in the release job or before it leaves no release
  behind depend on this. To settle it: force an upload failure against a scratch
  repository and read the release list, then either pass `--draft=false` on the
  edit path or correct the comments.

- **`rust-setup` does not support a toolchain file naming a linked toolchain**
  (`rustup toolchain link`): the named install of the resolved toolchain would
  fail for a name rustup did not install. A `path` file is skipped already. Not
  tried against a real linked toolchain; telling the two apart needs a rustup
  command read from its docs, and no repo of ours links toolchains.
- **The `rust-setup`, `miri` and `ci-verdict` self-tests get their verdict from
  CI only.** `selftest-rust-setup-moving` simulates a runner with an old
  `stable` by installing 1.85.0 with the file's components and targets, renaming
  its directory to `stable-<host>` and deleting its update hash, so nothing is
  missing and only the named install can move it; that arrangement of rustup's
  internals is confirmed only by a CI run; `selftest-rust-setup-warnings` needs
  cargo 1.97 or later. The action's bare `rustup toolchain install` has not been
  run against a file whose channel is a `path` (it is skipped for those) or a
  legacy one-line `rust-toolchain` file.
- **`github-release` skips the tag-matches-`GITHUB_SHA` check in a dry run.**
  The CI self-test runs on a branch with no `v1.0.0` tag, so the check would
  fail it. Only a real run is guarded; decide whether a dry run should warn
  instead.
- **The "dry run never publishes" test was shown red only indirectly.** Making
  the dry run call a real `cargo publish` fails `tests/crates-publish.sh` at the
  dry-run step (the shim's argument handling rejects the multi-`-p` call) rather
  than at the `publish-calls` assertion itself; that assertion has not been seen
  to fire on its own.
- **`crates-publish`'s new retries are checked against shimmed cargo output
  only.** The resolver-lag patterns (`no matching package named`,
  `failed to select a version for the requirement`) and the server-error
  patterns (`status 5xx`, `Application Error`) come from lyr's and crcbl's old
  scripts and cargo's message shape, not from a captured real failure; the crate
  name is read from the first backticked word after the pattern. Whether the
  real `cargo publish` words a lag that way in the cargo version the runners
  ship is confirmed only by a real release. The skip of a new crate's rehearsal
  between cuts is likewise tested only on the fixture.
- **`crates-publish` release candidate: where the rule is wrong.** A release
  candidate is a crate on crates.io (at another version) missing at its tree
  version. A repo that bumps crates one by one is a candidate as soon as any one
  is bumped, and an unbumped changed sibling then fails its dry run; with a
  shared workspace version that is the cut itself. A crate whose name was
  reserved at an older version, or taken by someone else, counts as bumped, not
  new, so a repo adding one mid-cycle still gets a red dry run until the cut;
  the preflight `::notice::` names the crate that made the commit a candidate.
  The opposite miss: a cut that only adds a new crate while another published
  crate changed without a bump is not a candidate, so the dry run passes with
  warnings and the real run fails at its preflight, before any upload (safe, but
  late). None has come up; a fix would need a rule for a "new" crate other than
  "no version on the index".
- **`crates-publish` asks the index twice for an unpublished crate** (once for
  its version, once for whether the crate exists at all) because
  `published_cksum` runs in a subshell and cannot hand back the status. One
  request per unpublished crate; not worth a restructure.
- **`Cache-Control: no-cache` on index reads is unverified.** It asks the CDN in
  front of index.crates.io not to serve a cached copy; whether that host honours
  it was not checked, which is why a resolver lag is also retried by waiting.
- **`--locked` with no `Cargo.lock`** was checked by hand on a one-dependency
  workspace (it works, cargo verifies against its own lock) and by the
  lockfile-less case in `tests/crates-publish.sh`, whose fixture has no external
  dependency.
- **The `crates-publish` token handoff** is checked only against a shim: the
  shim sees no token on any call but a real publish, and the real cargo's use of
  `CARGO_REGISTRY_TOKEN` is not exercised.

- `gh release create` / `edit` / `upload` in `github-release/release.sh` are
  exercised only against a `gh` shim that records their arguments
  (`tests/github-release.sh`); the real `gh` against GitHub runs only in a real
  release. A dry run never calls `gh`.
- `crates-publish`'s real publish path is tested against a `cargo publish` shim
  and a local index, never crates.io. The index and API URLs are overridable by
  the test-only `CRATES_PUBLISH_TEST_INDEX_URL` and
  `CRATES_PUBLISH_TEST_API_URL`, and the download URL by
  `CRATES_PUBLISH_TEST_DOWNLOAD_URL`, all honoured for localhost URLs only. The
  download from the real static.crates.io and the comparison with a real
  cargo-packed crate are exercised only against a local server in the tests; one
  manual run against live crates.io (sqeel-config 0.4.0) matched.
- actionlint does not read `action.yml` files, so the composite actions' own
  YAML is covered only by the self-tests running them.
- The self-tests query crates.io read-only for the fixture crate names
  (`kryptic-actions-fixture-*`). If anyone registers those names, a dry run
  leaves them out and rehearses nothing; the self-test checks the `rehearsed`
  output against the fixture's two crates, so it fails loudly instead of passing
  vacuously.
- **A dry run's dependent of an already-published crate is not tested.** The
  fixture's crates are not on the real crates.io, so rehearsing `app` with
  `core` left out fails in cargo's own resolution
  (`no matching package named ... found`). `tests/crates-publish.sh` covers the
  leaf-published case (`core` rehearsed, `app` left out) only; the dependent
  case rests on cargo resolving the crate from crates.io, which is unverified
  here.

- **`alpine-apk`'s real path is unverified end to end.** `gh release upload` is
  exercised only against a shim that records its arguments, and the download
  only against a `curl` shim serving the fixture; a real release exercises both,
  as for `github-release`.
- **`alpine-apk` was run locally under rootless podman, not Docker.** `docker`
  here is podman, where the container's root is the invoking user. The `/out`
  directory is made world-writable so a root-owned file written by a real Docker
  daemon can still be removed by the runner user; that path is unverified until
  CI runs it.
- **A template's completions and man output are not checked.** The generated
  APKBUILD, PKGBUILD and formula refuse a failing binary and an empty output; a
  `template` is used as written. One that pipes into
  `install -Dm644 /dev/stdin`, as the `tests/fixtures/alpine-apk/tmxr` copy
  does, installs an empty file when the binary fails: abuild's master runs
  `package()` with errexit and without pipefail (read in its `abuild.in`, not
  run). No repo's Alpine template pipes today.
- **`alpine-apk` does not cover grft's post-install script without a template.**
  grft needs `template` (its `install=` script is copied from beside the
  template); no generated-mode input exists for it, on purpose, as one repo does
  not justify an input.

- **`aur-bin` has had no run outside CI.** It was written and statically checked
  (shellcheck, YAML) only; every behaviour, the Arch container and
  `makepkg --printsrcinfo` included, is first exercised by `tests/aur-bin.sh`
  and the self-tests in CI.
- **`aur-bin`'s ssh path is checked as a command line, not as a connection.**
  `tests/aur-bin.sh` pushes to a local bare repository (`AUR_BIN_TEST_REMOTE`),
  so ssh never runs; a git shim only asserts what `GIT_SSH_COMMAND` holds when
  the clone starts (absolute paths, no `~`, `StrictHostKeyChecking=yes`,
  `IdentitiesOnly=yes`, a mode 600 key file, `known_hosts` identical to
  `aur-bin/known_hosts`). The flags `-F /dev/null`, `BatchMode=yes` and
  `GlobalKnownHostsFile=/dev/null` are new compared with tmxr's job, and
  `aur-bin/known_hosts` was copied from that job without a fresh
  `ssh-keyscan aur.archlinux.org`. The first real publish is the test; compare
  the host keys with the AUR's published fingerprints before relying on it.
- **`aur-bin`'s Arch image digest** (`archlinux:base-devel`) was read from the
  Docker Hub registry at write time; nothing re-pins it. An aged image is
  handled by the container refreshing `archlinux-keyring` before a full upgrade,
  as infr's workflow does, but that path (an image old enough to carry a stale
  keyring) has not been exercised. Bump the digest with the other action pins.
- **`aur-bin`'s self-test fixtures name `kryptic-sh/actions`** (the PKGBUILD's
  source URLs come from `GITHUB_REPOSITORY`), so the self-test fails on a fork.
- **`aur-bin` pushes only the files it is given.** hjkl's `pkg/aur/` holds two
  stray files (`another`, `test.php`) that tmxr's job would not push either,
  because it copies named files; `files` does the same. Delete them in hjkl when
  it migrates.
- **`aur-bin` can push a downgrade.** Re-running an old tag's job, or a
  `workflow_dispatch` with an old `tag`, renders that release and pushes it over
  the AUR's newer one (a lower `pkgver` the AUR then serves). Not guarded: it
  needs the AUR repo's current `.SRCINFO` and `vercmp` (pacman, so in the Arch
  container) to compare versions, which push.sh, running on the host, cannot do
  without a second container run. Decide whether to move the push into the
  container or to leave it to the caller's job conditions.

- **`brew-tap` has had no run outside CI, and no real release.** Its CI
  self-tests ran green on main (run 49167210545 on d6e41db), so the real
  Homebrew's `brew style` accepts the generated formulas, the nested
  `on_macos`/`on_linux` layout and `depends_on :linux` included. Still
  unverified: a real push to `kryptic-sh/homebrew-tap` (the self-tests push to a
  local bare repository), any real repo's template (see below), and runners
  other than `ubuntu-latest`. On `ubuntu-latest` `brew` is not on the `PATH`,
  and the action falls back to
  `${HOMEBREW_PREFIX:-/home/linuxbrew/.linuxbrew}/bin/brew`, which the
  self-tests on `ubuntu-latest` exercised; macOS runners have `brew` on the
  `PATH` but no run has used one, and a runner without Homebrew fails.
- **Templates passed to `brew-tap` must pass `brew style`, and none of the
  repos' does.** Every `pkg/homebrew/<name>.rb.in` puts `url` and `sha256` in
  `on_arm` and `on_intel`, which `FormulaAudit/ComponentsOrder` refuses (seen in
  CI on the first run). The templates that stay (gatr, hudr, grft) need
  rewriting to the `if Hardware::CPU.arm?` layout the generated formula uses
  (gatr and hudr also pass the default `shells: [:bash, :zsh, :fish]` to
  `generate_completions_from_executable`, which `brew style` refuses as
  redundant: drop it; grft passes none); the generated-mode repos (crcbl, gpur,
  hjkl, hodl, inbx, krypt, lyr, pikr, sqeel, tmxr, hrdr, infr) just drop their
  template. Not verified: that a top-level `if Hardware::CPU.arm?` beside
  `depends_on :macos`, and the same inside `on_macos` and `on_linux`, pass
  `brew style` (`FormulaAudit/OnSystemConditionals` also looks at such
  conditionals). Verified since: main's CI (run 49167210545 on d6e41db, green)
  ran the `brew-tap` self-tests, which run `brew style` on the formula in
  generated, template, linux, all-targets and template-all modes, and all
  passed. A real repo's template is checked only when that repo first runs it.
  The cop was not disabled. buffr's Cask is separate.
- **`brew-tap` does not run `brew audit`.** Since Homebrew 4 `brew audit` takes
  a formula name in a tap, not a path. It could run against a throwaway tap
  (`brew tap-new --no-git`, copy the formula in, `brew audit --formula`), but
  whether it loads a `depends_on :macos` formula on Linux, and whether the
  `--strict` and `--online` checks suit a formula whose release exists only at
  publish time, is not known. The first CI run is in (see the templates entry
  above; `brew style` passed on every fixture), and nothing there showed what
  the style check misses, so the decision stays open until a real release does.
- **`brew-tap`'s `known_hosts` was copied from the repos' jobs**, which took it
  from `api.github.com/meta` (`.ssh_keys`); it was not re-fetched. Like
  `aur-bin`, its ssh path is checked as a command line against a local bare
  repository (`BREW_TAP_TEST_REMOTE`), not as a connection.
- **`brew-tap`'s self-test fixtures name `kryptic-sh/actions`** (the formula's
  URLs come from `GITHUB_REPOSITORY`), so the self-test fails on a fork.
- **`brew-tap` pushes a downgrade like `aur-bin`.** Re-running an old tag's job
  replaces the tap's newer formula with the old one; no guard compares versions.
- **`aur-bin` and `brew-tap` can race another release.** Two repos releasing at
  once push to the tap's `main` (`brew-tap`) with no fetch, rebase or retry in
  `ssh_push` (`lib/ssh-push.sh`), so the slower push is rejected as non
  fast-forward and the job fails; re-running it works. A `git pull --rebase` and
  one retry in `ssh_push` would fix it; left out because nothing has raced yet
  and a retry loop in a shared push helper wants its own test.
- **`brew style`'s `FormulaAudit/Desc` may reject some descriptions** when the
  repos migrate: krypt's ends with a period, hrdr's starts in lower case, and
  gatr's template desc is 86 characters. Unverified, nothing has run
  `brew style` on them; check when each migrates.
- **`brew-tap` has no generated-mode inputs** for a second `test` assertion
  (gatr, hudr), a `caveats` block (grft), `depends_on` lines, or a target with
  one architecture only. None of the surveyed formulas needs `depends_on` beyond
  `:macos`; the rest is one repo each, so they use `template`.
- **buffr's Cask is out of scope for `brew-tap`.** It pushes `Casks/buffr.rb`,
  built from a dmg, and a Cask has none of a formula's structure the checks read
  (`class`, `on_arm`, `url` followed by `sha256`). It needs its own action or a
  `cask` mode; decide when buffr migrates.

- **`scoop-bucket` has had no run outside CI.** It was written and statically
  checked (shellcheck, YAML, the fixtures parsed as JSON) only; nothing was
  executed. Every behaviour, the `jq` programs in `scoop-bucket/lib.sh` and
  `scoop-bucket/build.sh` included, is first exercised by
  `tests/scoop-bucket.sh` and the self-tests in CI; expect the first run to find
  slips.
- **`scoop-bucket`'s output is never run through Scoop.** The checks are the
  action's own (fields, urls, hashes, `autoupdate`), not Scoop's schema
  (`schema.json` of ScoopInstaller/Scoop) and not `scoop checkver` or
  `scoop install`; nothing on a Linux runner is Scoop. Options: validate against
  the schema (a pinned copy and a JSON Schema validator, a new dependency) or a
  Windows job that installs from a local bucket. Decide after the first release
  through it.
- **`scoop-bucket` joins several licenses with `|`** (`MIT|Apache-2.0`), from
  memory of Scoop's convention, not from its documentation read here. No repo
  has more than one license in its manifest; check before the first one does.
- **`scoop-bucket` accepts what the checks do not forbid in a template** and
  pushes it as written: unknown top-level keys (a junk key, or the `"##"`
  comment key), a top-level `url` or `hash` beside `architecture`, and duplicate
  keys (`jq` and Scoop's JSON reader are each assumed to keep the last; not
  verified for Scoop). `notes` in generated mode is one line (Scoop also takes
  an array of lines), and there are no inputs for `shortcuts`, `persist`,
  `extract_dir` or a per-architecture `bin`: one repo (buffr) needs `shortcuts`,
  so they stay `template` territory.
- **buffr does not fit `scoop-bucket` yet.** Its zips are
  `buffr-<version>-x64.zip` and `buffr-<version>-arm64.zip`, with `{SHA256_X64}`
  and `{SHA256_ARM64}` in its template; `asset` knows `{NAME}`, `{VERSION}` and
  `{TARGET}` (the triple) only. Either rename its release assets to the triple
  names, or add an `{ARCH}` token to `asset` (and the template placeholders)
  when buffr migrates; the template then also carries its `shortcuts`.
- **`scoop-bucket/known_hosts` is a copy of `brew-tap/known_hosts`.**
  `tests/scoop-bucket.sh` fails if they differ. Moving both into one shared
  GitHub `known_hosts` in `lib/` means editing `brew-tap` and its test.
- **`scoop-bucket` pushes a downgrade and can race another release**, like
  `brew-tap` (see above): an old tag's re-run replaces the bucket's newer
  manifest, and two repos releasing at once can have the slower push rejected as
  non fast-forward. Both share `ssh_push` in `lib/ssh-push.sh`.
- **`scoop-bucket`'s self-test fixtures name `kryptic-sh/actions`** (the urls
  come from `GITHUB_REPOSITORY`), so the self-test fails on a fork.

- **`audit-bad`'s lockfile pins a vulnerable crate on purpose** (smallvec 1.6.0,
  RUSTSEC-2021-0003), so it is committed as `Cargo.lock.fixture`: a `Cargo.lock`
  there would raise Dependabot alerts on this repository. The self-test job and
  `tests/check-fixtures.sh` copy it into place as `Cargo.lock` (uncommitted)
  before running. The advisory is permanent, but the audit self-test needs
  network for the RustSec database and fails if GitHub is unreachable.
- **The check actions fix their command and take no extra arguments.**
  `cargo-deny` always passes `--all-features` and checks everything, as every CI
  job surveyed does; `EmbarkStudios/cargo-deny-action`'s defaults are the same:
  its `arguments` default to `--all-features` and its `command` to `check`. No
  repo passes `--ignore` to `cargo audit` (ignores live in config), so there is
  no input for one. Add an input only when a migrating repo needs it.
- **Default versions were run against the org's repos, not tuned for them.**
  cargo-deny 0.22.3 passed on tmxr, gatr, grft and infr and fails crcbl on
  advisories (new RustSec findings and yanked crates in its lockfile, not a
  config incompatibility). A repo whose `deny.toml` needs an older cargo-deny
  sets `version`.
- **Repos that pin older tool versions will need `version` or an upgrade on
  migration:** infr and hjkl pin cargo-deny 0.19.7, crcbl pins cargo-deny 0.20.2
  and cargo-machete 0.9.2 (crcbl's cargo-audit pin, 0.23.0, matches the
  default). Their `deny.toml` files were calibrated against those versions.

- **`miri`'s `CARGO_BUILD_WARNINGS=warn` for the sysroot build is taken from
  crcbl's workflow**, which says `deny` fails it on a warning in cargo-miri's
  generated manifest. Not reproduced here: the local runs had no `deny` set, and
  no run has been made without the `warn`. It stays as cheap insurance.
- **`miri` splits `tests` on whitespace with no quoting**, so a test filter
  holding a space cannot be passed. No surveyed workflow needs one. `cargo miri`
  runs on the one `toolchain` for every line, and the `--doc` case of rngr and
  heapr (`cargo miri test --doc`) is a line like any other, not exercised by a
  fixture.
- **`ci-verdict` does not replace tmxr's `ci-result`**, whose script also checks
  that a job was skipped exactly when `ci-scope.py` did not select it and that
  `needs` equals the scope script's job list. `allow-skipped` cannot say
  "skipped if and only if"; that check stays in tmxr, krypt and pikr's own
  scripts until a decision on whether the action should take a per-job
  expectation (the `run` object their scope script prints). Their
  `tag-release status` jobs migrate as they are.
- **This repo's own `ci-result` keeps its inline `jq`** instead of
  `uses: ./ci-verdict`. It is the gate the `ci-verdict` self-test reports to, so
  a verdict action that wrongly passed everything would pass over its own
  failing self-test; the gate must not run the code under test.
- **`ci-verdict`'s `failure` and `cancelled` results are exercised only on
  synthetic `needs`** in the CI self-test; a real run must stay green, so only
  `success` and `skipped` come from real jobs.
- **Miri's output is matched on `Undefined Behavior`**
  (`tests/miri-fixtures.sh`). A future nightly that rewords that heading fails
  the self-test on its reason check, loudly, and the string is the one thing to
  update.

## Considered and declined

- **`aur-bin` has no git identity input or per-repo comments.** Every surveyed
  repo commits as `ci@kryptic.sh`, so the identity is fixed in `push.sh`. The
  generated PKGBUILD drops the repos' explanatory comments
  (`options=(!strip !debug)` and the like belong to templates), and does not
  append `(binary release)` to `description`: callers pass the full text.
- **`aur-bin` has no generated-mode inputs for grft's `install=` script, dsplr's
  shipped completions and man page, or buffr's `/opt` layout.** One repo each
  does not justify an input, as for `alpine-apk`; they use `template`.
- **`miri` keeps the `rustup override` that `setup-rust-toolchain` sets in
  `working-directory`.** Declined to remove it with `override: 'false'`: every
  cargo call is `+<toolchain>` anyway, but the install action's later steps and
  `rust-cache` run `rustc` there, and with a repo `rust-toolchain.toml` and no
  override rustup 1.29.3 downloads the repo's pinned toolchain to answer (seen
  locally with `rustc --version` in a directory pinning an uninstalled channel).
  The override is documented in the README and changelog instead. Revisit if
  upstream gains a way to skip those steps.
- **`rust-setup` does not parse the channel out of the toolchain file.** An
  earlier draft classified a channel as moving or pinned in shell (and missed
  single quotes and `1.85-<host>`). The action instead asks rustup: a bare
  `rustup toolchain install` for the file's components and targets (it keeps an
  installed channel as it is), then a named install of what
  `rustup show active-toolchain` resolved, which always syncs the channel. No
  parser is needed; the cost is one more rustup call for an exact version, which
  is expected to be a cheap no-op and has not been timed.
- **fmt, clippy and the test runs stay in each repo.** Declined as shared
  actions (plan 05's decision): their flags differ from repo to repo and each
  step is a line, so an action would only add indirection.
