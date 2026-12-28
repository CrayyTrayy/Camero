#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
xcodegen generate
xcodebuild -project Camero.xcodeproj -scheme Camero -configuration Release -destination 'generic/platform=iOS' -derivedDataPath build CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" clean build
app=build/Build/Products/Release-iphoneos/Camero.app
test -f "$app/Camero"
plutil -lint "$app/Info.plist"
xcrun lipo "$app/Camero" -verify_arch arm64
for key in NSMicrophoneUsageDescription NSCameraUsageDescription NSLocalNetworkUsageDescription CFBundleExecutable CFBundleIdentifier MinimumOSVersion; do
  plutil -extract "$key" raw "$app/Info.plist"
done
stage=$(mktemp -d)
mkdir "$stage/Payload"
ditto "$app" "$stage/Payload/Camero.app"
dest="$PWD/Camero-unsigned.ipa"
(cd "$stage" && ditto -c -k --keepParent Payload "$dest")
unzip -t "$dest"
