#!/usr/bin/env bash
# Print the c2pa-rs changelog entries that matter to consumers of the
# bindings, for a move of the c2pa-rs pin, as a collapsed <details> block.
#
# c2pa-rs keeps a changelog per crate, and two affect the bindings: the root
# CHANGELOG.md (the c2pa crate: parsing, validation, trust, networking) and
# c2pa_c_ffi/CHANGELOG.md (the C API itself). Both are read at the tag of the
# new pin. From each, the sections for the versions after <from> up to and
# including <to> are taken, pre-releases aside. From those sections:
#   - Added, Changed, Deprecated, Removed, Fixed and Security are kept;
#   - Breaking changes is kept from the C API changelog only, since the root
#     one describes the Rust API, which binding consumers do not call;
#   - any entry marked [**breaking**] is kept, whatever its group;
#   - everything else (Documented, Other, Updated dependencies) is dropped,
#     and so is an entry about building, linting or testing c2pa-rs itself
#     (Clippy, toolchain and Emscripten pins, tests, benches, refactors),
#     unless it is breaking.
# An entry from the C API changelog whose PR the root one already lists for
# that version is dropped, and so is a "(backport #N)" entry when PR #N itself
# is listed in the range. A relative link is made absolute, into c2pa-rs at
# the tag of the new pin. Versions are printed newest first; one with nothing
# kept is left out, and when nothing is kept at all nothing is printed.
#
# C2PA_RS_CHANGELOG and C2PA_FFI_CHANGELOG name local files to read in place
# of the copies on GitHub, for the tests.
#
# Usage: c2pa-rs-changes.sh <from> <to>     e.g. v0.92.0 v0.92.2
#
# Exit codes:
#   0  the block, or nothing, is printed
#   1  usage error, a changelog could not be read, or the c2pa crate's one
#      has no section for <to>
set -euo pipefail

die() {
  echo "c2pa-rs-changes: $*" >&2
  exit 1
}

