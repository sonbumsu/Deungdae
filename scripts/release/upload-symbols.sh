#!/bin/bash
# 앱 실행 파일의 함수 목록을 아키텍처마다 뽑아 등대 서버에 올린다 (POST /v1/apps/{bundleID}/symbols).
#   LIGHTHOUSE_SERVER=https://... LIGHTHOUSE_ADMIN_TOKEN=... \
#     scripts/release/upload-symbols.sh <inspect-app.sh 출력 JSON 파일> [--dry-run]
# --dry-run: 뽑기만 하고 올리지 않는다 (개수와 크기만 출력).
#
# 서버는 크래시 콜스택의 binaryUUID로 실행 파일을 찾고, offsetIntoBinaryTextSegment 이하에서
# 가장 가까운 함수 이름을 붙인다. 그래서 여기서는 함수 시작 주소를 __TEXT 세그먼트 기준 거리로 바꿔 올린다.
# 이 앱들은 dSYM 없이 빌드하지만 실행 파일에 함수 심볼(nm의 t/T)이 남아 있다.
set -euo pipefail

INFO="$1"
DRY_RUN="${2:-}"
if [[ "$DRY_RUN" != "--dry-run" ]]; then
  : "${LIGHTHOUSE_SERVER:?LIGHTHOUSE_SERVER가 필요해요}"
  : "${LIGHTHOUSE_ADMIN_TOKEN:?LIGHTHOUSE_ADMIN_TOKEN이 필요해요}"
fi

field() { python3 -c 'import json,sys; v=json.load(open(sys.argv[1]))[sys.argv[2]]; print(" ".join(v) if isinstance(v, list) else v)' "$INFO" "$1"; }
APP="$(field app)"
BUNDLE_ID="$(field bundleID)"
EXE="$APP/Contents/MacOS/$(field executable)"
WORK="$(mktemp -d)"

for ARCH in $(field architectures); do
  UUID="$(dwarfdump --uuid -arch "$ARCH" "$EXE" | awk '{print $2; exit}')"
  TEXT_VMADDR="$(otool -arch "$ARCH" -l "$EXE" | awk '/segname __TEXT$/ {found=1} found && /vmaddr/ {print $2; exit}')"
  # 함수(텍스트) 심볼만, 주소순. 이름은 사람이 읽는 꼴로 (swift demangle --simplified)
  nm -n --defined-only -arch "$ARCH" "$EXE" | awk '$2 ~ /^[tT]$/ {print $1}' > "$WORK/addr-$ARCH"
  nm -n --defined-only -arch "$ARCH" "$EXE" | awk '$2 ~ /^[tT]$/ {print $3}' | xcrun swift-demangle --simplified > "$WORK/name-$ARCH"

  ARCH="$ARCH" UUID="$UUID" TEXT_VMADDR="$TEXT_VMADDR" INFO="$INFO" WORK="$WORK" python3 - > "$WORK/symbols-$ARCH.json" <<'PY'
import json, os
info = json.load(open(os.environ["INFO"]))
arch, work = os.environ["ARCH"], os.environ["WORK"]
base = int(os.environ["TEXT_VMADDR"], 16)
addrs = open(f"{work}/addr-{arch}").read().split()
names = open(f"{work}/name-{arch}").read().splitlines()
assert len(addrs) == len(names), "nm 주소와 이름 개수가 달라요"
symbols = []
for addr, name in zip(addrs, names):
    offset = int(addr, 16) - base
    if offset >= 0 and name:
        symbols.append({"offset": offset, "name": name})
print(json.dumps({
    "binaryUUID": os.environ["UUID"],
    "binaryName": info["executable"],
    "architecture": arch,
    "version": info["version"],
    "build": info["build"],
    "symbols": symbols,
}, ensure_ascii=False))
PY
  COUNT="$(python3 -c 'import json,sys; print(len(json.load(open(sys.argv[1]))["symbols"]))' "$WORK/symbols-$ARCH.json")"
  SIZE="$(wc -c < "$WORK/symbols-$ARCH.json" | tr -d ' ')"
  echo "심볼 $ARCH: $UUID, 함수 ${COUNT}개, ${SIZE}바이트"

  [[ "$DRY_RUN" == "--dry-run" ]] && continue
  for attempt in 1 2 3 4 5; do
    STATUS="$(curl -sS -m 120 -o "$WORK/response" -w '%{http_code}' -X POST \
      "${LIGHTHOUSE_SERVER%/}/v1/apps/$BUNDLE_ID/symbols" \
      -H "Authorization: Bearer $LIGHTHOUSE_ADMIN_TOKEN" -H 'Content-Type: application/json' \
      --data-binary @"$WORK/symbols-$ARCH.json" || echo 000)"
    case "$STATUS" in
      204) echo "✅ $ARCH 심볼을 올렸어요"; break ;;
      000|502|503|504) echo "서버가 아직 깨어나는 중 ($STATUS). 다시 시도해요 ($attempt/5)"; sleep 20 ;;
      *) echo "❌ 심볼 올리기 실패 ($STATUS): $(cat "$WORK/response")" >&2; exit 1 ;;
    esac
    [[ $attempt == 5 ]] && { echo "❌ 서버에 연결하지 못했어요" >&2; exit 1; }
  done
done
