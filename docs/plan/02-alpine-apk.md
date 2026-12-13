# 02 — `alpine-apk`

Unblocks wave 0 of the migration: hjkl, hodl, inbx and sqeel run abuild on an
unpinned `alpine:latest`, whose abuild 3.18 moved its keys and packages, so
their next `.apk` fails. Eleven repos have an Alpine job today (gatr, gpur,
grft, hjkl, hodl, hrdr, hudr, inbx, pikr, sqeel, tmxr), every one `x86_64` only,
from a `pkg/alpine/APKBUILD.in` template.

## The action

- Runs Alpine itself (`docker run` of an image pinned by digest in the action),
  so the caller's job is a plain `ubuntu-latest` job with no `container:`, and
  the image is bumped in one place.
- Generates the APKBUILD from inputs: name, version (from the tag by default),
  description, homepage, licence, the binaries to install, the release asset to
  download, and optional completions and man page produced by the shipped
  binary. A `template` input takes a repo's own `APKBUILD.in` instead, with the
  same `{VERSION}` / `{SHA512_X86_64}` placeholders the repos use today.
- Builds with abuild's key and package paths found, not assumed, so abuild 3.17
  and 3.18 both work (the tmxr/pikr fix).
- Uploads the `.apk` and its `.sha256` to the tag's release (`gh`, token input).
  `dry-run` builds the package from a local tarball input and uploads nothing.
- Outputs: the `.apk` path and its SHA-256.

## Done when

- Self-tests build an `.apk` from a fixture tarball on two Alpine versions, one
  with abuild 3.17 and one with 3.18, from generated and from template
  APKBUILDs, and install it with `apk add --allow-untrusted` to prove it.
- The generated APKBUILD for tmxr installs the same files as tmxr's template.
- Tagged, with infr told (inputs, outputs, tag, reference caller).
