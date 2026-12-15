#!/usr/bin/env bash
# ==============================================================================
# Auracut iOS .IPA Automated Build & Export Script
# ==============================================================================
# Usage:
#   Signed build (requires Apple Developer Team ID):
#     DEVELOPMENT_TEAM="YOUR_TEAM_ID" EXPORT_METHOD="ad-hoc" ./Scripts/build_ipa.sh
#
#   Unsigned sideloadable .ipa (AltStore / Sideloadly / TrollStore / CI):
#     ./Scripts/build_ipa.sh --unsigned
#
# Environment Variables:
#   SCHEME            (default: Auracut)
#   CONFIGURATION     (default: Release)
#   BUNDLE_ID         (default: com.auracut.studio)
#   DEVELOPMENT_TEAM  (optional for --unsigned, required for signed export)
#   EXPORT_METHOD     (ad-hoc | development | app-store-connect | enterprise)
# ==============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
PROJECT_PATH="${ROOT_DIR}/Auracut.xcodeproj"
SCHEME="${SCHEME:-Auracut}"
CONFIGURATION="${CONFIGURATION:-Release}"
BUNDLE_ID="${BUNDLE_ID:-com.auracut.studio}"
EXPORT_METHOD="${EXPORT_METHOD:-ad-hoc}"
DEVELOPMENT_TEAM="${DEVELOPMENT_TEAM:-}"

BUILD_DIR="${ROOT_DIR}/build"
ARCHIVE_PATH="${BUILD_DIR}/${SCHEME}.xcarchive"
EXPORT_DIR="${BUILD_DIR}/ipa"
EXPORT_OPTIONS_TEMPLATE="${SCRIPT_DIR}/ExportOptions.plist"
RESOLVED_EXPORT_OPTIONS="${BUILD_DIR}/ExportOptions.resolved.plist"

UNSIGNED_MODE=false
for arg in "$@"; do
  case "$arg" in
    --unsigned) UNSIGNED_MODE=true ;;
    *)
      echo "Unknown argument: $arg"
      exit 1
      ;;
  esac
done

echo "==> [Auracut] Cleaning previous build artifacts..."
rm -rf "${BUILD_DIR}"
mkdir -p "${BUILD_DIR}" "${EXPORT_DIR}"

if [[ "${UNSIGNED_MODE}" == "true" ]]; then
  echo "==> [Auracut] Building unsigned Release .app for arm64 iOS..."
  xcodebuild \
    -project "${PROJECT_PATH}" \
    -scheme "${SCHEME}" \
    -configuration "${CONFIGURATION}" \
    -sdk iphoneos \
    -destination "generic/platform=iOS" \
    -derivedDataPath "${BUILD_DIR}/DerivedData" \
    PRODUCT_BUNDLE_IDENTIFIER="${BUNDLE_ID}" \
    CODE_SIGN_IDENTITY="" \
    CODE_SIGNING_REQUIRED=NO \
    CODE_SIGNING_ALLOWED=NO \
    clean build

  APP_PATH="${BUILD_DIR}/DerivedData/Build/Products/${CONFIGURATION}-iphoneos/${SCHEME}.app"
  if [[ ! -d "${APP_PATH}" ]]; then
    echo "ERROR: Built .app bundle not found at ${APP_PATH}"
    exit 1
  fi

  echo "==> [Auracut] Packaging unsigned Payload into ${EXPORT_DIR}/${SCHEME}-unsigned.ipa..."
  mkdir -p "${BUILD_DIR}/Payload"
  cp -R "${APP_PATH}" "${BUILD_DIR}/Payload/"
  (cd "${BUILD_DIR}" && zip -qry "${EXPORT_DIR}/${SCHEME}-unsigned.ipa" Payload)
  rm -rf "${BUILD_DIR}/Payload"

  echo "==> SUCCESS: Unsigned IPA exported to:"
  echo "    ${EXPORT_DIR}/${SCHEME}-unsigned.ipa"
  exit 0
fi

# Signed Archive + Export Flow
if [[ -z "${DEVELOPMENT_TEAM}" ]]; then
  echo "ERROR: DEVELOPMENT_TEAM is not set."
  echo "Run with: DEVELOPMENT_TEAM=YOUR_TEAM_ID ./Scripts/build_ipa.sh"
  echo "Or build an unsigned sideloadable package with: ./Scripts/build_ipa.sh --unsigned"
  exit 1
fi

echo "==> [Auracut] Archiving ${SCHEME} (${CONFIGURATION}) for iOS..."
xcodebuild \
  -project "${PROJECT_PATH}" \
  -scheme "${SCHEME}" \
  -configuration "${CONFIGURATION}" \
  -sdk iphoneos \
  -destination "generic/platform=iOS" \
  -archivePath "${ARCHIVE_PATH}" \
  DEVELOPMENT_TEAM="${DEVELOPMENT_TEAM}" \
  PRODUCT_BUNDLE_IDENTIFIER="${BUNDLE_ID}" \
  -allowProvisioningUpdates \
  clean archive

echo "==> [Auracut] Generating ExportOptions.plist (method=${EXPORT_METHOD}, team=${DEVELOPMENT_TEAM})..."
cp "${EXPORT_OPTIONS_TEMPLATE}" "${RESOLVED_EXPORT_OPTIONS}"
/usr/libexec/PlistBuddy -c "Set :method ${EXPORT_METHOD}" "${RESOLVED_EXPORT_OPTIONS}"
/usr/libexec/PlistBuddy -c "Add :teamID string ${DEVELOPMENT_TEAM}" "${RESOLVED_EXPORT_OPTIONS}" 2>/dev/null \
  || /usr/libexec/PlistBuddy -c "Set :teamID ${DEVELOPMENT_TEAM}" "${RESOLVED_EXPORT_OPTIONS}"

echo "==> [Auracut] Exporting signed .ipa package..."
xcodebuild \
  -exportArchive \
  -archivePath "${ARCHIVE_PATH}" \
  -exportPath "${EXPORT_DIR}" \
  -exportOptionsPlist "${RESOLVED_EXPORT_OPTIONS}" \
  -allowProvisioningUpdates

IPA_FILE="$(find "${EXPORT_DIR}" -maxdepth 1 -name "*.ipa" | head -n 1)"
if [[ -z "${IPA_FILE}" ]]; then
  echo "ERROR: Export finished but no .ipa file was found in ${EXPORT_DIR}"
  exit 1
fi

echo "==> SUCCESS: Signed IPA ready to install:"
echo "    ${IPA_FILE}"
