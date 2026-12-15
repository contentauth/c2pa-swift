#!/usr/bin/env bash
# Tests what update-schemas.sh does to the schemas c2pa-rs exports. Run from
# anywhere:
#
#   bash .github/scripts/tests/update-schemas-test.sh
#
# The real script runs against a stand-in c2pa-rs checkout and a stand-in
# cargo that "exports" prepared files, so it needs no Rust toolchain and no
# network, and writes only to a scratch directory. Needs bash, git and jq.
# Exits non-zero when a case fails.

# The dollar signs in single quotes below are JSON keys, not shell variables.
# shellcheck disable=SC2016

set -u

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
SCRIPT="${ROOT}/.github/scripts/update-schemas.sh"
CHECKED_IN="${ROOT}/Library/Tests/Resources"
NAMES="Builder ManifestDefinition Reader Settings"
WORK="$(mktemp -d)"
trap 'rm -rf "${WORK}"' EXIT

failures=0
current=""

fail() {
    echo "FAIL ${current}: $1"
    failures=$((failures + 1))
}

# A checkout the script accepts as c2pa-rs at the tag for v9.9.9.
CHECKOUT="${WORK}/c2pa-rs"
mkdir -p "${CHECKOUT}"
# Signing is turned off so a machine that signs commits and tags by default
# neither prompts nor fails here.
{
    git -C "${CHECKOUT}" init --quiet \
        && git -C "${CHECKOUT}" -c user.name=test -c user.email=test@example.com -c commit.gpgsign=false \
            commit --quiet --allow-empty -m "stand-in" \
        && git -C "${CHECKOUT}" -c tag.gpgsign=false tag c2pa-v9.9.9
} || {
    echo "ERROR: could not create the stand-in c2pa-rs checkout" >&2
    exit 1
}

