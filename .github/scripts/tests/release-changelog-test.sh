#!/usr/bin/env bash
# Tests for .github/scripts/release-changelog.sh and cliff.toml.
#
# Each case builds a throwaway git repository holding this checkout's
# cliff.toml and .github/scripts, makes commits and tags, runs the script, and
# checks what it wrote. Nothing is read from the network: the c2pa-rs
# changelogs come from the fixtures next to this file.
#
# git-cliff must be on PATH, or named by GIT_CLIFF; the default is the pinned
# version the release workflow uses.
#
# Usage: release-changelog-test.sh
# Exit codes: 0 when every check passes, 1 otherwise.
set -uo pipefail

root="$(cd "$(dirname "$0")/../../.." && pwd)"
fixtures="$root/.github/scripts/tests/fixtures"
export GIT_CLIFF="${GIT_CLIFF:-pipx run --spec git-cliff==2.14.2 git-cliff}"
export C2PA_RS_CHANGELOG="$fixtures/c2pa-rs-CHANGELOG.md"
export C2PA_FFI_CHANGELOG="$fixtures/c2pa-c-ffi-CHANGELOG.md"
export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@example.com
export GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@example.com
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

pass=0
fail=0
ok()  { echo "PASS $1"; pass=$((pass + 1)); }
bad() { echo "FAIL $1"; fail=$((fail + 1)); }
# check <name> <command...>: passes when the command succeeds.
check() { local name="$1"; shift; if "$@"; then ok "$name"; else bad "$name"; fi; }
# absent <grep args...>: passes when grep finds nothing.
absent() { ! grep -q "$@"; }

# The [Unreleased] guidance a fresh CHANGELOG.md starts with.
guidance='<!-- Hand-written notes for the next release go here, chiefly migration
guidance for breaking changes. The per-change lines are generated from
commit subjects when the release is made; do not add them by hand. -->'

# mkrepo <pin line>: a fresh repository in a new directory, made the current
# directory. The pin line goes into Configurations/Base.xcconfig; NOFILE
# leaves the file out. The first commit is tagged v0.0.5-beta.1 (ignored by
# the tag pattern) and v0.1.0, followed by the release workflow's own commit.
mkrepo() {
  local dir
  dir="$(mktemp -d "$work/repo.XXXX")"
  cd "$dir" || exit 1
  git init -q -b main .
  git config commit.gpgsign false
  git config tag.gpgsign false
  mkdir -p .github Configurations
  cp "$root/cliff.toml" .
  cp -R "$root/.github/scripts" .github/
  if [ "$1" != NOFILE ]; then
    printf '// Shared settings\n%s\n\nSWIFT_VERSION = 6.0\n' "$1" > Configurations/Base.xcconfig
  fi
  cat > CHANGELOG.md <<EOF
# Changelog

Header text.

## [Unreleased]

$guidance

## [0.1.0](https://github.com/contentauth/c2pa-swift/compare/v0.0.16...v0.1.0)
_12 November 2026_

Old section.
EOF
  git add -A
  git commit -qm "chore: initial"
  git tag v0.0.5-beta.1
  git tag v0.1.0
  c "Update Package.swift for release v0.1.0"
}

# c <subject> [paragraph...]: an empty commit.
c() {
  local args=() p
  for p in "$@"; do args+=(-m "$p"); done
  git commit -q --allow-empty "${args[@]}"
}

# bump <pin>: move the pin and commit it the way the tracker does.
bump() {
  sed -i.bak "s/^\([[:space:]]*C2PA_VERSION[[:space:]]*=[[:space:]]*\).*/\1$1/" Configurations/Base.xcconfig
  rm -f Configurations/Base.xcconfig.bak
  git add Configurations/Base.xcconfig
  c "chore: track c2pa-rs $1"
}

