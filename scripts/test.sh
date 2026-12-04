#!/bin/bash
# SDK 테스트와 SDK 단독 빌드 검사를 실행한다.
#   ./scripts/test.sh
# iCloud Drive 안의 저장소라서, SwiftPM 빌드 산출물은 캐시 폴더에 둔다 (동기화·충돌 방지).
set -euo pipefail
cd "$(dirname "$0")/.."

SCRATCH="${LIGHTHOUSE_SCRATCH:-$HOME/Library/Caches/Lighthouse}"

echo "▶ API 명세 검사"
ruby scripts/check-spec.rb

echo "▶ SDK 테스트"
swift test --package-path Packages/LighthouseSDK --scratch-path "$SCRATCH/LighthouseSDK"

# D2: 기존 앱들은 swiftc에 소스를 직접 넘겨 빌드하므로, SDK 폴더만으로 빌드되는지 확인한다.
echo "▶ SDK를 swiftc로 단독 빌드 (macOS 13, 유니버설)"
mkdir -p "$SCRATCH/swiftc"
for ARCH in arm64 x86_64; do
  swiftc -parse-as-library -swift-version 6 -target "$ARCH-apple-macos13.0" \
    -emit-library -module-name LighthouseSDK \
    Packages/LighthouseSDK/Sources/LighthouseSDK/*.swift \
    -o "$SCRATCH/swiftc/libLighthouseSDK-$ARCH.dylib"
done

echo "▶ SDK를 iOS용으로 빌드 (iOS 16)"
(cd Packages/LighthouseSDK && xcodebuild build -quiet -scheme LighthouseSDK \
  -destination 'generic/platform=iOS' -derivedDataPath "$SCRATCH/DerivedData")

echo "✅ 모두 통과"
