#!/usr/bin/env bash
# Tests how a pinned c2pa-rs version is turned into the release it comes from:
# the version resolver, the candidate tags, and the copy of that rule in the
# C2PAC build phase. Run from anywhere:
#
#   bash .github/scripts/tests/c2pa-release-tags-test.sh
#
# Needs bash and jq, and no network. Exits non-zero when a case fails.

set -u

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
SCRIPTS="${ROOT}/.github/scripts"
PBXPROJ="${ROOT}/Library/Library.xcodeproj/project.pbxproj"
WORK="$(mktemp -d)"
trap 'rm -rf "${WORK}"' EXIT

failures=0
current=""

begin() { current="$1"; }

fail() {
    echo "FAIL ${current}: $1"
    failures=$((failures + 1))
}

expect_equal() {
    [ "$1" = "$2" ] || fail "got: $1
expected: $2"
}

# --- the candidate tags ------------------------------------------------------

# shellcheck source=.github/scripts/c2pa-release-tags.sh
. "${SCRIPTS}/c2pa-release-tags.sh"

begin "a stable version has one tag"
expect_equal "$(c2pa_release_tags v0.92.3)" "c2pa-v0.92.3"

begin "a release candidate is looked for under the candidate tag first"
expect_equal "$(c2pa_release_tags v0.92.0-rc.1)" "c2pa-rc-v0.92.0-rc.1
c2pa-v0.92.0-rc.1"

# --- the resolver ------------------------------------------------------------

# releases <tag>... : a release list as the GitHub API returns it.
releases() {
    printf '%s\n' "$@" | jq -R '{tag_name: ., draft: false}' | jq -s .
}

resolve() {
    resolved="$("${SCRIPTS}/resolve-c2pa-version.sh" "$@" 2>/dev/null)"
    status=$?
}

begin "stable: the highest stable release, whatever order the list is in"
resolve --mode stable < <(releases c2pa-v0.92.1 c2pa-v0.89.4 c2pa-v0.92.3 c2pa-v0.92.0 c2patool-v0.99.0)
expect_equal "${status} ${resolved}" "0 v0.92.3"

begin "stable: release candidates of either tag family are not stable releases"
resolve --mode stable < <(releases c2pa-v0.92.3 c2pa-rc-v0.93.0-rc.1 c2pa-v0.93.0-rc.2)
expect_equal "${status} ${resolved}" "0 v0.92.3"

begin "stable: a c2pa-rc-v tag is never a stable release, whatever its version says"
resolve --mode stable < <(releases c2pa-v0.92.3 c2pa-rc-v0.93.0)
expect_equal "${status} ${resolved}" "0 v0.92.3"

begin "rc: a candidate under the c2pa-rc-v tag family is found"
resolve --mode rc --stable v0.91.11 < <(releases c2pa-v0.91.11 c2pa-rc-v0.92.0-rc.1)
expect_equal "${status} ${resolved}" "0 v0.92.0-rc.1"

begin "rc: a candidate under the older c2pa-v tag family is still found"
resolve --mode rc --stable v0.89.4 < <(releases c2pa-v0.89.4 c2pa-v0.90.0-rc.3 c2pa-v0.90.0-rc.2)
expect_equal "${status} ${resolved}" "0 v0.90.0-rc.3"

begin "rc: the highest candidate wins across both families"
resolve --mode rc --stable v0.90.0 < <(releases c2pa-v0.91.0-rc.2 c2pa-rc-v0.91.0-rc.4 c2pa-rc-v0.91.0-rc.3 c2pa-rc-v0.92.0-rc.1)
expect_equal "${status} ${resolved}" "0 v0.92.0-rc.1"

begin "rc: a candidate tagged in both families is one candidate"
resolve --mode rc --stable v0.90.0 < <(releases c2pa-v0.91.0-rc.1 c2pa-rc-v0.91.0-rc.1)
expect_equal "${status} ${resolved}" "0 v0.91.0-rc.1"

begin "rc: a candidate the stable release has overtaken is nothing to track"
resolve --mode rc --stable v0.92.3 < <(releases c2pa-v0.92.3 c2pa-rc-v0.92.0-rc.1)
expect_equal "${status} ${resolved}" "3 "

