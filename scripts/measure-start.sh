#!/bin/bash
# Lighthouse.start(_:)가 메인 스레드에서 쓰는 시간을 잰다 (실제 앱처럼 Info.plist를 먼저 읽어 둔 상태).
#   ./scripts/measure-start.sh [횟수=20]
# 전송·MetricKit 등록은 백그라운드에서 하므로 여기에 들어가지 않는다.
set -euo pipefail
cd "$(dirname "$0")/.."

RUNS="${1:-20}"
OUT="${LIGHTHOUSE_SCRATCH:-$HOME/Library/Caches/Lighthouse}/measure-start"
mkdir -p "$OUT"

cat > "$OUT/main.swift" <<'SWIFT'
import Foundation
import LighthouseSDK
// AppKit·UIKit은 앱 코드보다 먼저 Info.plist를 읽는다. 같은 상태에서 잰다.
_ = Bundle.main.infoDictionary
_ = ProcessInfo.processInfo.operatingSystemVersion
let t0 = DispatchTime.now().uptimeNanoseconds
try Lighthouse.start(.init(endpoint: URL(string: "http://127.0.0.1:9")!, ingestKey: "lh_measure"))
print(Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e6)
SWIFT

swiftc -O -parse-as-library -swift-version 6 -emit-library -emit-module -module-name LighthouseSDK \
  Packages/LighthouseSDK/Sources/LighthouseSDK/*.swift -o "$OUT/libLighthouseSDK.dylib" -emit-module-path "$OUT/LighthouseSDK.swiftmodule"
swiftc -O -I "$OUT" -L "$OUT" -lLighthouseSDK "$OUT/main.swift" -o "$OUT/measure"

for _ in $(seq 1 "$RUNS"); do DYLD_LIBRARY_PATH="$OUT" "$OUT/measure"; done | sort -n |
  awk '{a[NR]=$1} END {printf "Lighthouse.start 메인 스레드 시간: 최소 %.3f ms · 중앙값 %.3f ms · 최대 %.3f ms (%d회)\n", a[1], a[int((NR+1)/2)], a[NR], NR}'