# notes <text>: put hand-written notes under the guidance in [Unreleased].
notes() {
  # Through the environment rather than awk -v, which BWK awk (macOS) refuses
  # for a value holding a newline.
  TEXT="$1" awk '
    { print }
    /commit subjects when the release is made; do not add them by hand\. -->/ { print ""; print ENVIRON["TEXT"] }
  ' CHANGELOG.md > CHANGELOG.md.new && mv CHANGELOG.md.new CHANGELOG.md
}

# run <version> <notes file>: run the script, keeping its output.
run() {
  .github/scripts/release-changelog.sh "$@" > "$work/out" 2> "$work/err"
}
err_has() { grep -qF -- "$1" "$work/err"; }

# The [Unreleased] section of CHANGELOG.md, without its heading.
unreleased() { awk '/^## \[Unreleased\]/ { f = 1; next } /^## \[/ { exit } f' CHANGELOG.md; }

# 1: a stable release with notes and every kind of commit.
mkrepo "C2PA_VERSION = v0.92.2"
c "feat(reader): add a thing (#200)"
c "Fix: stream thing (#201)"
c "chore: tidy"
c "Update c2pa-rs to v0.92.4 (#202)"
c "chore: track c2pa-rs v0.92.5 (#203)"
c "chore: update c2pa-rs to 0.92.6 (#206)"
c "chore: add a changelog modelled on c2pa-rs (#207)"
c "docs: explain it (#204)"
c "Update Package.swift for release v0.1.1-beta.1"
c "CI: bump actions (#205)"
notes "### Upgrading

* Do the thing."
if run v0.1.1 notes.md; then
  n=notes.md
  check "1 heading and compare link" grep -qx '## \[0.1.1\](https://github.com/contentauth/c2pa-swift/compare/v0.1.0...v0.1.1)' $n
  check "1 pin link" grep -q 'releases/tag/c2pa-v0.92.2)' $n
  check "1 feat line" grep -qx '\* \*(reader)\* Add a thing (\[#200\](https://github.com/contentauth/c2pa-swift/pull/200))' $n
  check "1 Fix: matched without regard to case" test -n "$(awk '/^### Fixed/ { f = 1 } f && /Stream thing/ { print; exit }' $n)"
  check "1 all three c2pa-rs bumps under Updated dependencies" test "$(awk '/^### Updated dependencies/ { f = 1; next } /^### / { f = 0 } f' $n | grep -c '^\*')" = 3
  check "1 chore left out" absent Tidy $n
  check "1 chore mentioning c2pa-rs left out" absent 'modelled on c2pa-rs' $n
  check "1 release commits skipped" absent 'Package.swift' $n
  check "1 CI: under Other" grep -q 'Bump actions' "$(awk '/^### Other/ { f = 1 } f' $n > "$work/other"; echo "$work/other")"
  check "1 notes carried" grep -qx '\* Do the thing\.' $n
  check "1 Unreleased left with the guidance only" test "$(unreleased)" = "
$guidance"
  check "1 section order" test "$(grep '^## \[' CHANGELOG.md | cut -d']' -f1 | tr '\n' '|')" = '## [Unreleased|## [0.1.1|## [0.1.0|'
  check "1 notes once" test "$(grep -c 'Do the thing' CHANGELOG.md)" = 1
else
  bad "1 run: $(cat "$work/err")"
fi

# 2: a version that is already in CHANGELOG.md.
if run v0.1.1 n2.md; then bad "2 duplicate accepted"; else check "2 duplicate" err_has "already has a section"; fi

# 3: a pre-release leaves CHANGELOG.md alone.
mkrepo "C2PA_VERSION = v0.92.2"
c "fix: x (#1)"
before="$(cat CHANGELOG.md)"
if run v0.1.1-beta.1 n.md; then
  check "3 pre-release leaves CHANGELOG.md" test "$(cat CHANGELOG.md)" = "$before"
  check "3 pre-release notes" grep -q '^## \[0.1.1-beta.1\]' n.md
  check "3 no notes block" absent Upgrading n.md
else
  bad "3 run: $(cat "$work/err")"
fi

