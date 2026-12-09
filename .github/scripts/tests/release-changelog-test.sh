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
  check "1 CI: under Other" grep -q 'Bump actions' "$(awk '/^### Other/ { f = 1; next } /^### / { f = 0 } f' $n > "$work/other"; echo "$work/other")"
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

# 3: a pre-release leaves CHANGELOG.md, and the notes in it, alone.
mkrepo "C2PA_VERSION = v0.92.2"
c "fix: x (#1)"
notes "### Upgrading

* Pre-release note."
before="$(cat CHANGELOG.md)"
if run v0.1.1-beta.1 n.md; then
  check "3 pre-release leaves CHANGELOG.md" test "$(cat CHANGELOG.md)" = "$before"
  check "3 pre-release notes" grep -q '^## \[0.1.1-beta.1\]' n.md
  check "3 pre-release carries the notes" grep -qx '\* Pre-release note\.' n.md
  check "3 notes still under Unreleased for the release" test "$(unreleased | grep -c 'Pre-release note')" = 1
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

# 23 to 36: the c2pa-rs entries added for a moved pin, from the fixtures.
# moved_repo <from> <to>: a release moving the pin, with a summary followed by
# another subsection.
moved_repo() {
  mkrepo "C2PA_VERSION = $1"
  bump "$2"
  c "fix: x (#1)"
  notes "### Changes from c2pa-rs

Summary line.

### Upgrading

* Do X."
}
# line_of <fixed text> <file>: the number of the first line holding the text.
line_of() { grep -nF -- "$1" "$2" | head -1 | cut -d: -f1; }
# in_order <file> <text>...: the texts appear in this order.
in_order() {
  local file="$1" prev=0 at
  shift
  for t in "$@"; do
    at="$(line_of "$t" "$file")"
    [ -n "$at" ] && [ "$at" -gt "$prev" ] || return 1
    prev="$at"
  done
}

moved_repo v0.91.7 v0.92.2
if run v0.1.1 n.md; then
  check "23 extract placed under the summary, before the next subsection" in_order n.md 'Summary line.' '<details>' '</details>' '### Upgrading'
  check "23 extract summary" grep -qx '<summary>c2pa-rs changes from v0.91.7 to v0.92.2</summary>' n.md
  check "24 versions newest first" test "$(grep -o '^\[0\.[0-9.]*\]' n.md | tr '\n' ' ')" = '[0.92.2] [0.92.1] [0.92.0] [0.91.10] '
  check "24 release candidate left out" absent 'Only in the release candidate' n.md
  check "24 version with only dropped groups left out" absent -F '[0.91.9](' n.md
  check "24 previous pin's own version left out" absent 'Already released with the previous pin' n.md
  check "25 Documented and Other left out" absent -e 'Only documentation here' -e 'Fix miri errors' n.md
  check "25 breaking entry under Other kept" grep -qF 'Remove the legacy trust path' n.md
  # shellcheck disable=SC2016 # the backticks are Markdown, not a command
  check "25 continuation line kept with its entry" test "$(awk '/^\* Signing C2PA v1 claims/ { getline; print; exit }' n.md)" = '  scheduled for mid-January 2027. Omit `claim_version` to sign v2 claims. ([#2990](https://github.com/contentauth/c2pa-rs/pull/2990))'
  check "25 C API breaking changes kept" grep -qF 'C functions deprecated in 0.91 are removed' n.md
  check "25 C API breaking note kept" grep -qxF '> [!NOTE]' n.md
  check "25 Rust API breaking changes left out" absent 'Settings and trust configuration must be passed' n.md
  check "26 a PR in both changelogs listed once" test "$(grep -c 'Staple OCSP responses' n.md)" = 1
  check "26 the backport of an in-range PR left out" absent '(backport #2758)' n.md
  check "27 a backport of an out-of-range PR kept" grep -qF '(backport #3091)' n.md
  check "28 C API-only version links its compare URL" grep -qxF '[0.91.10](https://github.com/contentauth/c2pa-rs/compare/c2pa-c-ffi-v0.91.9...c2pa-c-ffi-v0.91.10)' n.md
  check "32 relative link in c2pa-rs made absolute at the new pin" grep -qF '[timeout guide](https://github.com/contentauth/c2pa-rs/blob/c2pa-v0.92.2/docs/timeouts.md)' n.md
  check "32 relative link in the C API changelog made absolute at the new pin" grep -qF '[C API guide](https://github.com/contentauth/c2pa-rs/blob/c2pa-v0.92.2/c2pa_c_ffi/docs/usage.md)' n.md
  check "33 build, lint, test and tooling entries left out" absent -e 'Clippy' -e 'release-plz' -e 'dbg!' -e 'Emscripten' -e 'Wasm32' -e 'Cargo 1.100' -e 'Refactor is_zero' -e 'log::debug!' -e 'intra-doc' n.md
  check "33 an entry that only contains 'test' as part of a word kept" grep -qF 'Use time-stamp genTime as attested time' n.md
  check "33 an entry naming headers in another sense kept" grep -qF 'Send signer TSA headers' n.md
  check "33 a breaking entry kept even when it reads like noise" grep -qF 'Drop the test-only signer' n.md
  check "33 a feature that also adds a test kept" grep -qF 'Add cawg.metadata label and test.' n.md
  check "33 an entry naming trust 1.x kept" grep -qF 'Read trust 1.1 lists from settings' n.md
  check "31 extract in the new CHANGELOG.md section" test "$(awk '/^## \[0.1.1\]/ { f = 1 } /^## \[0.1.0\]/ { f = 0 } f' CHANGELOG.md | grep -c '^<details>$')" = 1
  check "31 Unreleased left with the guidance only" test "$(unreleased)" = "
