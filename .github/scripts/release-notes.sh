#!/usr/bin/env bash
# Write the GitHub release notes: the release's CHANGELOG.md section (from
# release-changelog.sh) followed by the installation text.
#
# The release workflow runs it twice over: a preview passes a placeholder for
# the checksum, since the XCFramework has not been built yet, and the release
# passes the checksum of the archive it publishes.
#
# Usage: release-notes.sh <version> <section file> <checksum> <notes file>
#
# GITHUB_REPOSITORY names the repository (default contentauth/c2pa-swift).
#
# Exit codes:
#   0  the notes file is written
#   1  usage error, or the section file cannot be read
set -euo pipefail

usage="usage: $0 <version> <section file> <checksum> <notes file>"
version="${1:?$usage}"
section="${2:?$usage}"
checksum="${3:?$usage}"
notes_out="${4:?$usage}"
repository="${GITHUB_REPOSITORY:-contentauth/c2pa-swift}"

[ -r "$section" ] || { echo "release-notes: cannot read ${section}" >&2; exit 1; }

{
  cat "$section"
  cat <<EOF

## Supported Platforms

- iOS 16.0+
- macOS 14.0+

## Swift Package Manager Integration

To use this release as a Swift Package, you have two options:

### Option 1: Use the repository as a package dependency

\`\`\`swift
.package(url: "https://github.com/${repository}.git", exact: "${version}")
\`\`\`

### Option 2: Reference the binary directly

\`\`\`swift
.binaryTarget(
    name: "C2PAC",
    url: "https://github.com/${repository}/releases/download/${version}/C2PAC.xcframework.zip",
    checksum: "${checksum}"
)
\`\`\`

## Installation

See the README.md for detailed integration instructions.
EOF
} > "$notes_out"
