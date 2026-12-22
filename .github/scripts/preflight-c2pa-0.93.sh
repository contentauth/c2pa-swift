#!/usr/bin/env bash
# Test the Swift bindings against the actual pinned, source-built C FFI.
set -euo pipefail

revision=29acc00234e300d548d87a2bd9405879ea80137d
version=0.93.0-dev
checkout="${1:?usage: bash $0 <c2pa-rs checkout>}"
checkout="$(cd "$checkout" && pwd)"
root="$(cd "$(dirname "$0")/../.." && pwd)"

if [ "$(git -C "$checkout" rev-parse HEAD)" != "$revision" ] \
   || [ -n "$(git -C "$checkout" status --porcelain --untracked-files=no)" ]; then
  echo "Expected a clean c2pa-rs checkout at ${revision}" >&2
  exit 1
fi

work="$(mktemp -d "${TMPDIR:-/tmp}/c2pa-swift-0.93.XXXXXX")"
echo "Upstream: ${revision} (${version})"
echo "Build and test results: ${work}"
if [ -n "${GITHUB_OUTPUT:-}" ]; then
  echo "results=${work}" >> "$GITHUB_OUTPUT"
fi
mkdir "$work/archives"

# The macOS framework consumes both architectures. Use upstream's release
# feature set, generated header, and packaging rather than a Swift stub.
for target in aarch64-apple-darwin x86_64-apple-darwin; do
  make -C "$checkout/c2pa_c_ffi" release TARGET="$target"
  cp "$checkout/target/artifacts/c2pa-v${version}-${target}.zip" "$work/archives/"
done
cp "$checkout/Cargo.lock" "$work/Cargo.lock"

cd "$root"
# A fresh DerivedData directory is essential: the framework build phase only
# copies its header if absent, so reusing a release build can retain old APIs.
TEST_RUNNER_C2PA_EXPECTED_VERSION="c2pa-c-ffi/${version} c2pa-rs/${version}" \
  xcodebuild test \
    -workspace C2PA.xcworkspace \
    -scheme Library \
    -destination 'platform=macOS' \
    -derivedDataPath "$work/DerivedData" \
    -resultBundlePath "$work/TestResults.xcresult" \
    -only-testing:C2PATests/NativePreflightTests \
    CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY= CODE_SIGN_ENTITLEMENTS= \
    C2PA_ARCHIVE_DIR="$work/archives"

xcrun xcresulttool get test-results summary --path "$work/TestResults.xcresult" > "$work/summary.json"
if ! jq -e '.passedTests == 2 and .failedTests == 0 and .skippedTests == 0' "$work/summary.json"; then
  echo "Expected both native preflight tests to pass without skips" >&2
  exit 1
fi