# 4: only chores and release commits since the last stable tag.
mkrepo "C2PA_VERSION = v0.92.2"
c "chore: tidy"
c "Update Package.swift for release v0.1.1-beta.1"
if run v0.1.1 n.md; then bad "4 nothing releasable accepted"; else check "4 nothing releasable" err_has "no releasable commits"; fi

# 5, 6, 7: no pin line, no pin file, a version without its v.
mkrepo ""
c "fix: x"
if run v0.1.1 n.md; then bad "5 no pin accepted"; else check "5 no pin" err_has "no C2PA_VERSION in Configurations/Base.xcconfig"; fi
mkrepo NOFILE
c "fix: x"
if run v0.1.1 n.md; then bad "6 no pin file accepted"; else check "6 no pin file" err_has "the file is missing"; fi
if run 0.1.1 n.md; then bad "7 unprefixed version accepted"; else check "7 bad version" err_has "must look like v1.2.3"; fi

# 8, 9, 10: breaking chores and an untyped commit with a body.
mkrepo "C2PA_VERSION = v0.92.2"
c "chore!: raise the iOS floor to 17 (#10)"
c "chore: raise the Swift floor (#11)" "BREAKING CHANGE: needs Swift 6.4."
c "Rework the stream bridge (#12)" "* bullet one" "* bullet two"
if run v0.2.0 n.md; then
  check "8 chore! kept" grep -q '^\* \[\*\*breaking\*\*\] Raise the iOS floor to 17' n.md
  check "9 chore breaking only by its footer kept" grep -q '^\* \[\*\*breaking\*\*\] Raise the Swift floor' n.md
  check "10 untyped commit gives its first line" grep -q '^\* Rework the stream bridge' n.md
  check "10 untyped commit body left out" absent bullet n.md
else
  bad "8-10 run: $(cat "$work/err")"
fi

# 11: a release-candidate pin is refused.
mkrepo "C2PA_VERSION = v0.93.0-rc.1"
c "fix: x (#1)"
if run v0.2.0 n.md; then
  bad "11 rc pin accepted"
else
  check "11 rc pin refused" err_has "release-changelog: C2PA_VERSION v0.93.0-rc.1 is a release candidate; bindings release only on full c2pa-rs versions"
fi

# 12, 13, 14: comments in the notes, and notes above the guidance.
mkrepo "C2PA_VERSION = v0.92.2"
c "fix: x (#1)"
notes '### Upgrading

```xml
<!-- keep this -->
<key>NSCameraUsageDescription</key>
```

<!-- a bare note comment -->
* Last line.'
if run v0.1.1 n.md; then
  check "12 comment in a fenced example kept in the notes" grep -qx '<!-- keep this -->' n.md
  check "14 bare comment kept in the notes" grep -qx '<!-- a bare note comment -->' n.md
  check "12 Unreleased has the guidance only" test "$(unreleased)" = "
$guidance"
  check "12 example kept whole" grep -q NSCameraUsageDescription n.md
  check "12 fenced comment once in CHANGELOG.md" test "$(grep -c 'keep this' CHANGELOG.md)" = 1
else
  bad "12 run: $(cat "$work/err")"
fi
mkrepo "C2PA_VERSION = v0.92.2"
c "fix: x (#1)"
awk '{ print } /^## \[Unreleased\]$/ { print ""; print "### Upgrading"; print ""; print "* Above the guidance." }' CHANGELOG.md > CHANGELOG.md.new && mv CHANGELOG.md.new CHANGELOG.md
if run v0.1.1 n.md; then
  check "13 notes above the guidance carried" grep -q 'Above the guidance' n.md
  check "13 guidance not in the notes" absent 'Hand-written notes' n.md
  check "13 Unreleased left with the guidance only" test "$(unreleased)" = "
$guidance"
else
  bad "13 run: $(cat "$work/err")"
fi

