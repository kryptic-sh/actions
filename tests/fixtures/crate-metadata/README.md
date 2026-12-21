# crate-metadata fixtures

Cargo packages that `lib/crate-metadata.sh` reads for the packaging actions
(`tests/crate-metadata.sh`, and each action's own tests and CI self-tests). No
crate here is built or published.

- `single/` is one crate, `fixtool` 1.0.0, with a description, an `MIT` license,
  one author and one bin target, and no homepage, repository or
  `[package.metadata.kryptic]` table. The actions' tests and self-tests run
  against it unless they test Cargo's values, so what they render is what their
  inputs say.
- `workspace/` is a workspace whose `[workspace.package]` gives the version, the
  `MIT OR Apache-2.0` license, two authors and a repository ending in `.git`.
  Its members:
  - `fixtool` inherits those, adds a description, a homepage and two bin
    targets, and fills every key of `[package.metadata.kryptic]`. It is what a
    run with no metadata input at all reads.
  - `bare` has no description, authors or license, for the refusals that name
    the Cargo key to add.
  - `license-file` has only `license-file`, which has no SPDX identifier, and no
    bin target or homepage, so its homepage comes from the repository.