# Stands in for `cargo run -p export_schema`: copies the prepared files to
# where the exporter leaves its output.
mkdir -p "${WORK}/bin"
cat > "${WORK}/bin/cargo" <<'STUB'
#!/usr/bin/env bash
mkdir -p target/schema
cp "${EXPORTED}"/*.schema.json target/schema/
STUB
chmod +x "${WORK}/bin/cargo"

# begin <case name>: every schema starts as a minimal one, and a case
# overwrites the ones it is about.
begin() {
    current="$1"
    rm -rf "${WORK}/exported" "${WORK}/out" "${CHECKOUT}/target"
    mkdir -p "${WORK}/exported"
    local name
    for name in ${NAMES}; do
        printf '{"$schema": "https://json-schema.org/draft/2020-12/schema", "title": "%s"}\n' "${name}" \
            > "${WORK}/exported/${name}.schema.json"
    done
}

run() {
    output="$(PATH="${WORK}/bin:${PATH}" EXPORTED="${WORK}/exported" C2PA_RS_DIR="${CHECKOUT}" \
        C2PA_SCHEMA_VERSION="${1:-v9.9.9}" C2PA_SCHEMA_OUTPUT_DIR="${WORK}/out" bash "${SCRIPT}" 2>&1)"
    status=$?
}

expect_file() {
    local actual
    actual="$(cat "${WORK}/out/$1.schema.json" 2>&1)"
    [ "${actual}" = "$2" ] || fail "$1.schema.json was:
${actual}"
}

begin "the release is stamped after \$schema"
cat > "${WORK}/exported/Settings.schema.json" <<'JSON'
{"$schema": "https://json-schema.org/draft/2020-12/schema", "title": "Settings", "type": "object"}
JSON
run
[ "${status}" -eq 0 ] || fail "exit status ${status}: ${output}"
expect_file Settings '{
  "$schema": "https://json-schema.org/draft/2020-12/schema",
  "$comment": "Generated from c2pa-rs v9.9.9 by make update-schemas.",
  "title": "Settings",
  "type": "object"
}'

begin "an existing stamp is replaced, where it belongs"
cat > "${WORK}/exported/Settings.schema.json" <<'JSON'
{"title": "Settings", "$comment": "Generated from c2pa-rs v1.0.0 by make update-schemas.", "$schema": "https://json-schema.org/draft/2020-12/schema", "type": "object"}
JSON
run
expect_file Settings '{
  "title": "Settings",
  "$schema": "https://json-schema.org/draft/2020-12/schema",
  "$comment": "Generated from c2pa-rs v9.9.9 by make update-schemas.",
  "type": "object"
}'

begin "without \$schema the stamp goes last"
cat > "${WORK}/exported/Settings.schema.json" <<'JSON'
{"title": "Settings", "type": "object"}
JSON
run
expect_file Settings '{
  "title": "Settings",
  "type": "object",
  "$comment": "Generated from c2pa-rs v9.9.9 by make update-schemas."
}'

begin "every generated instance_id default is fixed, at any depth"
cat > "${WORK}/exported/Builder.schema.json" <<'JSON'
{
  "$schema": "https://json-schema.org/draft/2020-12/schema",
  "properties": {
    "instance_id": {"type": "string", "default": "xmp:iid:1b2c3d4e"},
    "title": {"type": "string", "default": "untouched"}
  },
  "$defs": {
    "Ingredient": {"properties": {"instance_id": {"default": "xmp:iid:99"}}},
    "NoDefault": {"properties": {"instance_id": {"type": "string"}}},
    "Listed": {"anyOf": [{"properties": {"instance_id": {"default": "xmp:iid:77"}}}]}
  }
}
JSON
run
expect_file Builder '{
  "$schema": "https://json-schema.org/draft/2020-12/schema",
  "$comment": "Generated from c2pa-rs v9.9.9 by make update-schemas.",
  "properties": {
    "instance_id": {
      "type": "string",
      "default": "xmp.iid:00000000-0000-0000-0000-000000000000"
    },
    "title": {
      "type": "string",
      "default": "untouched"
    }
  },
  "$defs": {
    "Ingredient": {
      "properties": {
        "instance_id": {
          "default": "xmp.iid:00000000-0000-0000-0000-000000000000"
        }
      }
    },
    "NoDefault": {
      "properties": {
        "instance_id": {
          "type": "string"
        }
      }
    },
    "Listed": {
      "anyOf": [
        {
          "properties": {
            "instance_id": {
              "default": "xmp.iid:00000000-0000-0000-0000-000000000000"
            }
          }
        }
      ]
    }
  }
}'

begin "text and values are written as they were"
cat > "${WORK}/exported/Reader.schema.json" <<'JSON'
{"$schema": "s", "description": "Größe “quoted” \"q\" a/b <tag> tab\there", "numbers": [1, 1.5, 0.1, 100000000000], "empty": [], "none": {}, "flag": true, "nothing": null}
JSON
run
expect_file Reader '{
  "$schema": "s",
  "$comment": "Generated from c2pa-rs v9.9.9 by make update-schemas.",
  "description": "Größe “quoted” \"q\" a/b <tag> tab\there",
  "numbers": [
    1,
    1.5,
    0.1,
    100000000000
  ],
  "empty": [],
  "none": {},
  "flag": true,
  "nothing": null
}'

begin "the checked-in schemas come out as they went in"
stamp="$(jq -r '."$comment"' "${CHECKED_IN}/Settings.schema.json")"
release="${stamp#Generated from c2pa-rs }"
release="${release%% *}"
git -C "${CHECKOUT}" -c tag.gpgsign=false tag "c2pa-${release}" 2>/dev/null
for name in ${NAMES}; do
    cp "${CHECKED_IN}/${name}.schema.json" "${WORK}/exported/"
done
run "${release}"
[ "${status}" -eq 0 ] || fail "exit status ${status}: ${output}"
for name in ${NAMES}; do
    cmp -s "${CHECKED_IN}/${name}.schema.json" "${WORK}/out/${name}.schema.json" \
        || fail "${name}.schema.json differs from the checked-in copy"
done

begin "a release candidate is accepted under either of its tags"
git -C "${CHECKOUT}" -c tag.gpgsign=false tag c2pa-rc-v9.10.0-rc.1
run v9.10.0-rc.1
[ "${status}" -eq 0 ] || fail "under c2pa-rc-v9.10.0-rc.1, exit status ${status}: ${output}"
git -C "${CHECKOUT}" tag -d c2pa-rc-v9.10.0-rc.1 > /dev/null
git -C "${CHECKOUT}" -c tag.gpgsign=false tag c2pa-v9.10.0-rc.1
run v9.10.0-rc.1
[ "${status}" -eq 0 ] || fail "under c2pa-v9.10.0-rc.1, exit status ${status}: ${output}"
git -C "${CHECKOUT}" tag -d c2pa-v9.10.0-rc.1 > /dev/null

begin "a checkout at another release is refused"
run v9.10.0-rc.2
[ "${status}" -ne 0 ] || fail "exit status 0"
case "${output}" in
    *"is not at c2pa-rc-v9.10.0-rc.2 or c2pa-v9.10.0-rc.2"*) ;;
    *) fail "output was: ${output}" ;;
esac

# clone <version> <url>: the script without a checkout, cloning from url.
clone() {
    rm -rf "${WORK:?}/home"
    mkdir -p "${WORK}/home"
    output="$(HOME="${WORK}/home" PATH="${WORK}/bin:${PATH}" EXPORTED="${WORK}/exported" C2PA_RS_URL="$2" \
        C2PA_SCHEMA_VERSION="$1" C2PA_SCHEMA_OUTPUT_DIR="${WORK}/out" bash "${SCRIPT}" 2>&1)"
    status=$?
}

begin "a release candidate is cloned from whichever of its tags exists"
git -C "${CHECKOUT}" -c tag.gpgsign=false tag c2pa-v9.10.0-rc.1
clone v9.10.0-rc.1 "file://${CHECKOUT}"
[ "${status}" -eq 0 ] || fail "exit status ${status}: ${output}"
case "${output}" in
    *"Cloning c2pa-rs at c2pa-v9.10.0-rc.1"*) ;;
    *) fail "output was: ${output}" ;;
esac
git -C "${CHECKOUT}" tag -d c2pa-v9.10.0-rc.1 > /dev/null

begin "a release c2pa-rs has no tag for is named as such"
clone v9.10.0-rc.2 "file://${CHECKOUT}"
[ "${status}" -ne 0 ] || fail "exit status 0"
case "${output}" in
    *"c2pa-rs has none of these tags: c2pa-rc-v9.10.0-rc.2 c2pa-v9.10.0-rc.2"*) ;;
    *) fail "output was: ${output}" ;;
esac

begin "a c2pa-rs that cannot be reached is reported as git reports it"
clone v9.9.9 "file://${WORK}/no-such-repository"
[ "${status}" -ne 0 ] || fail "exit status 0"
case "${output}" in
    *"none of these tags"*) fail "reported as a missing tag: ${output}" ;;
    *"could not list the tags of file://${WORK}/no-such-repository"*) ;;
    *) fail "output was: ${output}" ;;
esac

begin "a schema c2pa-rs did not export is an error"
rm "${WORK}/exported/Reader.schema.json"
run
[ "${status}" -ne 0 ] || fail "exit status 0"
case "${output}" in
    *"did not export Reader.schema.json"*) ;;
    *) fail "output was: ${output}" ;;
esac

begin "a schema that is not JSON is an error and leaves no file behind"
echo "{ not json" > "${WORK}/exported/Builder.schema.json"
run
[ "${status}" -ne 0 ] || fail "exit status 0"
[ ! -e "${WORK}/out/Builder.schema.json" ] || fail "a Builder.schema.json was written"

begin "an empty schema is an error and leaves no file behind"
: > "${WORK}/exported/Builder.schema.json"
run
[ "${status}" -ne 0 ] || fail "exit status 0"
[ ! -e "${WORK}/out/Builder.schema.json" ] || fail "a Builder.schema.json was written"

if [ "${failures}" -gt 0 ]; then
    echo "${failures} failed"
    exit 1
fi
echo "All schema update tests passed."
