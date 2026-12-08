#!/bin/bash
# 새 릴리스를 등대 서버에 등록한다 (POST /v1/apps/{bundleID}/releases).
#   LIGHTHOUSE_SERVER=https://... LIGHTHOUSE_ADMIN_TOKEN=... \
#     scripts/release/register-release.sh <inspect-app.sh 출력 JSON 파일> <내려받기 주소> <배포 파일> [릴리스 노트 파일]
# 같은 버전이 이미 있으면(409) 성공으로 본다 (워크플로를 다시 돌려도 되게).
# Render 무료 서버는 잠들어 있으면 깨어나는 데 수십 초 걸려서 여러 번 시도한다.
set -euo pipefail

INFO="$1"
DOWNLOAD_URL="$2"
ASSET="$3"
NOTES_FILE="${4:-}"
: "${LIGHTHOUSE_SERVER:?LIGHTHOUSE_SERVER가 필요해요}"
: "${LIGHTHOUSE_ADMIN_TOKEN:?LIGHTHOUSE_ADMIN_TOKEN이 필요해요}"

SHA256="$(shasum -a 256 "$ASSET" | awk '{print $1}')"
BODY="$(mktemp)"
INFO="$INFO" DOWNLOAD_URL="$DOWNLOAD_URL" SHA256="$SHA256" NOTES_FILE="$NOTES_FILE" python3 - > "$BODY" <<'PY'
import datetime, json, os
info = json.load(open(os.environ["INFO"]))
release = {
    "version": info["version"],
    "build": info["build"],
    "publishedAt": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
    "minimumOSVersion": info["minimumOSVersion"],
    "architectures": info["architectures"],
    "downloadURL": os.environ["DOWNLOAD_URL"],
    "sha256": os.environ["SHA256"],
}
notes_file = os.environ.get("NOTES_FILE")
if notes_file and os.path.exists(notes_file):
    notes = open(notes_file).read().strip()
    if notes:
        release["notes"] = notes
print(json.dumps(release, ensure_ascii=False))
PY
BUNDLE_ID="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["bundleID"])' "$INFO")"
URL="${LIGHTHOUSE_SERVER%/}/v1/apps/$BUNDLE_ID/releases"

echo "등록: $BUNDLE_ID $(python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print(d["version"], d["architectures"], "macOS", d["minimumOSVersion"]+"+")' "$BODY")"
for attempt in 1 2 3 4 5; do
  RESPONSE="$(mktemp)"
  STATUS="$(curl -sS -m 90 -o "$RESPONSE" -w '%{http_code}' -X POST "$URL" \
    -H "Authorization: Bearer $LIGHTHOUSE_ADMIN_TOKEN" -H 'Content-Type: application/json' \
    --data-binary @"$BODY" || echo 000)"
  case "$STATUS" in
    201) echo "✅ 서버에 등록했어요"; exit 0 ;;
    409) echo "✅ 이미 등록된 버전이에요"; exit 0 ;;
    000|502|503|504) echo "서버가 아직 깨어나는 중 ($STATUS). 다시 시도해요 ($attempt/5)"; sleep 20 ;;
    *) echo "❌ 등록 실패 ($STATUS): $(cat "$RESPONSE")" >&2; exit 1 ;;
  esac
done
echo "❌ 서버에 연결하지 못했어요" >&2
exit 1
