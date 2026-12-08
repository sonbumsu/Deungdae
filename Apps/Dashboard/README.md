# 등대 대시보드 (iOS)

등대 서버의 앱 목록 · 사용 통계 차트 · 크래시 묶음을 보는 iPhone/iPad 앱과 홈 화면 위젯.

| 화면 | 내용 |
|---|---|
| 앱 목록 | 최근 24시간 크래시가 많은 순. 최신 버전, 30일 활성 설치 |
| 앱 상세 | 7/30/90일: 활성 설치·크래시 없는 설치 비율, 하루 활성 설치 차트, 버전·macOS·칩 분포, 크래시 묶음(열림/해결됨/전체) |
| 크래시 상세 | 호출 스택(앱 코드 강조), 횟수·버전, 최근 보고 |
| 설정 | 서버 주소, 관리자 토큰(키체인) |
| 위젯 | 최근 24시간 크래시 합계와 앱별 수 (작은·중간·잠금 화면) |

서버에 닿지 못하면 마지막으로 받은 내용을 보여 줘요 (SwiftData 캐시, docs/ARCHITECTURE.md D12).

## 빌드

```bash
brew install xcodegen
cd Apps/Dashboard && xcodegen generate && open Dashboard.xcodeproj
```

- `Dashboard.xcodeproj`는 `project.yml`에서 만들므로 커밋하지 않아요.
- 팀 없이 시뮬레이터에서 돌아요. 실기기에 올리려면 `project.yml`의 `DEVELOPMENT_TEAM`을 넣고 `CODE_SIGN_STYLE: Automatic`으로 바꾸세요.
- 테스트와 CI용 빌드: `./scripts/test-dashboard.sh` (저장소 맨 위에서)

## 구조

```
Apps/Dashboard/
├── project.yml                     xcodegen 설정 (앱 + 위젯)
├── Dashboard/                      SwiftUI 화면
├── Widget/                         WidgetKit
└── Packages/DashboardCore/
    ├── Sources/LighthouseAPI/      api/openapi.yaml에서 만든 클라이언트 (생성 코드, 손대지 않기)
    ├── Sources/DashboardCore/      모델 · 서버 통신 · SwiftData 캐시 · 화면 상태
    └── Tests/DashboardCoreTests/   Swift Testing
```
