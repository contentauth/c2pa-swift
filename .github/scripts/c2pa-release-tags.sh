#!/usr/bin/env bash
# Sourced, never executed. The c2pa-rs release tags a version's archives may
# be published under, one per line, the most likely first.
#
# c2pa-rs tags a release candidate of a breaking train c2pa-rc-<version>. Every
# other release is tagged c2pa-<version>, and so were the candidates of earlier
# trains. The archives are named c2pa-<version>-<target>.zip under both. A
# version alone therefore does not say which tag its release has, and whoever
# needs the release tries these in order.
#
# The C2PAC build phase in Library/Library.xcodeproj/project.pbxproj cannot
# source this file, so it carries a copy of the function. The two must stay
# the same, and tests/c2pa-release-tags-test.sh fails the lint job if they do
# not.

c2pa_release_tags() {
    case "$1" in
        *-rc.*) printf '%s\n' "c2pa-rc-$1" "c2pa-$1" ;;
        *) printf '%s\n' "c2pa-$1" ;;
    esac
}
