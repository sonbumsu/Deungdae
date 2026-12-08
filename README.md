<p align="center">
  <img src="docs/images/logo.png" width="320" alt="등대 로고: 초록 빛을 비추는 등대와 경고·차트 아이콘">
</p>

# 등대 (Lighthouse)

내가 만든 맥 앱들의 **새 버전 알림 · 크래시 수집 · 익명 사용 통계**를 직접 운영하는 플랫폼이에요.
앱에 넣는 SDK, 서버, iOS 대시보드, 릴리스 자동화까지 Swift로 만들었어요.

<p>
  <img src="docs/images/dashboard-apps.png" width="260" alt="대시보드 앱 목록: 앱 6개와 최근 24시간 크래시 수">
  <img src="docs/images/dashboard-app-detail.png" width="260" alt="앱 상세 (다크 모드): 활성 설치, 크래시 없는 설치 비율, 하루 활성 설치 차트, 버전·macOS 분포">
  <img src="docs/images/dashboard-crash-detail.png" width="260" alt="크래시 상세: 데모 앱의 CartViewModel.removeItem(at:) 크래시, 함수 이름이 붙은 호출 스택">
</p>

## 왜 만들었나

macOS 앱 6개(노티펫, 맥코디언, 베일, 잇다, 패드맥, 트랙패드의 달인)를 만들어 GitHub로 배포하면서 세 가지가 불편했어요.

- **사용자는 새 버전이 나와도 몰라요.** GitHub에 직접 들어가 봐야 해요.
- **앱이 죽어도 개발자는 몰라요.** 사용자가 알려 주지 않으면 끝이에요.
- **어떤 macOS 버전·칩에서 쓰이는지 몰라요.** 무엇을 지원해야 할지 정할 근거가 없어요.

이미 있는 서비스(Firebase Crashlytics, Sentry 등)를 쓸 수도 있었지만, 앱이 Xcode 프로젝트 없이 `swiftc`로 빌드되고 의존성을 넣기 어려워서, 필요한 만큼만 직접 만들었어요.

## 구조

```mermaid
flowchart LR
    subgraph Apps["맥 앱 6개"]
        SDK["LighthouseSDK<br/>실행 기록 · 크래시 · 새 버전 확인"]
    end
    subgraph Server["서버 (Render + Neon)"]
        API["Vapor<br/>수집 · 크래시 묶기 · 릴리스"]
        DB[("PostgreSQL")]
        API --- DB
    end
    subgraph CI["GitHub Actions"]
        REL["태그 push → 빌드 → GitHub 릴리스<br/>→ 심볼 업로드 → 서버 등록"]
    end
    Dash["iOS 대시보드<br/>차트 · 크래시 묶음 · 위젯"]

    SDK -- "수집용 키" --> API
    REL -- "관리자 토큰" --> API
    Dash -- "관리자 토큰" --> API
    Spec["api/openapi.yaml<br/>(계약)"] -. 코드 생성 .-> API
    Spec -. 코드 생성 .-> Dash
    Spec -. 예시로 테스트 .-> SDK
```

| 부분 | 하는 일 |
|---|---|
| [**SDK**](Packages/LighthouseSDK) | 앱이 켜질 때 `Lighthouse.start(...)` 한 줄. 실행 기록을 모아 보내고, 지난 실행의 크래시·멈춤을 보내고, 새 버전이 있는지 알려 줘요. 오프라인이어도 디스크에 두었다가 다음에 보내요. |
| [**서버**](Server) | 수집 API, 앱별 사용 요약(버전·OS·칩 분포, 크래시 없는 설치 비율), 릴리스 관리. 크래시가 오면 올려 둔 함수 목록으로 이름을 붙이고 같은 크래시끼리 묶어요. |
| [**릴리스 자동화**](docs/RELEASE.md) | 앱 저장소에 `v0.2.0` 태그를 push하면 재사용 워크플로가 빌드 → GitHub 릴리스 → 심볼 업로드 → 서버에 새 버전 등록까지 해요. 그러면 SDK가 사용자에게 업데이트를 알려요. |
| [**iOS 대시보드**](Apps/Dashboard) | 앱 목록 → 사용 통계 차트 → 크래시 묶음 → 호출 스택. 오프라인에서도 마지막으로 받은 화면을 보여 주고, 홈 화면 위젯에 최근 24시간 크래시 수를 띄워요. |

