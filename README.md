# 등대 (Lighthouse)

내가 만든 앱들의 **새 버전 알림 · 크래시 수집 · 익명 사용 통계**를 직접 운영하는 플랫폼.

```
[내 앱들] ── LighthouseSDK ──▶ [서버: Vapor + PostgreSQL] ◀── [iOS 대시보드 앱]
  새 버전 확인 · 크래시 · 실행 기록       수집 · 크래시 묶기 · 릴리스 관리       차트 · 크래시 목록 · 위젯
                                              ▲
                     GitHub Actions: 태그 push → 빌드 → 릴리스 → 서버 등록
```

macOS 앱 6개(노티펫, 맥코디언, 베일, 잇다, 패드맥, 트랙패드의 달인)를 만들어 배포하면서 생긴 문제에서 시작했어요.

- 사용자는 새 버전이 나와도 알 길이 없어요. GitHub에 직접 들어가야 해요.
- 앱이 죽어도 개발자는 몰라요.
- 어떤 macOS 버전·칩에서 쓰이는지 모르니 무엇을 지원해야 할지 정할 근거가 없어요.

## 구성

| 폴더 | 내용 | 상태 |
|---|---|---|
| [`api/openapi.yaml`](api/openapi.yaml) | 서버 API 명세. SDK·서버·대시보드가 모두 이 계약을 따라요 | 초안 |
| [`Packages/LighthouseSDK`](Packages/LighthouseSDK) | 앱에 넣는 SDK (macOS·iOS, 외부 의존성 0개) | 2단계 완료: 앱 6개 모두 적용 |
| [`Server`](Server) | Vapor 서버 (PostgreSQL) | 1단계 완료: Render + Neon에 배포됨 ([docs/DEPLOY.md](docs/DEPLOY.md)) |
| [`Apps/Dashboard`](Apps/Dashboard) | iOS 대시보드 앱 (SwiftUI + 위젯) | 3단계 완료: 시뮬레이터에서 동작 |

SDK 사용법은 [Packages/LighthouseSDK/README.md](Packages/LighthouseSDK/README.md), 설계 결정과 이유는 [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md), 단계별 계획은 [docs/ROADMAP.md](docs/ROADMAP.md)에 있어요.

## 개발

필요한 것: Xcode 27 이상 (iOS 대시보드), macOS 15 이상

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

> 이 저장소는 iCloud Drive 안에 있어서, SwiftPM 빌드 산출물(`.build`)이 동기화되지 않도록
> 스크립트가 `~/Library/Caches/Lighthouse`에서 빌드해요.

## 수집하는 정보

익명 설치 ID(앱을 처음 켤 때 만드는 무작위 값), 앱 버전, OS 버전, 칩 종류, 실행 시각, 크래시 정보만 보내요.
이름·이메일·IP 기반 위치·화면 내용·입력 내용은 수집하지 않아요. 사용자는 앱에서 언제든 끌 수 있어요.

## 라이선스

MIT
