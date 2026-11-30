#!/bin/zsh
set -euo pipefail

SCRIPT_DIR="${0:A:h}"
PROJECT_DIR="${SCRIPT_DIR:h}"
APP_DIR="${PROJECT_DIR}/dist/Mac Cleanup.app"
ICON_SOURCE="${PROJECT_DIR}/Support/AppIcon-1024.png"
SHARE_BUILD=false
if [[ "$#" -eq 1 && "$1" == "--share" ]]; then
    SHARE_BUILD=true
elif [[ "$#" -ne 0 ]]; then
    print -u2 "Usage: $0 [--share]"
    exit 2
fi

PACKAGING_DIR="$(mktemp -d)"
ICONSET_DIR="${PACKAGING_DIR}/AppIcon.iconset"
export CLANG_MODULE_CACHE_PATH="${PROJECT_DIR}/.build/clang-module-cache"
export SWIFTPM_MODULECACHE_OVERRIDE="${PROJECT_DIR}/.build/swiftpm-module-cache"

cleanup_packaging_dir() {
    rm -rf -- "${PACKAGING_DIR}"
}
trap cleanup_packaging_dir EXIT

if [[ "${SHARE_BUILD}" == true ]]; then
    SCRATCH_DIR="${PROJECT_DIR}/.build/share"
    swift build --package-path "${PROJECT_DIR}" -c release --disable-sandbox \
        --scratch-path "${SCRATCH_DIR}" --arch arm64 --arch x86_64 \
        --disable-index-store --manifest-cache local -j 2 -debug-info-format none
    RELEASE_DIR="${SCRATCH_DIR}/release"
    APP_DIR="${PACKAGING_DIR}/Mac Cleanup.app"
    BUILT_ARCHS="$(/usr/bin/lipo -archs "${RELEASE_DIR}/XcodeCleanupApp")"
    if [[ " ${BUILT_ARCHS} " != *" arm64 "* || " ${BUILT_ARCHS} " != *" x86_64 "* ]]; then
        print -u2 "Expected a universal executable; found: ${BUILT_ARCHS}"
        exit 1
    fi
else
    swift build --package-path "${PROJECT_DIR}" -c release --disable-sandbox
    RELEASE_DIR="${PROJECT_DIR}/.build/release"
    rm -rf -- "${APP_DIR}"
fi

CONTENTS_DIR="${APP_DIR}/Contents"
mkdir -p "${CONTENTS_DIR}/MacOS" "${CONTENTS_DIR}/Resources"
cp "${RELEASE_DIR}/XcodeCleanupApp" "${CONTENTS_DIR}/MacOS/XcodeCleanupApp"
cp "${PROJECT_DIR}/Support/Info.plist" "${CONTENTS_DIR}/Info.plist"
cp "${PROJECT_DIR}/Support/ThirdPartyNotices.txt" "${CONTENTS_DIR}/Resources/ThirdPartyNotices.txt"
if [[ -f "${PROJECT_DIR}/LICENSE" ]]; then
    cp "${PROJECT_DIR}/LICENSE" "${CONTENTS_DIR}/Resources/LICENSE"
fi

mkdir -p "${ICONSET_DIR}"
sips -z 16 16 "${ICON_SOURCE}" --out "${ICONSET_DIR}/icon_16x16.png" >/dev/null
sips -z 32 32 "${ICON_SOURCE}" --out "${ICONSET_DIR}/icon_16x16@2x.png" >/dev/null
sips -z 32 32 "${ICON_SOURCE}" --out "${ICONSET_DIR}/icon_32x32.png" >/dev/null
sips -z 64 64 "${ICON_SOURCE}" --out "${ICONSET_DIR}/icon_32x32@2x.png" >/dev/null
sips -z 128 128 "${ICON_SOURCE}" --out "${ICONSET_DIR}/icon_128x128.png" >/dev/null
sips -z 256 256 "${ICON_SOURCE}" --out "${ICONSET_DIR}/icon_128x128@2x.png" >/dev/null
sips -z 256 256 "${ICON_SOURCE}" --out "${ICONSET_DIR}/icon_256x256.png" >/dev/null
sips -z 512 512 "${ICON_SOURCE}" --out "${ICONSET_DIR}/icon_256x256@2x.png" >/dev/null
sips -z 512 512 "${ICON_SOURCE}" --out "${ICONSET_DIR}/icon_512x512.png" >/dev/null
sips -z 1024 1024 "${ICON_SOURCE}" --out "${ICONSET_DIR}/icon_512x512@2x.png" >/dev/null
iconutil -c icns "${ICONSET_DIR}" -o "${CONTENTS_DIR}/Resources/AppIcon.icns"

for resource_bundle in "${RELEASE_DIR}"/*.bundle; do
    if [[ -d "${resource_bundle}" ]]; then
        cp -R "${resource_bundle}" "${CONTENTS_DIR}/Resources/"
    fi
done

codesign --force --deep --sign - "${APP_DIR}"
codesign --verify --deep --strict "${APP_DIR}"
if [[ "${SHARE_BUILD}" == true ]]; then
    VERSION="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "${CONTENTS_DIR}/Info.plist")"
    ZIP_NAME="Mac-Cleanup-${VERSION}-universal.zip"
    /usr/bin/ditto -c -k --keepParent "${APP_DIR}" "${PACKAGING_DIR}/${ZIP_NAME}"
    /usr/bin/ditto -x -k "${PACKAGING_DIR}/${ZIP_NAME}" "${PACKAGING_DIR}/extracted"
    EXTRACTED_APP="${PACKAGING_DIR}/extracted/Mac Cleanup.app"
    codesign --verify --deep --strict "${EXTRACTED_APP}"
    /usr/bin/diff -qr "${APP_DIR}" "${EXTRACTED_APP}"
    mkdir -p "${PROJECT_DIR}/dist"
    SHARE_DIR="$(mktemp -d "${PROJECT_DIR}/dist/share.XXXXXX")"
    mv "${PACKAGING_DIR}/${ZIP_NAME}" "${SHARE_DIR}/${ZIP_NAME}"
    echo "${SHARE_DIR}/${ZIP_NAME}"
else
    echo "${APP_DIR}"
fi
