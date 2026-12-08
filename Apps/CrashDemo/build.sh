#!/bin/bash
# 등대 데모 앱을 만든다: swiftc -O (다른 앱들과 같은 방식, dSYM 없음) → .app → zip
#   Apps/CrashDemo/build.sh            결과: ~/Library/Caches/Lighthouse/crash-demo/CrashDemo-<버전>.zip
#   VERSION=1.0.1 BUILD=2 Apps/CrashDemo/build.sh
set -euo pipefail
cd "$(dirname "$0")"

VERSION="${VERSION:-1.0.0}"
BUILD="${BUILD:-1}"
OUT="${LIGHTHOUSE_SCRATCH:-$HOME/Library/Caches/Lighthouse}/crash-demo"
APP="$OUT/등대 데모.app"
SDK=../../Packages/LighthouseSDK/Sources/LighthouseSDK

# iCloud 폴더에서 바로 컴파일하면 "modified during the build"가 날 수 있어 복사해서 빌드
rm -rf "$OUT/src" "$APP"
mkdir -p "$OUT/src/app" "$OUT/src/sdk" "$APP/Contents/MacOS"
cp Sources/*.swift "$OUT/src/app/"
cp "$SDK"/*.swift "$OUT/src/sdk/"

swiftc -O -swift-version 6 -parse-as-library -target "$(uname -m)-apple-macos14.0" \
  "$OUT/src/app/"*.swift "$OUT/src/sdk/"*.swift -o "$APP/Contents/MacOS/CrashDemo"

sed -e "s/VERSION/$VERSION/" -e "s/<string>BUILD</<string>$BUILD</" Info.plist > "$APP/Contents/Info.plist"
codesign --force --sign - "$APP"

ZIP="$OUT/CrashDemo-$VERSION.zip"
rm -f "$ZIP"
ditto -c -k --keepParent "$APP" "$ZIP"
echo "$ZIP"
