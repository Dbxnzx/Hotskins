#!/bin/bash
#
# Build Skins.ipa from this checkout.
#
# The archive is unsigned on purpose: it is signed later by Sideloadly / AltStore /
# Xcode with whichever Apple ID is at hand. hotd0g needs no entitlement of its own,
# so nothing has to be embedded here.
#
#   ./build-ipa.sh              # Release, unsigned
#   SIGN=1 ./build-ipa.sh       # pass Xcode's automatic signing through instead
#
set -euo pipefail

cd "$(dirname "$0")"

PROJECT="Skins.xcodeproj"
SCHEME="Skins"
CONFIG="${CONFIG:-Release}"
DD="build/DD"
OUT="build/Skins.ipa"

SIGN_FLAGS=(CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="")
if [[ "${SIGN:-0}" == "1" ]]; then
  SIGN_FLAGS=(CODE_SIGN_STYLE=Automatic -allowProvisioningUpdates)
fi

echo "==> building ${SCHEME} (${CONFIG}) for device"
xcodebuild \
  -project "$PROJECT" \
  -scheme "$SCHEME" \
  -configuration "$CONFIG" \
  -sdk iphoneos \
  -destination 'generic/platform=iOS' \
  -derivedDataPath "$DD" \
  "${SIGN_FLAGS[@]}" \
  build

APP="${DD}/Build/Products/${CONFIG}-iphoneos/Skins.app"
if [[ ! -d "$APP" ]]; then
  echo "no app at ${APP}" >&2
  exit 1
fi

echo "==> packaging"
STAGE="build/ipa"
rm -rf "$STAGE" "$OUT"
mkdir -p "${STAGE}/Payload"
cp -R "$APP" "${STAGE}/Payload/"

# Debug-only leftovers Xcode 26 puts next to the binary; they are not part of the app
# and confuse every signer.
rm -f "${STAGE}/Payload/Skins.app/__preview.dylib" \
      "${STAGE}/Payload/Skins.app/Skins.debug.dylib"

# Without a signature the IPA is still a valid archive; signers expect this exact shape.
rm -rf "${STAGE}/Payload/Skins.app/_CodeSignature"
rm -f  "${STAGE}/Payload/Skins.app/embedded.mobileprovision"

( cd "$STAGE" && zip -qry "../Skins.ipa" Payload )

echo "==> done"
echo "ipa: $(cd "$(dirname "$OUT")" && pwd)/$(basename "$OUT")"
unzip -l "$OUT" | tail -n +4 | head -n 20
