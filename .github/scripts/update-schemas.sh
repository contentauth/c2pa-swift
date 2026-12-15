#!/usr/bin/env bash
#
# Regenerates the c2pa-rs JSON schemas the schema conformance tests check the
# Swift models against (Library/Tests/Resources/*.schema.json).
#
# The schemas come from the c2pa-rs release named by C2PA_VERSION in
# Configurations/Base.xcconfig. Run this after changing that version, then fix
# what SettingsSchemaConformanceTests and ManifestSchemaConformanceTests report.
#
# Environment:
#   C2PA_RS_DIR             An existing c2pa-rs checkout to use instead of
#                           cloning. It must already be at the tag for the
#                           version being exported.
#   C2PA_RS_URL             Clone c2pa-rs from here instead of GitHub.
#   C2PA_SCHEMA_VERSION     Export this release (for example v0.92.3) instead
#                           of the one C2PA_VERSION names.
#   C2PA_SCHEMA_OUTPUT_DIR  Write the schemas here instead of over the copies
#                           the tests use. The schema change workflow sets both
#                           to compare a newer release with those copies.
#
# Requires: git, cargo (the Rust toolchain c2pa-rs asks for), jq.

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
XCCONFIG="${REPO_ROOT}/Configurations/Base.xcconfig"
OUTPUT_DIR="${C2PA_SCHEMA_OUTPUT_DIR:-${REPO_ROOT}/Library/Tests/Resources}"
SCHEMAS=(Builder ManifestDefinition Reader Settings)
C2PA_RS_URL="${C2PA_RS_URL:-https://github.com/contentauth/c2pa-rs.git}"

VERSION="${C2PA_SCHEMA_VERSION:-}"
if [ -z "${VERSION}" ]; then
    VERSION="$(sed -n 's/^C2PA_VERSION[[:space:]]*=[[:space:]]*//p' "${XCCONFIG}" | tr -d '[:space:]')"
fi
if [ -z "${VERSION}" ]; then
    echo "ERROR: C2PA_VERSION not found in ${XCCONFIG}" >&2
    exit 1
fi
# A release candidate may be tagged c2pa-rc-<version>, so there can be two tags
# to look for.
# shellcheck source=.github/scripts/c2pa-release-tags.sh
. "${REPO_ROOT}/.github/scripts/c2pa-release-tags.sh"
TAGS="$(c2pa_release_tags "${VERSION}")"
mkdir -p "${OUTPUT_DIR}"

if [ -n "${C2PA_RS_DIR:-}" ]; then
    CHECKOUT="${C2PA_RS_DIR}"
    # The schemas are stamped with the version, so they must come from it.
    if ! git -C "${CHECKOUT}" tag --points-at HEAD | grep -qxF "${TAGS}"; then
        echo "ERROR: ${CHECKOUT} is not at $(printf '%s' "${TAGS}" | tr '\n' ' ' | sed 's/ / or /')" >&2
        exit 1
    fi
    echo "Using the c2pa-rs checkout at ${CHECKOUT}"
else
    WORK_DIR="$(mktemp -d)"
    trap 'rm -rf "${WORK_DIR}"' EXIT
    CHECKOUT="${WORK_DIR}/c2pa-rs"
    # Ask which of the tags exists before cloning, so that failing to reach
    # c2pa-rs is reported as git reports it rather than as a missing tag.
    TAG=""
    for tag in ${TAGS}; do
        if ! found="$(git ls-remote --tags "${C2PA_RS_URL}" "refs/tags/${tag}")"; then
            echo "ERROR: could not list the tags of ${C2PA_RS_URL}" >&2
            exit 1
        fi
        if [ -n "${found}" ]; then
            TAG="${tag}"
            break
        fi
    done
    if [ -z "${TAG}" ]; then
        echo "ERROR: c2pa-rs has none of these tags: $(printf '%s' "${TAGS}" | tr '\n' ' ')" >&2
        exit 1
    fi
    echo "Cloning c2pa-rs at ${TAG}..."
    git clone --quiet --depth 1 --branch "${TAG}" "${C2PA_RS_URL}" "${CHECKOUT}"
fi

# What each exported schema goes through before it is written:
#
# - c2pa-rs gives every instance_id a freshly generated default, so an unchanged
#   schema would otherwise differ on every run. Each is set to a fixed value.
# - "$comment" records the release, directly after "$schema", or last when
#   there is no "$schema". The key order is otherwise kept.
FIXED_INSTANCE_ID="xmp.iid:00000000-0000-0000-0000-000000000000"
# shellcheck disable=SC2016 # the dollar signs belong to jq
NORMALIZE='
def fix_instance_id:
    if type == "object" then
        ( if (.properties | type) == "object"
              and (.properties.instance_id | type) == "object"
              and (.properties.instance_id | has("default"))
          then .properties.instance_id.default = $instance_id
          else . end )
        | map_values(fix_instance_id)
    elif type == "array" then map(fix_instance_id)
    else . end;

fix_instance_id
| del(."$comment")
| if has("$schema") then
      to_entries
      | map(if .key == "$schema" then ., {key: "$comment", value: $comment} else . end)
      | from_entries
  else . + {"$comment": $comment} end
'

echo "Exporting schemas from c2pa-rs ${VERSION}..."
(cd "${CHECKOUT}" && cargo run --quiet -p export_schema --no-default-features --features rust_native_crypto)

for name in "${SCHEMAS[@]}"; do
    source_file="${CHECKOUT}/target/schema/${name}.schema.json"
    if [ ! -f "${source_file}" ]; then
        echo "ERROR: c2pa-rs did not export ${name}.schema.json" >&2
        exit 1
    fi
    # jq writes to a file beside the destination first, so a schema it cannot
    # read leaves nothing half-written behind. -e makes an empty export, which
    # jq would otherwise turn into an empty file and success, an error too.
    jq -e --arg comment "Generated from c2pa-rs ${VERSION} by make update-schemas." \
        --arg instance_id "${FIXED_INSTANCE_ID}" "${NORMALIZE}" "${source_file}" \
        > "${OUTPUT_DIR}/${name}.schema.json.tmp" || {
        rm -f "${OUTPUT_DIR}/${name}.schema.json.tmp"
        echo "ERROR: could not read ${name}.schema.json as c2pa-rs exported it" >&2
        exit 1
    }
    mv "${OUTPUT_DIR}/${name}.schema.json.tmp" "${OUTPUT_DIR}/${name}.schema.json"
    echo "  Wrote ${OUTPUT_DIR#"${REPO_ROOT}/"}/${name}.schema.json"
done

echo "Schemas updated to c2pa-rs ${VERSION}."
