#!/bin/bash
set -euo pipefail

DEVICE_ID="00008130-000A2C400A90013A"
SCHEME="Ridecast"
PROJECT="Ridecast.xcodeproj"

echo "==> Generating Xcode project..."
xcodegen generate

echo "==> Building for device..."
xcodebuild \
  -project "$PROJECT" \
  -scheme "$SCHEME" \
  -destination "id=$DEVICE_ID" \
  -allowProvisioningUpdates \
  build

echo "==> Installing on iPhone..."
xcrun devicectl device install app \
  --device "$DEVICE_ID" \
  "$(find ~/Library/Developer/Xcode/DerivedData/Ridecast-*/Build/Products/Debug-iphoneos -name Ridecast.app -type d | head -1)"

echo ""
echo "✅ Done — Ridecast installed on your iPhone. Tap the icon to launch."
