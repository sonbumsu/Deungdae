#!/bin/bash
# iOS 대시보드: DashboardCore 테스트(맥에서 swift test) + 앱·위젯 시뮬레이터 빌드.
# iCloud 폴더에서 빌드하면 "modified during the build"가 나므로 캐시 폴더에 복사해서 돌린다.
#   ./scripts/test-dashboard.sh
set -euo pipefail
cd "$(dirname "$0")/.."

SCRATCH="${LIGHTHOUSE_SCRATCH:-$HOME/Library/Caches/Lighthouse}"
SRC="$SCRATCH/dashboard-src"
mkdir -p "$SRC"
rsync -a --delete --exclude .build --exclude '*.xcodeproj' Apps/Dashboard/ "$SRC/"

echo "▶ DashboardCore 테스트"
swift test --package-path "$SRC/Packages/DashboardCore" --scratch-path "$SCRATCH/dashboard-core"

echo "▶ 앱·위젯 빌드 (iOS 시뮬레이터)"
command -v xcodegen >/dev/null || { echo "xcodegen이 필요해요: brew install xcodegen" >&2; exit 1; }
(cd "$SRC" && xcodegen generate --quiet)
xcodebuild -project "$SRC/Dashboard.xcodeproj" -scheme Dashboard \
  -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath "$SCRATCH/dashboard-dd" -clonedSourcePackagesDirPath "$SCRATCH/dashboard-spm" \
  -quiet build
echo "✅ 대시보드 테스트·빌드 통과"