# 15 to 22: a release that moves the c2pa-rs pin.
summary_error="release-changelog: C2PA_VERSION moved from v0.92.0 to v0.92.2; write a summary under '### Changes from c2pa-rs' in [Unreleased]"

# 15: moved, with no summary.
mkrepo "C2PA_VERSION = v0.92.0"
bump v0.92.2
c "fix: x (#1)"
if run v0.1.1 n.md; then bad "15 moved pin without a summary accepted"; else check "15 moved pin needs a summary" err_has "$summary_error"; fi

# 16: moved, with only a comment under the heading.
mkrepo "C2PA_VERSION = v0.92.0"
bump v0.92.2
c "fix: x (#1)"
notes "### Changes from c2pa-rs

<!-- todo -->"
if run v0.1.1 n.md; then bad "16 comment-only summary accepted"; else check "16 comment-only summary refused" err_has "$summary_error"; fi

# 17: moved, with a summary.
mkrepo "C2PA_VERSION = v0.92.0"
bump v0.92.2
c "fix: x (#1)"
notes "### Changes from c2pa-rs

Trust fixes."
if run v0.1.1 n.md; then
  check "17 pin line names the previous pin" grep -qxF 'Pins [c2pa-rs v0.92.2](https://github.com/contentauth/c2pa-rs/releases/tag/c2pa-v0.92.2), up from v0.92.0.' n.md
  check "17 summary carried" grep -qx 'Trust fixes\.' n.md
else
  bad "17 run: $(cat "$work/err")"
fi

# 18: not moved.
mkrepo "C2PA_VERSION = v0.92.2"
c "fix: x (#1)"
if run v0.1.1 n.md; then
  check "18 unmoved pin line unchanged" grep -qxF 'Pins [c2pa-rs v0.92.2](https://github.com/contentauth/c2pa-rs/releases/tag/c2pa-v0.92.2).' n.md
  check "18 no extract" absent '<details>' n.md
else
  bad "18 run: $(cat "$work/err")"
fi

# 19: a downgrade.
mkrepo "C2PA_VERSION = v0.92.0"
bump v0.91.7
c "fix: x (#1)"
notes "### Changes from c2pa-rs

Back."
if run v0.1.1 n.md; then bad "19 downgrade accepted"; else check "19 downgrade refused" err_has "lower than"; fi

# 20: no stable tag before HEAD.
mkrepo "C2PA_VERSION = v0.92.0"
git tag -d v0.1.0 > /dev/null
bump v0.92.2
c "fix: x (#1)"
if run v0.1.1 n.md; then
  check "20 no stable tag: no previous pin" absent 'up from' n.md
else
  bad "20 run: $(cat "$work/err")"
fi

# 21: the previous pin written without spaces and with a trailing one.
mkrepo "C2PA_VERSION=v0.92.0 "
bump v0.92.2
c "fix: x (#1)"
if run v0.1.1 n.md; then bad "21 unspaced previous pin: moved pin without a summary accepted"; else check "21 unspaced previous pin read" err_has "$summary_error"; fi

# 22: a shallow clone has no tags to find the previous pin from.
mkrepo "C2PA_VERSION = v0.92.0"
bump v0.92.2
c "fix: x (#1)"
shallow="$(mktemp -d "$work/shallow.XXXX")"
git clone -q --depth 1 "file://$PWD" "$shallow/repo" 2> /dev/null
cd "$shallow/repo" || exit 1
if run v0.1.1 n.md; then bad "22 shallow clone accepted"; else check "22 shallow clone refused" err_has "full history"; fi

# 37: a summary that is only a fenced example counts as a summary.
mkrepo "C2PA_VERSION = v0.92.0"
bump v0.92.2
c "fix: x (#1)"
notes '### Changes from c2pa-rs

```swift
// nothing to change
```'
if run v0.1.1 n.md; then ok "37 fenced-only summary accepted"; else bad "37 fenced-only summary refused: $(cat "$work/err")"; fi

echo "pass=$pass fail=$fail"
[ "$fail" -eq 0 ]
