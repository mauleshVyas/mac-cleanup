#!/bin/zsh
set -euo pipefail
export LC_ALL=C
umask 077
script_name=${0:t}

usage() {
    print -u2 "Usage: $script_name --check | DEVELOPER_ID_SHA1 NOTARY_KEYCHAIN_PROFILE"
    print -u2 "Builds and submits Mac Cleanup to Apple. Use --help for the release runbook."
}
project=${0:A:h:h}

# This lane must not build, mutate Keychain, access a notary profile or submit anything.
# Report all local blockers in one pass rather than hiding a missing identity behind a disk warning.
release_preflight() {
    local fingerprint=${1:-} failures=0 volume available tool identities
    for volume in "$project" "${TMPDIR:-/private/tmp}"; do
        available=$(/bin/df -Pk "$volume" | /usr/bin/awk 'NR == 2 {print $4}') || available=unknown
        if [[ $available == <-> ]] && (( available >= 2 * 1024 * 1024 )); then
            print -r -- "OK: at least 2 GiB free on $volume"
        else
            print -ru2 -- "BLOCKED: need 2 GiB free on $volume (available KiB: $available)."
            failures=1
        fi
    done
    for tool in notarytool stapler; do
        if ! /usr/bin/xcrun --find "$tool" >/dev/null; then print -ru2 -- "BLOCKED: Xcode lacks $tool."; failures=1; fi
    done
    if [[ ! -x /usr/bin/syspolicy_check ]]; then print -u2 'BLOCKED: syspolicy_check is unavailable.'; failures=1; fi
    if [[ $(/usr/sbin/spctl --status) != 'assessments enabled' ]]; then print -u2 'BLOCKED: Gatekeeper assessment is not enabled.'; failures=1; fi
    if ! identities=$(/usr/bin/security find-identity -v -p codesigning); then
        print -u2 'BLOCKED: cannot inspect signing identities.'; failures=1
    elif ! print -r -- "$identities" | /usr/bin/awk -v wanted="$fingerprint" \
        '($2 == wanted || wanted == "") && /"Developer ID Application: / {found=1} END {exit !found}'; then
        print -u2 'BLOCKED: no matching valid Developer ID Application identity.'; failures=1
    else
        print 'OK: a matching Developer ID Application identity is visible.'
    fi
    return $failures
}
if (( $# == 1 )) && [[ $1 == --check ]]; then
    print 'Read-only local preflight. Notary credentials and second-Mac acceptance are not tested.'
    release_preflight
    exit $?
fi
fail() { print -ru2 -- "Release stopped: $*"; exit 1; }
verify_universal() {
    local slices
    slices=$(/usr/bin/lipo -archs "$1") || fail 'Could not inspect executable architectures.'
    [[ " $slices " == *" arm64 "* && " $slices " == *" x86_64 "* ]] ||
        fail "Expected a universal arm64/x86_64 executable; found: $slices"
}
if (( $# == 1 )) && [[ $1 == --help ]]; then
    usage
    print -u2 'See Support/Developer-ID-Release.md. Do not pass passwords or private keys.'
    exit 0
fi
if (( $# != 2 )); then usage; exit 2; fi
identity=${(U)1}
profile=$2
[[ $identity =~ '^[0-9A-F]{40}$' ]] || fail 'Supply the 40-character certificate SHA-1, not a name or ad-hoc identity.'
[[ -n $profile && $profile != -* && $profile != *[[:cntrl:]]* ]] || fail 'Supply a notarytool Keychain profile name.'
dist="$project/dist"

# Neither low disk space nor unavailable signing tools should trigger a build.
release_preflight "$identity" >&2 || fail 'Local release checks did not pass.'

# Build locally rather than signing an arbitrary archive supplied by a caller.
share=$("$project/scripts/build-app.sh" --share | /usr/bin/tee /dev/stderr | /usr/bin/tail -n 1)
[[ -f $share && ${share:A:h:h} == "$dist" && ${share:h:t} == share.* && ${share:t} == Mac-Cleanup-*-universal.zip ]] ||
    fail 'The share builder did not return its expected ZIP.'
work=$(/usr/bin/mktemp -d "$dist/.notarize.XXXXXXXX")
trap '/bin/rm -rf -- "$work"' EXIT
trap 'exit 1' HUP INT TERM
app="$work/input/Mac Cleanup.app"
/usr/bin/ditto -x -k "$share" "$work/input"
/usr/bin/codesign --verify --deep --strict "$app"
verify_universal "$app/Contents/MacOS/XcodeCleanupApp"

# Today's SwiftPM bundle contains only resource files. New nested code needs an
# explicit inside-out signing plan, not blanket recursive signing.
for item in "$app"/**/*(.DN); do
    [[ $item == "$app/Contents/MacOS/XcodeCleanupApp" ]] && continue
    kind=$(/usr/bin/file -b "$item")
    [[ $kind != *Mach-O* ]] || fail "Unexpected nested native code: ${item#"$app/"}"
done
requirement="=anchor apple generic and certificate leaf[field.1.2.840.113635.100.6.1.13] exists and certificate leaf = H\"$identity\" and identifier \"com.codex.xcode-cleanup\""
/usr/bin/codesign --force --options runtime --timestamp --sign "$identity" "$app"
/usr/bin/codesign --verify --strict --all-architectures -R "$requirement" "$app"
/usr/bin/ditto -c -k --sequesterRsrc --keepParent "$app" "$work/submission.zip"

result="$work/submission.json"
submit_rc=0
/usr/bin/xcrun notarytool submit "$work/submission.zip" --keychain-profile "$profile" \
    --wait --no-progress --output-format json >"$result" || submit_rc=$?
notary_status=$(/usr/bin/plutil -extract status raw -o - "$result" 2>/dev/null) || notary_status=unknown
submission_id=$(/usr/bin/plutil -extract id raw -o - "$result" 2>/dev/null) || submission_id=unknown
print -ru2 -- "Apple notary submission: $submission_id ($notary_status)"
(( submit_rc == 0 )) && [[ $notary_status == Accepted && $submission_id != unknown && -n $submission_id ]] ||
    fail 'Apple did not confirm acceptance. No release ZIP was published.'

/usr/bin/xcrun stapler staple "$app"
archive="${share:t:r}-notarized.zip"
/usr/bin/ditto -c -k --sequesterRsrc --keepParent "$app" "$work/$archive"
/usr/bin/ditto -x -k "$work/$archive" "$work/verification"
delivered="$work/verification/Mac Cleanup.app"
verify_universal "$delivered/Contents/MacOS/XcodeCleanupApp"
/usr/bin/codesign --verify --deep --strict --all-architectures "$delivered"
/usr/bin/codesign --verify --strict --all-architectures -R "$requirement" "$delivered"
/usr/bin/xcrun stapler validate "$delivered"
/usr/bin/syspolicy_check distribution "$delivered"
/usr/sbin/spctl --assess --type execute --verbose=2 "$delivered"

# Publish only the archive that was just checked; never repack it afterward.
release_dir=$(/usr/bin/mktemp -d "$dist/notarized.XXXXXXXX")
/bin/mv "$work/$archive" "$release_dir/$archive"
print -r -- "$release_dir/$archive"
