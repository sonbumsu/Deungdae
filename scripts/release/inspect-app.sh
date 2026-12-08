#!/bin/bash
# 배포 파일(zip 또는 dmg)에서 .app을 꺼내, 서버에 등록할 정보를 JSON으로 출력한다.
#   scripts/release/inspect-app.sh <zip|dmg> <작업 폴더>
# 출력: {"app": "<꺼낸 .app 경로>", "bundleID", "version", "build", "minimumOSVersion", "architectures": [...], "executable"}
# 번들 ID·버전·최소 OS는 Info.plist에서, 지원 칩은 실행 파일(lipo)에서 읽는다. 사람이 따로 적지 않는다.
set -euo pipefail

ASSET="$1"
WORK="$2"
mkdir -p "$WORK"

case "$ASSET" in
  *.zip)
    ditto -x -k "$ASSET" "$WORK/extracted"
    ;;
  *.dmg)
    MOUNT="$(mktemp -d)"
    hdiutil attach -nobrowse -readonly -mountpoint "$MOUNT" "$ASSET" >/dev/null
    APP_NAME="$(find "$MOUNT" -maxdepth 1 -name '*.app' -exec basename {} \; -quit)"
    [[ -n "$APP_NAME" ]] && ditto "$MOUNT/$APP_NAME" "$WORK/extracted/$APP_NAME"
    hdiutil detach "$MOUNT" -quiet
    ;;
  *)
    echo "zip이나 dmg가 아니에요: $ASSET" >&2
    exit 1
    ;;
esac

APP="$(find "$WORK/extracted" -maxdepth 2 -name '*.app' -type d | head -1)"
[[ -n "$APP" ]] || { echo "배포 파일 안에 .app이 없어요: $ASSET" >&2; exit 1; }

PLIST="$APP/Contents/Info.plist"
plist() { /usr/libexec/PlistBuddy -c "Print $1" "$PLIST" 2>/dev/null || true; }
EXECUTABLE="$(plist CFBundleExecutable)"
ARCHS="$(lipo -archs "$APP/Contents/MacOS/$EXECUTABLE")"

APP="$APP" BUNDLE_ID="$(plist CFBundleIdentifier)" VERSION="$(plist CFBundleShortVersionString)" \
BUILD="$(plist CFBundleVersion)" MIN_OS="$(plist LSMinimumSystemVersion)" ARCHS="$ARCHS" EXECUTABLE="$EXECUTABLE" \
python3 - <<'PY'
import json, os, sys
archs = os.environ["ARCHS"].split()
known = [a for a in ("arm64", "x86_64") if a in archs]
info = {
    "app": os.environ["APP"],
    "bundleID": os.environ["BUNDLE_ID"],
    "version": os.environ["VERSION"],
    "build": os.environ["BUILD"] or os.environ["VERSION"],
    "minimumOSVersion": os.environ["MIN_OS"] or "13.0",
    "architectures": known,
    "executable": os.environ["EXECUTABLE"],
}
missing = [k for k in ("bundleID", "version", "executable") if not info[k]]
if missing or not known:
    sys.exit(f"Info.plist나 실행 파일에서 읽지 못한 값: {missing or 'architectures'}")
print(json.dumps(info, ensure_ascii=False))
PY
