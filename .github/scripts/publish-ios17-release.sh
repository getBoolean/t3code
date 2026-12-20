#!/usr/bin/env bash
# Publishes or updates the prerelease for an unsigned iOS 17 IPA build.
set -euo pipefail

ipa_path=${1:?usage: publish-ios17-release.sh <path/to/app.ipa>}
notes="Unsigned iOS/iPadOS 17.0+ sideload IPA (\`${RELEASE_VERSION}\`, commit \`${GITHUB_SHA:0:12}\`). Re-sign with AltStore, SideStore, or Sideloadly."

if gh release view "$RELEASE_TAG" -R "$GITHUB_REPOSITORY" >/dev/null 2>&1; then
  gh release upload "$RELEASE_TAG" "$ipa_path" -R "$GITHUB_REPOSITORY" --clobber
  gh release edit "$RELEASE_TAG" -R "$GITHUB_REPOSITORY" --target "$GITHUB_SHA" --title "$RELEASE_NAME" --prerelease
else
  gh release create "$RELEASE_TAG" "$ipa_path" \
    -R "$GITHUB_REPOSITORY" \
    --target "$GITHUB_SHA" \
    --title "$RELEASE_NAME" \
    --notes "$notes" \
    --generate-notes \
    --prerelease
fi