$guidance"
else
  bad "23-31 run: $(cat "$work/err")"
fi

# 29: a range with nothing to keep.
moved_repo v0.91.8 v0.91.9
if run v0.1.1 n.md; then
  check "29 nothing kept: no extract" absent '<details>' n.md
else
  bad "29 run: $(cat "$work/err")"
fi

# 30: a changelog that cannot be read.
moved_repo v0.91.7 v0.92.2
if C2PA_RS_CHANGELOG="$work/missing-CHANGELOG.md" run v0.1.1 n.md; then
  bad "30 unreadable changelog accepted"
else
  check "30 unreadable changelog refused" err_has "missing-CHANGELOG.md"
fi

# 34: a '#' line in a fenced block in the summary is not a heading, so the
# extract goes after the block, not into it.
mkrepo "C2PA_VERSION = v0.91.7"
bump v0.92.2
c "fix: x (#1)"
notes '### Changes from c2pa-rs

Set the pin:

```properties
# Base.xcconfig
C2PA_VERSION = v0.92.2
```

### Upgrading

* Do X.'
if run v0.1.1 n.md; then
  check "34 extract placed after a fenced block holding a # line" in_order n.md '# Base.xcconfig' 'C2PA_VERSION = v0.92.2' '<details>' '</details>' '### Upgrading'
else
  bad "34 run: $(cat "$work/err")"
fi

# 35: a lower-level heading inside the summary belongs to it.
mkrepo "C2PA_VERSION = v0.91.7"
bump v0.92.2
c "fix: x (#1)"
notes '### Changes from c2pa-rs

#### Validation

Stricter checks.

### Upgrading

* Do X.'
if run v0.1.1 n.md; then
  check "35 extract placed after a summary with a #### heading" in_order n.md '#### Validation' 'Stricter checks.' '<details>' '</details>' '### Upgrading'
else
  bad "35 run: $(cat "$work/err")"
fi

# 36: a c2pa-rs changelog with no section for the new pin is refused rather
# than giving an empty extract.
moved_repo v0.92.2 v0.92.3
if run v0.2.0 n.md; then
  bad "36 changelog without the new pin's section accepted"
else
  check "36 changelog without the new pin's section refused" err_has "no section for 0.92.3"
fi

# 39: a fenced example inside a comment under the summary heading is not a
# summary: the comment is hidden when the notes are rendered.
mkrepo "C2PA_VERSION = v0.92.0"
bump v0.92.2
c "fix: x (#1)"
notes '### Changes from c2pa-rs

<!-- TODO summarise, for example:
```markdown
* thing
```
-->'
if run v0.1.1 n.md; then bad "39 fenced example in a comment accepted as a summary"; else check "39 fenced example in a comment refused" err_has "$summary_error"; fi

# 40: a bare comment in notes written above the guidance is a note, and the
# guidance stays in [Unreleased].
mkrepo "C2PA_VERSION = v0.92.2"
c "fix: x (#1)"
awk '{ print } /^## \[Unreleased\]$/ { print ""; print "### Upgrading"; print ""; print "<!-- reviewers: see the migration PR -->"; print "* Do X." }' CHANGELOG.md > CHANGELOG.md.new && mv CHANGELOG.md.new CHANGELOG.md
if run v0.1.1 n.md; then
  check "40 note comment above the guidance kept in the notes" grep -qxF '<!-- reviewers: see the migration PR -->' n.md
  check "40 guidance not in the notes" absent 'Hand-written notes' n.md
  check "40 Unreleased left with the guidance only" test "$(unreleased)" = "
$guidance"
else
  bad "40 run: $(cat "$work/err")"
fi

# 38: the release notes are the section followed by the install text.
cd "$work" || exit 1
printf '## [0.2.0]\n\nSection body.\n' > section.md
if GITHUB_REPOSITORY=contentauth/c2pa-swift "$root/.github/scripts/release-notes.sh" v0.2.0 section.md abc123 notes-out.md 2> "$work/err"; then
  check "38 section first" test "$(head -1 notes-out.md)" = '## [0.2.0]'
  check "38 package version" grep -qF '.package(url: "https://github.com/contentauth/c2pa-swift.git", exact: "v0.2.0")' notes-out.md
  check "38 binary target URL" grep -qF 'url: "https://github.com/contentauth/c2pa-swift/releases/download/v0.2.0/C2PAC.xcframework.zip",' notes-out.md
  check "38 checksum" grep -qF 'checksum: "abc123"' notes-out.md
  check "38 section above the install text" in_order notes-out.md 'Section body.' '## Supported Platforms' '## Installation'
else
  bad "38 run: $(cat "$work/err")"
fi

echo "pass=$pass fail=$fail"
[ "$fail" -eq 0 ]