from="${1:-}"
to="${2:-}"
for v in "$from" "$to"; do
  [[ "$v" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "usage: $0 <from> <to>, each vX.Y.Z; got '${v}'"
done

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

# changelog <environment variable value> <path in c2pa-rs> <copy>: the file
# named by the variable, or the one at the tag of the new pin.
changelog() {
  local local_file="$1" path="$2" copy="$3"
  if [ -n "$local_file" ]; then
    [ -r "$local_file" ] || die "cannot read ${local_file}"
    cp "$local_file" "$copy"
  else
    local url="https://raw.githubusercontent.com/contentauth/c2pa-rs/c2pa-${to}/${path}"
    curl -fsSL "$url" -o "$copy" || die "cannot fetch ${url}"
  fi
}
changelog "${C2PA_RS_CHANGELOG:-}" CHANGELOG.md "$tmp/rs.md"
changelog "${C2PA_FFI_CHANGELOG:-}" c2pa_c_ffi/CHANGELOG.md "$tmp/ffi.md"

# Pass one: one record per kept entry, from both files, as
#   key <TAB> version <TAB> source <TAB> PR <TAB> backport of <TAB> entry
# where key orders versions, source is 1 for the root file and 2 for the C API
# one, and the entry's lines are joined by \036. Each in-range version heading
# also gives a record
#   H <TAB> version <TAB> source <TAB> compare URL
awk -v from="${from#v}" -v to="${to#v}" -v base="https://github.com/contentauth/c2pa-rs/blob/c2pa-${to}/" '
  function key(v,   p) {
    split(v, p, ".")
    return sprintf("%09d%09d%09d", p[1], p[2], p[3])
  }
  # absolute: s with each relative link target made a link into c2pa-rs at
  # the new pin, from the directory of the changelog it came from, since the
  # release notes are read outside c2pa-rs.
  function absolute(s,   out, target) {
    out = ""
    while (match(s, /\]\([^)]*\)/)) {
      target = substr(s, RSTART + 2, RLENGTH - 3)
      if (target !~ /^([A-Za-z][A-Za-z0-9+.-]*:|#|\/)/) target = base (src == 2 ? "c2pa_c_ffi/" : "") target
      out = out substr(s, 1, RSTART + 1) target ")"
      s = substr(s, RSTART + RLENGTH)
    }
    return out s
  }
  # noise: whether an entry is about building, linting or testing c2pa-rs
  # itself, which no consumer of the bindings sees. Matched on the text of
  # the entry without its PR link, and on whole words, so "attested" and
  # "trust 1.1" are not noise. Tests count only where the entry is about the
  # tests themselves ("in test", "test fixtures"), so a feature that comes
  # with a test is kept.
  function noise(s,   t) {
    t = tolower(s)
    gsub(/\(\[#[0-9]+\]\([^)]*\)\)/, "", t)
    return t ~ /clippy|release-plz|dbg!|intra-doc|emscripten|wasm|nightly|log::/ ||
           t ~ /(^|[^a-z])(rust|cargo)( version)? 1\.[0-9]/ ||
           t ~ /(^|[^a-z])(noop|refactor|bench|benches|testing)([^a-z]|$)/ ||
           t ~ /(^|[^a-z])(in|fix|flaky|failing) tests?([^a-z]|$)/ ||
           t ~ /(^|[^a-z])tests? fixtures?([^a-z]|$)/
  }
  function flush() {
    if (entry == "") return
    kept = ((group == "Added" || group == "Changed" || group == "Deprecated" ||
             group == "Removed" || group == "Fixed" || group == "Security") && !noise(first)) ||
           (group == "Breaking changes" && src == 2) ||
           index(first, "[**breaking**]") > 0
    # An entry with a blank-separated part, such as a [!NOTE] blockquote,
    # needs a blank line after it too, or Markdown would take the next entry
    # into that part.
    if (index(entry, "\036\036")) entry = entry "\036"
    if (in_range && kept) {
      pr = ""; s = first
      while (match(s, /\[#[0-9]+\]\(/)) { pr = substr(s, RSTART + 2, RLENGTH - 4); s = substr(s, RSTART + RLENGTH) }
      bp = ""
      if (match(first, /\(backport #[0-9]+\)/)) bp = substr(first, RSTART + 11, RLENGTH - 12)
      printf "%s\t%s\t%d\t%s\t%s\t%s\n", key(version), version, src, pr, bp, absolute(entry)
    }
    entry = ""; blank = 0
  }
  FNR == 1 { flush(); src = (FILENAME == ARGV[1]) ? 1 : 2; in_range = 0; group = "" }
  /^## \[/ {
    flush()
    version = $0; sub(/^## \[/, "", version); sub(/\].*$/, "", version)
    url = ""
    if (match($0, /\]\([^)]*\)/)) url = substr($0, RSTART + 2, RLENGTH - 3)
    in_range = (version ~ /^[0-9]+\.[0-9]+\.[0-9]+$/ && key(version) > key(from) && key(version) <= key(to))
    if (in_range) printf "H\t%s\t%d\t%s\n", version, src, url
    group = ""
    next
  }
  /^### / { flush(); group = substr($0, 5); next }
  group == "" { next }
  /^\* / { flush(); entry = $0; first = $0; next }
  /^[[:space:]]*$/ { if (entry != "") blank = 1; next }
  {
    # Anything else in a group belongs to the entry above it: an indented
    # continuation line, or a blockquote such as a [!NOTE].
    if (entry == "") next
    entry = entry (blank ? "\036" : "") "\036" $0
    blank = 0
  }
  END { flush() }
' "$tmp/rs.md" "$tmp/ffi.md" > "$tmp/records"

# The c2pa crate's changelog at the new pin's tag always has that version's
# section. Without it the format has changed under us, and an empty extract
# would go out as if c2pa-rs had changed nothing.
grep -qF "$(printf 'H\t%s\t1\t' "${to#v}")" "$tmp/records" \
  || die "the c2pa-rs changelog at c2pa-${to} has no section for ${to#v}"

# Pass two: drop duplicates and in-range backports, then print newest first.
awk -F '\t' -v from="$from" -v to="$to" '
  # The root file heading supplies the compare link, the C API one only when
  # the root file has no such version.
  $1 == "H" {
    if ($3 == 1 || !($2 in vurl)) vurl[$2] = $4
    next
  }
  {
    n++
    k[n] = $1; ver[n] = $2; src[n] = $3; pr[n] = $4; bp[n] = $5; text[n] = $6
    if ($4 != "") listed[$4] = 1
    if ($4 != "" && $3 == 1) root_pr[$2, $4] = 1
  }
  END {
    for (i = 1; i <= n; i++) {
      if (bp[i] != "" && (bp[i] in listed)) continue
      if (src[i] == 2 && pr[i] != "" && ((ver[i], pr[i]) in root_pr)) continue
      if (!(ver[i] in seen)) {
        seen[ver[i]] = 1
        nv++; vers[nv] = ver[i]; vkey[nv] = k[i]
      }
      body[ver[i]] = body[ver[i]] text[i] "\n"
    }
    if (nv == 0) exit
    # Newest first: a plain insertion sort, the lists are short.
    for (i = 2; i <= nv; i++) {
      v = vers[i]; kv = vkey[i]
      for (j = i - 1; j >= 1 && vkey[j] < kv; j--) { vers[j + 1] = vers[j]; vkey[j + 1] = vkey[j] }
      vers[j + 1] = v; vkey[j + 1] = kv
    }
    print "<details>"
    printf "<summary>c2pa-rs changes from %s to %s</summary>\n", from, to
    for (i = 1; i <= nv; i++) {
      v = vers[i]
      print ""
      if (vurl[v] != "") printf "[%s](%s)\n", v, vurl[v]; else print v
      print ""
      b = body[v]
      gsub(/\036/, "\n", b)
      printf "%s", b
    }
    print ""
    print "</details>"
  }
' "$tmp/records"