begin "rc: a draft candidate is not published"
resolve --mode rc --stable v0.92.3 < <(releases c2pa-rc-v0.93.0-rc.1 | jq '.[0].draft = true')
expect_equal "${status} ${resolved}" "3 "

# --- the copy in the C2PAC build phase ---------------------------------------

# The phase is one escaped string in the project file. Its escapes are JSON's.
phase="$(grep -o 'shellScript = "#!/bin/bash\\nset -e\\n\\necho \\"C2PAC Framework Builder.*";$' "${PBXPROJ}" \
    | sed -e 's/^shellScript = //' -e 's/;$//' | jq -r .)"

# function_text <name>: a function's definition, from stdin.
function_text() {
    awk -v start="^$1\\\\(\\\\) \\\\{" '$0 ~ start { on = 1 } on { print } on && /^}/ { exit }'
}

begin "the build phase carries the same rule"
[ -n "${phase}" ] || fail "could not read the C2PAC build phase out of ${PBXPROJ}"
[ -n "$(printf '%s\n' "${phase}" | function_text c2pa_release_tags)" ] || fail "the build phase has no c2pa_release_tags"
expect_equal "$(printf '%s\n' "${phase}" | function_text c2pa_release_tags)" \
    "$(function_text c2pa_release_tags < "${SCRIPTS}/c2pa-release-tags.sh")"

# The phase's own functions, run against a curl that only "has" the archives
# of one tag and records what it was asked for. The variables and the curl
# function are used by the functions that eval brings in.
# shellcheck disable=SC2034,SC2317
download() {
    (
        C2PA_VERSION="$1"
        GITHUB_ORG="contentauth"
        curl() {
            local url=""
            local argument
            for argument in "$@"; do
                case "${argument}" in https://*) url="${argument}" ;; esac
            done
            echo "${url}" >> "${WORK}/requests"
            case "${url}" in */releases/download/"${AVAILABLE_TAG}"/*) : > "${WORK}/archive.zip"; return 0 ;; esac
            return 22
        }
        eval "$(printf '%s\n' "${phase}" | function_text c2pa_release_tags)"
        eval "$(printf '%s\n' "${phase}" | function_text download_archive)"
        download_archive aarch64-apple-darwin "${WORK}/archive.zip"
    ) > "${WORK}/output" 2>&1
    status=$?
    requests="$(cat "${WORK}/requests" 2>/dev/null)"
    rm -f "${WORK}/requests" "${WORK}/archive.zip"
}

BASE="https://github.com/contentauth/c2pa-rs/releases/download"

begin "the build phase downloads a stable release from its one tag"
AVAILABLE_TAG="c2pa-v0.92.3" download v0.92.3
expect_equal "${status} ${requests}" "0 ${BASE}/c2pa-v0.92.3/c2pa-v0.92.3-aarch64-apple-darwin.zip"

begin "the build phase downloads a release candidate from the candidate tag"
AVAILABLE_TAG="c2pa-rc-v0.92.0-rc.1" download v0.92.0-rc.1
expect_equal "${status} ${requests}" "0 ${BASE}/c2pa-rc-v0.92.0-rc.1/c2pa-v0.92.0-rc.1-aarch64-apple-darwin.zip"

begin "the build phase falls back to the older tag for a release candidate"
AVAILABLE_TAG="c2pa-v0.90.0-rc.3" download v0.90.0-rc.3
expect_equal "${status} ${requests}" "0 ${BASE}/c2pa-rc-v0.90.0-rc.3/c2pa-v0.90.0-rc.3-aarch64-apple-darwin.zip
${BASE}/c2pa-v0.90.0-rc.3/c2pa-v0.90.0-rc.3-aarch64-apple-darwin.zip"

begin "the build phase fails when no tag has the archive"
AVAILABLE_TAG="none" download v0.92.0-rc.1
[ "${status}" -ne 0 ] || fail "exit status 0"
case "$(cat "${WORK}/output")" in
    *"c2pa-v0.92.0-rc.1-aarch64-apple-darwin.zip"*"c2pa-rc-v0.92.0-rc.1"*) ;;
    *) fail "the error did not name the archive and the tags tried: $(cat "${WORK}/output")" ;;
esac

if [ "${failures}" -gt 0 ]; then
    echo "${failures} failed"
    exit 1
fi
echo "All release tag tests passed."