## 설계에서 고민한 것

자세한 이유는 [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md)에 결정마다(D1~D12) 적어 뒀어요. 중요한 것만 추리면:

- **명세를 먼저 쓰고 모두 그 계약을 따라요 (D1·D8).** 서버와 대시보드는 `api/openapi.yaml`에서 Swift OpenAPI Generator로 코드를 만들어서, 요청·응답이 어긋나면 컴파일 단계에서 드러나요. CI가 생성 코드와 명세가 같은지도 확인해요.
- **SDK는 외부 의존성 0개 (D2).** 앱들이 SwiftPM 없이 `swiftc`에 파일을 넘겨 빌드하므로, SDK도 폴더째 넘기면 빌드되도록 했어요. 대신 SDK 테스트가 명세의 예시 JSON을 그대로 디코딩해서 계약을 지키는지 확인해요.
- **크래시는 시그널 핸들러 대신 OS가 남긴 기록에서 (D3).** 시그널 핸들러는 안전하게 만들기 어렵고 다른 도구와 충돌해요. 처음엔 MetricKit만 썼는데, 맥에서 실제로 크래시를 내 보니 진단이 오지 않았어요. 그래서 macOS에서는 OS가 항상 남기는 크래시 리포트(.ips)를 다음 실행 때 읽어 MetricKit과 같은 모양으로 바꿔 보내요. 서버는 고치지 않았어요.
- **먼저 디스크에 쓰고, actor 하나가 보내요 (D10).** 보내는 도중 앱이 꺼져도 잃지 않아요. 보낸 뒤 **보낸 id만** 지워서, actor 재진입 중에 새로 쌓인 기록을 덮어쓰지 않아요. 서버는 같은 id를 한 번만 저장해서 여러 번 보내도 안전해요.
- **dSYM 대신 실행 파일의 함수 목록 (D4·D11).** 앱들은 dSYM 없이 빌드되고 무료 서버에는 디스크가 없어요. 그래서 릴리스 때 `nm`으로 함수 목록을 뽑아 올리고, 서버가 "이 위치 이하에서 가장 가까운 함수"로 이름을 붙여요. 묶는 기준은 **앱 코드의 맨 위 함수 이름**이라 버전이 바뀌어 주소가 달라져도 같은 크래시로 묶여요.
- **대시보드는 캐시 먼저 (D12).** 응답을 SwiftData에 그대로 넣어 두고 먼저 보여 준 뒤 새로 받아요. 실패하면 이전 화면에 "오프라인 · n분 전"을 띄워요.
- **무료로 운영해요.** Render 무료 서버는 메모리가 작아 Swift를 빌드할 수 없어서, GitHub Actions에서 Docker 이미지를 만들어 올리고 Render는 받아서 실행만 해요. 서버에 영향 있는 파일이 바뀔 때만 이미지를 만들어요.

## 숫자

| 항목 | 값 |
|---|---|
| SDK가 앱 실행에 더하는 메인 스레드 시간 | 중앙값 **0.11 ms** (최소 0.10 · 최대 0.24, 20회, M 시리즈 맥, `scripts/measure-start.sh`) |
| SDK 크기 | Swift 파일 10개, 약 1,200줄, 외부 의존성 0개 |
| 적용한 앱 | 6개 (모두 태그 하나로 0.2.0 릴리스) |
| 테스트 (Swift Testing) | SDK 42개 · 서버 36개 (실제 PostgreSQL) · 대시보드 13개 |
| API | 작업 10개 (수집 2 · 새 버전 1 · 관리 6 · 상태 확인 1) |
| 심볼 파일 | 앱 하나·아키텍처 하나에 함수 600~3,400개, 40~300 KB |
| 크래시 → 대시보드 | 다시 켠 뒤 수 초 안에 서버에서 함수 이름으로 묶임 (데모 앱으로 확인) |
| 운영 비용 | 0원 (Render 무료 + Neon 무료 + GitHub Actions) |

