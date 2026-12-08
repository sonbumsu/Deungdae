#!/bin/bash
# api/openapi.yaml에서 대시보드용 클라이언트 코드(타입 + 요청)를 만들어
# Apps/Dashboard/Packages/DashboardCore/Sources/LighthouseAPI/Generated에 쓴다. (서버와 같은 생성기, D1·D8)
#   ./scripts/generate-dashboard-client.sh          만들기
#   ./scripts/generate-dashboard-client.sh --check  명세와 생성 코드가 어긋나면 실패 (CI)
set -euo pipefail
cd "$(dirname "$0")/.."

SCRATCH="${LIGHTHOUSE_SCRATCH:-$HOME/Library/Caches/Lighthouse}"
PKG=Apps/Dashboard/Packages/DashboardCore
OUT=$PKG/Sources/LighthouseAPI/Generated
if [[ "${1:-}" == "--check" ]]; then DEST="$(mktemp -d)"; else DEST="$OUT"; fi

mkdir -p "$SCRATCH"
BUNDLED="$SCRATCH/openapi.bundled.yaml"
ruby scripts/bundle-spec.rb "$BUNDLED"

# 생성기는 서버 패키지에 들어 있는 것을 그대로 쓴다 (버전을 한 곳에서 관리).
swift run --package-path Server --scratch-path "$SCRATCH/Server" swift-openapi-generator generate \
  "$BUNDLED" --config "$PKG/openapi-generator-config.yaml" --output-directory "$DEST"

if [[ "${1:-}" == "--check" ]]; then
  if ! diff -r "$DEST" "$OUT"; then
    echo "❌ 대시보드 클라이언트 코드가 api/openapi.yaml과 다릅니다. ./scripts/generate-dashboard-client.sh 를 실행해 커밋하세요." >&2
    exit 1
  fi
  echo "✅ 대시보드 클라이언트 코드가 명세와 같아요"
fi
