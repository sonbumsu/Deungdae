#!/bin/bash
# 서버 테스트. PostgreSQL이 필요하다:
#   docker compose -f Server/compose.yaml up -d
#   ./scripts/test-server.sh
set -euo pipefail
cd "$(dirname "$0")/.."

SCRATCH="${LIGHTHOUSE_SCRATCH:-$HOME/Library/Caches/Lighthouse}"

if ! nc -z localhost 5432 2>/dev/null && [[ -z "${TEST_DATABASE_URL:-}" ]]; then
  echo "❌ PostgreSQL이 꺼져 있어요. docker compose -f Server/compose.yaml up -d" >&2
  exit 1
fi

echo "▶ 생성 코드가 명세와 같은지"
./scripts/generate-server.sh --check

echo "▶ 서버 테스트"
swift test --package-path Server --scratch-path "$SCRATCH/Server"

echo "✅ 서버 테스트 통과"
