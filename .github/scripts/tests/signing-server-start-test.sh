#!/usr/bin/env bash
# Tests how the Makefile's signing-server-start target starts the server and
# waits for it. Run from anywhere:
#
#   bash .github/scripts/tests/signing-server-start-test.sh
#
# The real recipe runs, in a scratch directory, against stand-ins for
# xcodebuild, curl and the server binary, so it needs no Xcode, binds no port
# and touches nothing in the checkout. Exits non-zero when a case fails.

set -u

MAKEFILE="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)/Makefile"
WORK="$(mktemp -d)"
trap 'rm -rf "${WORK}"' EXIT

mkdir -p "${WORK}/bin"

cat > "${WORK}/bin/xcodebuild" <<'STUB'
#!/usr/bin/env bash
echo "build" >> "${STUB_ROOT}/calls.log"
STUB

# Answers the health check the way CURL_ANSWERS says: "always", "never", or
# "after:N" to fail N times and then answer.
cat > "${WORK}/bin/curl" <<'STUB'
#!/usr/bin/env bash
count_file="${STUB_ROOT}/curl.count"
count=$(( $(cat "${count_file}" 2>/dev/null || echo 0) + 1 ))
echo "${count}" > "${count_file}"
case "${CURL_ANSWERS}" in
    always) exit 0 ;;
    never) exit 7 ;;
    after:*) [ "${count}" -gt "${CURL_ANSWERS#after:}" ] && exit 0 || exit 7 ;;
esac
STUB

chmod +x "${WORK}/bin/xcodebuild" "${WORK}/bin/curl"

failures=0
current=""

fail() {
    echo "FAIL ${current}: $1"
    failures=$((failures + 1))
}

# run <case name> <curl answers> [make variable assignments...]
run() {
    current="$1"
    local answers="$2"
    shift 2
    rm -rf "${WORK}/run"
    mkdir -p "${WORK}/run/server/.build/debug"
    # The server binary records that it ran and writes to its log.
    cat > "${WORK}/run/server/.build/debug/SigningServer" <<STUB
#!/usr/bin/env bash
touch "${WORK}/run/launched"
echo "boom"
STUB
    chmod +x "${WORK}/run/server/.build/debug/SigningServer"
    output="$(cd "${WORK}/run" && PATH="${WORK}/bin:${PATH}" STUB_ROOT="${WORK}/run" CURL_ANSWERS="${answers}" \
        make -f "${MAKEFILE}" signing-server-start SIGNING_SERVER_DIR="${WORK}/run/server" "$@" 2>&1)"
    status=$?
}

run "refuses when something already answers" always
[ "${status}" -ne 0 ] || fail "exit status 0"
case "${output}" in
    *"Something already answers at http://127.0.0.1:8080; run make signing-server-stop first"*) ;;
    *) fail "output was: ${output}" ;;
esac
[ ! -e "${WORK}/run/launched" ] || fail "the server was started"
[ ! -e "${WORK}/run/calls.log" ] || fail "the server was built"

run "waits until the server answers" after:3
[ "${status}" -eq 0 ] || fail "exit status ${status}: ${output}"
[ -e "${WORK}/run/launched" ] || fail "the server was not started"
grep -q build "${WORK}/run/calls.log" 2>/dev/null || fail "the server was not built"
[ "$(cat "${WORK}/run/curl.count")" -eq 4 ] || fail "health was checked $(cat "${WORK}/run/curl.count") times, not 4"

run "gives up after the timeout and shows the log" never SIGNING_SERVER_START_TIMEOUT=2
[ "${status}" -ne 0 ] || fail "exit status 0"
case "${output}" in
    *"did not answer within 2 seconds"*boom*) ;;
    *) fail "output was: ${output}" ;;
esac

if [ "${failures}" -gt 0 ]; then
    echo "${failures} failed"
    exit 1
fi
echo "All signing server start tests passed."
