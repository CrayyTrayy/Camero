#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
device=$(xcrun simctl list devices available -j | python3 -c 'import json,sys; print(next(x["udid"] for group in json.load(sys.stdin)["devices"].values() for x in group if x["name"].startswith("iPhone")))')
xcrun simctl boot "$device"
xcodebuild -quiet -project Camero.xcodeproj -scheme Camero -configuration Release -destination "platform=iOS Simulator,id=$device" -derivedDataPath sim CODE_SIGNING_ALLOWED=NO build
xcrun simctl bootstatus "$device" -b
xcrun simctl install "$device" sim/Build/Products/Release-iphonesimulator/Camero.app
xcrun simctl launch "$device" ua.camero.studio.phone
sleep 6
xcrun simctl io "$device" screenshot iPhone.png
for mode in wide settings tune wide-tune; do
  args=()
  case $mode in
    wide) args=(-wide);;
    settings) args=(-settings);;
    tune) args=(-tune);;
    wide-tune) args=(-wide -tune);;
  esac
  xcrun simctl launch --terminate-running-process "$device" ua.camero.studio.phone "${args[@]}"
  sleep 4
  xcrun simctl io "$device" screenshot "iPhone-$mode.png"
done
for img in iPhone-wide*.png; do sips -r 270 "$img"; done
for img in iPhone*.png; do sips -Z 840 "$img" --out "small-$img"; done

