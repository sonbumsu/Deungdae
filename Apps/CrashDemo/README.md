# 등대 데모 (CrashDemo)

일부러 크래시·멈춤을 내서 **앱 → MetricKit → SDK → 서버(심볼 처리·묶기) → 대시보드** 흐름을 보여 주는 맥 앱.
번들 ID `com.sonbumsu.lighthouse.crashdemo`, 실서버에 "등대 데모"로 등록돼 있어요.

| 버튼 | 크래시가 나는 함수 (대시보드 묶음 제목) |
|---|---|
| 장바구니 범위 밖 접근 | `CartViewModel.removeItem(at:)` |
| 설정 파일 강제 언래핑 | `SettingsLoader.loadTheme()` |
| 메인 스레드 5초 멈춤 | `ImageImporter.importLibrary()` (멈춤) |

## 순서

```bash
Apps/CrashDemo/build.sh                                   # → ~/Library/Caches/Lighthouse/crash-demo/CrashDemo-1.0.0.zip
C=~/Library/Caches/Lighthouse/crash-demo
scripts/release/inspect-app.sh $C/CrashDemo-1.0.0.zip $C/inspect > $C/info.json
LIGHTHOUSE_SERVER=https://deungdae-server-latest.onrender.com LIGHTHOUSE_ADMIN_TOKEN=… \
  scripts/release/upload-symbols.sh $C/info.json          # 함수 목록 올리기 (빌드할 때마다)
ditto "$C/등대 데모.app" "/Applications/등대 데모.app"
open "/Applications/등대 데모.app"                          # 버튼 누르기 (또는 --args --crash cart|theme|hang)
open "/Applications/등대 데모.app"                          # 다시 켜면 크래시 리포트를 읽어 서버로 보냄
```

- 다시 빌드하면 실행 파일 UUID가 바뀌므로 함수 목록을 다시 올려야 이름이 붙어요.
- 크래시는 다시 켤 때 SDK가 macOS 크래시 리포트(.ips)를 읽어 보내요 (D3). 보통 몇 초 안에 대시보드에 나와요.
- 화면 아래 "macOS가 넘겨 준 진단"은 MetricKit이 넘겨 준 개수예요 (멈춤 확인용). macOS에서는 크래시 진단이 잘 오지 않아서 크래시는 리포트로 받아요.
