#!/usr/bin/env bash
# Create a GitHub release whose body is the changelog's section for the tag.
#
# Inputs arrive through the environment (set by action.yml):
#   INPUT_TAG        the tag, "vX.Y.Z"
#   INPUT_CHANGELOG  path of the changelog
#   INPUT_FILES      newline-separated globs of files to attach; plain
#                    shell globs only, so `**`, `~` and `$VAR` are not expanded
#   INPUT_OVERWRITE  "true" lets a re-run replace assets already on the release
#   INPUT_DRY_RUN    "true" prints the body and file list and creates nothing
#   GH_TOKEN         token for `gh`; GITHUB_REPOSITORY names the repository
set -euo pipefail

tag=${INPUT_TAG:-}
changelog=${INPUT_CHANGELOG:-CHANGELOG.md}
dry_run=${INPUT_DRY_RUN:-false}
overwrite=${INPUT_OVERWRITE:-false}

for flag in dry_run overwrite; do
  case "${!flag}" in
    true | false) ;;
    *)
      echo "::error::${flag//_/-} must be 'true' or 'false', got '${!flag}'"
      exit 1
      ;;
  esac
done

case "$tag" in
  v?*) ;;
  *)
    echo "::error::tag '${tag}' does not start with 'v'; releases are cut from vX.Y.Z tags"
    exit 1
    ;;
esac
version=${tag#v}

if [ ! -f "$changelog" ]; then
  echo "::error::changelog '${changelog}' does not exist"
  exit 1
fi

workdir=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/github-release.XXXXXX")
trap 'rm -rf -- "$workdir"' EXIT
notes="$workdir/release-notes.md"

# Exactly one section for the version.
headings=$(awk -v ver="$version" 'index($0, "## [" ver "]") == 1 { n++ } END { print n + 0 }' "$changelog")
if [ "$headings" -ne 1 ]; then
  echo "::error::${changelog} has ${headings} sections for ${tag}; it needs exactly one"
  exit 1
fi

# The section runs to the next version heading or the reference-link block.
awk -v ver="$version" '
  index($0, "## [" ver "]") == 1 { found = 1; next }
  found && /^## \[/ { exit }
  found && /^\[[^]]*\]:/ { exit }
  found { print }
' "$changelog" >"$notes"
# Drop the blank lines the heading leaves at the top.
sed -i '/./,$!d' "$notes"
if ! grep -q '[^[:space:]]' "$notes"; then
  echo "::error::${changelog} has no non-empty section for ${tag}; add one before tagging"
  exit 1
fi

# A tag with a hyphen (v1.2.3-rc1) is a prerelease.
prerelease=--prerelease=false
case "$version" in
  *-*) prerelease=--prerelease=true ;;
esac

# Expand the globs; one that matches nothing is an error, as a release missing
# its artifacts is worse than none.
files=()
declare -A seen=()
while IFS= read -r pattern; do
  pattern=${pattern#"${pattern%%[![:space:]]*}"}
  pattern=${pattern%"${pattern##*[![:space:]]}"}
  [ -n "$pattern" ] || continue
  matched=0
  while IFS= read -r path; do
    if [ ! -f "$path" ]; then
      continue
    fi
    matched=1
    # gh names an asset by its basename, so that is what must be unique.
    # Several patterns can match one file; attach it once.
    name=$(basename "$path")
    if [ -z "${seen[$name]:-}" ]; then
      seen[$name]=$path
      files+=("$path")
    elif [ "${seen[$name]}" != "$path" ]; then
      echo "::error::'${path}' and '${seen[$name]}' would both be uploaded as '${name}'"
      exit 1
    fi
  done < <(compgen -G "$pattern" || true)
  if [ "$matched" -eq 0 ]; then
    echo "::error::files pattern '${pattern}' matched no file"
    exit 1
  fi
done <<<"${INPUT_FILES:-}"

if [ "$dry_run" = true ]; then
  echo "Dry run: would create release ${tag} (${prerelease#--})"
  echo "--- release body ---"
  cat "$notes"
  echo "--- files (${#files[@]}) ---"
  printf '%s\n' "${files[@]}"
  exit 0
fi

if [ -z "${GH_TOKEN:-}" ]; then
  echo "::error::token is required unless dry-run is true"
  exit 1
fi
if [ -z "${GITHUB_REPOSITORY:-}" ]; then
  echo "::error::GITHUB_REPOSITORY is not set"
  exit 1
fi

# The release must be of the commit the workflow runs for: a tag that is not
# the one that triggered this run could name other code.
if [ "${GITHUB_REF:-}" != "refs/tags/${tag}" ]; then
  tag_commit=$(git rev-parse --verify --quiet "refs/tags/${tag}^{commit}" || true)
  if [ -z "$tag_commit" ] || [ "$tag_commit" != "${GITHUB_SHA:-}" ]; then
    echo "::error::tag ${tag} is ${tag_commit:-not in this checkout}, not the commit this run is for (${GITHUB_SHA:-unset})"
    exit 1
  fi
fi

# A re-run of a failed job finds the release already there: refresh its notes
# and attach what is missing. An asset already on the release is replaced only
# when overwrite is set, since silently swapping published files is not a
# re-run's business. A release whose upload failed part-way is finished the same
# way: set overwrite: true to replace existing assets.
if gh release view "$tag" --repo "$GITHUB_REPOSITORY" >/dev/null 2>&1; then
  clobber=()
  if [ "$overwrite" = true ]; then
    clobber=(--clobber)
  else
    existing=$(gh release view "$tag" --repo "$GITHUB_REPOSITORY" --json assets --jq '.assets[].name')
    for path in "${files[@]}"; do
      if grep -qxF -- "$(basename "$path")" <<<"$existing"; then
        echo "::error::release ${tag} already has an asset named '$(basename "$path")'; set overwrite: true to replace existing assets (e.g. to finish a release whose upload failed part-way)"
        exit 1
      fi
    done
  fi
  gh release edit "$tag" --repo "$GITHUB_REPOSITORY" --title "$tag" \
    --notes-file "$notes" "$prerelease"
  if [ "${#files[@]}" -gt 0 ]; then
    gh release upload "$tag" --repo "$GITHUB_REPOSITORY" "${clobber[@]}" "${files[@]}"
  fi
else
  gh release create "$tag" --repo "$GITHUB_REPOSITORY" --verify-tag --title "$tag" \
    --notes-file "$notes" "$prerelease" "${files[@]}"
fi