## 기술

- **Swift 6** (엄격한 동시성 검사), **Swift Testing**
- SDK: Foundation, MetricKit, CryptoKit
- 서버: Vapor, Fluent, PostgreSQL, Swift OpenAPI Generator, Docker
- 대시보드: SwiftUI, Swift Charts, SwiftData, WidgetKit, XcodeGen
- 운영: GitHub Actions, GHCR, Render, Neon

## 폴더

| 폴더 | 내용 | 상태 |
|---|---|---|
| [`api/openapi.yaml`](api/openapi.yaml) | 서버 API 명세 (OpenAPI 3.1). SDK·서버·대시보드가 모두 이 계약을 따라요 | 사용 중 |
| [`Packages/LighthouseSDK`](Packages/LighthouseSDK) | 앱에 넣는 SDK (macOS·iOS) | 앱 6개에 적용 |
| [`Server`](Server) | Vapor 서버 | Render + Neon에 배포 ([docs/DEPLOY.md](docs/DEPLOY.md)) |
| [`Apps/Dashboard`](Apps/Dashboard) | iOS 대시보드 앱 + 위젯 | 시뮬레이터에서 동작 (실기기는 서명 필요) |
| [`Apps/CrashDemo`](Apps/CrashDemo) | 일부러 크래시를 내는 데모 맥 앱 | 데모 영상용 |
| [`scripts`](scripts) | 테스트·코드 생성·릴리스 스크립트 | |
| [`docs`](docs) | 설계, 배포, 릴리스, 로드맵 | |

진행 상황은 [docs/ROADMAP.md](docs/ROADMAP.md)에 있어요.

## 개발

필요한 것: macOS 15 이상, Xcode 27 이상, Docker (서버 테스트용)

```bash
./scripts/test.sh            # SDK 테스트 + API 명세 검사
./scripts/measure-start.sh   # SDK가 앱 실행을 얼마나 늦추는지 측정

docker compose -f Server/compose.yaml up -d   # 로컬 PostgreSQL
./scripts/test-server.sh     # 서버 테스트 + 생성 코드 검사
./scripts/generate-server.sh # api/openapi.yaml을 고친 뒤 서버 코드 다시 만들기

./scripts/test-dashboard.sh  # 대시보드 테스트 + 앱·위젯 빌드 (brew install xcodegen)
./scripts/generate-dashboard-client.sh  # 명세를 고친 뒤 대시보드 클라이언트 다시 만들기
```

### 서버 로컬 실행

```bash
cp Server/.env.example Server/.env   # ADMIN_TOKEN 채우기: openssl rand -hex 32
cd Server
swift run App migrate --yes
swift run App register-app com.sonbumsu.padmac 패드맥   # 수집용 키를 출력
swift run App serve                                     # http://localhost:8080
```

> 이 저장소는 iCloud Drive 안에 있어서, 빌드 중에 파일이 동기화되며 생기는 오류를 피하려고
> 스크립트가 `~/Library/Caches/Lighthouse`에서 빌드해요.

## 수집하는 정보

익명 설치 ID(앱을 처음 켤 때 만드는 무작위 값, 앱마다 따로), 앱 버전, OS 버전, 칩 종류, 실행 시각, 크래시 정보만 보내요.
이름·이메일·IP·위치·화면 내용·입력 내용은 수집하지 않아요. 서버는 IP를 저장하지 않고, 사용자는 앱에서 언제든 끌 수 있어요 (끄면 쌓인 기록과 설치 ID를 바로 지워요).

## 라이선스

MIT
