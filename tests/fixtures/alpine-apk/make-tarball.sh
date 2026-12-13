#!/usr/bin/env bash
# Packs the fixture's files flat into a tarball, as a release's musl tarball is.
#   make-tarball.sh <output .tar.gz>
set -euo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
out=$(realpath -m -- "${1:?usage: make-tarball.sh <output .tar.gz>}")
tar -C "$here" -czf "$out" fixtool fixtool-extra LICENSE README.md
