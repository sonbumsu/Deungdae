#!/bin/bash
# api/openapi.yaml에서 서버 코드(타입 + 라우팅)를 만들어 Server/Sources/App/Generated에 쓴다.
#   ./scripts/generate-server.sh          만들기
#   ./scripts/generate-server.sh --check  명세와 생성 코드가 어긋나면 실패 (CI)
set -euo pipefail
cd "$(dirname "$0")/.."

SCRATCH="${LIGHTHOUSE_SCRATCH:-$HOME/Library/Caches/Lighthouse}"
OUT=Server/Sources/App/Generated
if [[ "${1:-}" == "--check" ]]; then
  DEST="$(mktemp -d)"
else
  DEST="$OUT"
fi

# 생성기는 외부 파일 $ref를 읽지 못하므로, 예시 파일을 펼친 명세를 넘긴다.
mkdir -p "$SCRATCH"
BUNDLED="$SCRATCH/openapi.bundled.yaml"
ruby scripts/bundle-spec.rb "$BUNDLED"

swift run --package-path Server --scratch-path "$SCRATCH/Server" swift-openapi-generator generate \
  "$BUNDLED" \
  --config Server/openapi-generator-config.yaml \
  --output-directory "$DEST"

if [[ "${1:-}" == "--check" ]]; then
  if ! diff -r "$DEST" "$OUT"; then
    echo "❌ 생성 코드가 api/openapi.yaml과 다릅니다. ./scripts/generate-server.sh 를 실행해 커밋하세요." >&2
    exit 1
  fi
  echo "✅ 생성 코드가 명세와 같아요"
fi
