# A release left half-uploaded cannot be finished by re-running it

2026-12-14

On a re-run, `github-release/release.sh` fails when a file's name is already on
the release, and its error says to set `overwrite: true` to finish a release
whose upload failed part-way; `README.md` says the same. A run triggered by a
tag uses the tag's own copy of the workflow, and `v*` tags cannot be moved, so
`overwrite` cannot be turned on after the fact (unless that copy already takes
it from a `workflow_dispatch` input; no caller passes `overwrite`, checked
2026-12-24).

How a release can be left that way, read in `release.sh` and in gh 2.108.0's
`release create` source, not tried:

- With files, `gh release create` uploads into a draft and deletes the draft
  when an upload or the publishing fails. A run killed mid-upload, or a failed
  deletion, can leave the draft.
- The re-run finds the draft, and even with `overwrite` it runs
  `gh release edit` without `--draft=false`, so the release stays a draft and
  its assets are not downloadable by the AUR, Homebrew and Scoop packages. The
  callers' comments that a failed release job leaves no release behind depend on
  this.
- On an existing release, an upload that fails part-way leaves some assets.

Likely ways, either of which also needs the message and `README.md` fixed:

- **Say how to recover:** delete the partial assets with
  `gh release delete-asset` (for a draft, the release itself, keeping the tag),
  then "Re-run failed jobs".
- **Let the action resume:** skip an asset whose digest matches the file, upload
  the rest, and pass `--draft=false` on the edit path.

To settle what GitHub leaves behind: force an upload failure against a scratch
repository and read the release list. `tests/github-release.sh` runs the edit
path against a `gh` shim.
