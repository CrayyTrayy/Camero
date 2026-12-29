#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
sdk="${ANDROID_HOME:-$ANDROID_SDK_ROOT}"
tools="$sdk/build-tools/35.0.0"
jar="$sdk/platforms/android-35/android.jar"
mkdir -p build/res/drawable-nodpi build/classes build/dex
cp ../iOS/Camero/Assets.xcassets/AppIcon.appiconset/Camero.png build/res/drawable-nodpi/camero.png
cp -R res/. build/res/
"$tools/aapt2" compile --dir build/res -o build/res.zip
"$tools/aapt2" link -I "$jar" --manifest AndroidManifest.xml -o build/base.apk build/res.zip
javac -encoding UTF-8 -source 8 -target 8 -classpath "$jar:$tools/core-lambda-stubs.jar" -d build/classes *.java
"$tools/d8" --release --lib "$jar" --min-api 29 --output build/dex build/classes/ua/camero/studio/*.class
(cd build/dex && zip -q -0 ../base.apk classes.dex)
"$tools/zipalign" -f 4 build/base.apk build/unsigned.apk
"$tools/aapt" dump badging build/unsigned.apk > build/info.txt
head -n 18 build/info.txt