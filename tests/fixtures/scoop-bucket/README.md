# scoop-bucket fixtures

Fixtures for the scoop-bucket action and `tests/scoop-bucket.sh`.

- `assets/` stands in for a release's download directory: `.sha256` files for
  the fixture package `fixtool`. Version 1.0.0 is complete (both Windows
  targets); 2.0.0 has an empty x86_64 checksum, 3.0.0 one that is an error page,
  and 5.0.0 has the x86_64 checksum and no aarch64 one, as a release with no
  Windows on Arm zip has none. Each checksum is the SHA-256 of
  `fixture-<target>` and a newline, which `tests/scoop-bucket-verify.sh` holds
  as literals.
- `template/` is a repo's manifest template for the x86_64 target, with a
  `shortcuts` entry the generated mode has no input for. `template-all/` is one
  for both targets.
- `template-metadata/` is a template for the x86_64 target holding the metadata
  placeholders, `{NAME}`, `{DESCRIPTION}`, `{LICENSE}` and `{HOMEPAGE}`.
- `template-bad/`, `template-badjson/`, `template-array/`, `template-nobin/`,
  `template-nolicense/`, `template-stale/`, `template-wrongurl/`,
  `template-swapped/`, `template-nosum/`, `template-missingarch/`,
  `template-extraarch/`, `template-badautoupdate/`, `template-autohash/`,
  `template-badbin/`, `template-badcheckver/`, `template-autourl/` and
  `template-autoarchhash/` are templates the action must refuse: an unknown
  placeholder, JSON with a trailing comma, a JSON array, no `bin`, a license
  object with no identifier, a hard-coded version, an x86_64 url that names
  another file, the two architectures' entries (url and hash together) swapped,
  a hard-coded checksum, an architecture the targets list has no entry for, an
  architecture they do not list, an `autoupdate` whose urls are swapped between
  the architectures, an `autoupdate` that reads its hash from somewhere other
  than the release's `.sha256` files, a `bin` with a bare `.exe` entry, a
  `checkver` of another repository, an `autoupdate` with a `url` of its own, and
  an `autoupdate` with a `hash` in an architecture entry. `template-nosum/` and
  `template-missingarch/` carry a `"##"` key (Scoop's comment key) holding the
  placeholders the action requires of every listed target: without it the
  presence check fires first, and the hard-coded checksum or the missing
  architecture would never reach its own check.
- `tmxr/`, `gatr/` and `lyr/` are copies of those repos' own
  `pkg/scoop/<name>.json.in`: one architecture with notes, both architectures
  with notes, and one with `depends`. The generated manifest must equal each
  filled in, compared with `jq -S`.
