# 설계

## 전체 흐름

1. **앱 → SDK**: 앱이 켜질 때 `Lighthouse.start(...)`를 한 번 부른다.
2. **SDK → 서버**
   - 실행 기록을 모아 두었다가 묶어서 보낸다 (`POST /v1/events`).
   - MetricKit이 전달한 크래시·멈춤 진단을 보낸다 (`POST /v1/crashes`).
   - 새 버전이 있는지 묻는다 (`GET /v1/apps/{bundleID}/releases/latest`). macOS 앱만.
3. **CI → 서버**: 태그를 push하면 GitHub Actions가 빌드·릴리스 후 서버에 새 버전과 심볼 파일(dSYM)을 등록한다.
4. **대시보드 → 서버**: 관리자 토큰으로 요약·크래시 묶음을 읽는다.

## 설계 결정

### D1. API 명세(OpenAPI)를 먼저 쓰고, 모두 그 계약을 따른다
- 서버와 대시보드는 [Swift OpenAPI Generator](https://github.com/apple/swift-openapi-generator)로 명세에서 코드를 만든다. 요청·응답 타입이 어긋나면 컴파일 단계에서 드러난다.
- SDK는 아래 D2 때문에 생성 코드를 쓰지 않고 직접 쓴 `Codable` 모델을 쓴다. 대신 **SDK 테스트가 명세의 예시 JSON을 그대로 디코딩**해서 어긋남을 잡는다.

### D2. SDK는 외부 의존성 0개, 파일 몇 개로 끝나게
- 기존 앱 6개는 Xcode 프로젝트나 SwiftPM 없이 `swiftc`에 소스 파일을 직접 넘겨 빌드한다. 그래서 SDK는 **소스 폴더를 통째로 `swiftc`에 넘기기만 해도 빌드돼야** 한다.
- SwiftPM 패키지로도 제공한다 (새 앱·iOS 대시보드용).
- 같은 이유로 매크로·리소스 번들을 쓰지 않는다.

### D3. 크래시는 MetricKit으로 받는다
- 직접 시그널 핸들러를 다는 방식은 안전하게 만들기 어렵고(시그널 핸들러 안에서 쓸 수 있는 함수가 매우 제한됨) 다른 크래시 도구와 충돌한다.
- MetricKit(`MXCrashDiagnostic`, `MXHangDiagnostic`)은 OS가 수집해 다음 실행 때 앱에 넘겨 준다. iOS 14+, macOS 12+.
- 단점: 최대 하루 늦게 온다. 개발 중에는 Xcode의 *Debug › Simulate MetricKit Payloads*로 시험한다.

### D4. 크래시 묶기는 서버에서, 심볼 처리 후에
- MetricKit 콜스택은 메모리 주소다. CI가 올린 dSYM으로 서버가 함수 이름으로 바꾼 뒤(llvm-symbolizer), **앱 코드의 맨 위 프레임**을 기준으로 같은 크래시끼리 묶는다.

### D5. 개인정보: 최소 수집, 사용자가 끌 수 있게
- 익명 설치 ID는 앱별로 따로 만든다 (앱끼리 사용자를 이어 붙일 수 없게).
- 서버는 IP를 저장하지 않는다.
- SDK에 `PrivacyInfo.xcprivacy`를 넣어 수집 항목을 밝힌다.

### D6. 인증
- **수집용 키** (`X-Lighthouse-Key`): 앱마다 하나. 앱 안에 들어가므로 비밀이 아니다. 어느 앱의 데이터인지 구분하고, 키별로 요청 수를 제한하는 용도.
- **관리자 토큰** (`Authorization: Bearer`): 대시보드·CI 전용. 서버 환경 변수로만 관리한다.

### D7. JSON 규칙
- 키는 camelCase, 시각은 ISO 8601 (UTC), ID는 UUID 문자열.

### D8. 서버 코드는 생성기 CLI로 만들어 커밋한다
- 빌드 플러그인 방식은 명세가 서버 패키지 안에 있어야 하는데, 명세는 SDK·대시보드와 함께 쓰려고 저장소 루트(`api/`)에 둔다. iCloud Drive가 심볼릭 링크를 믿을 만하게 다루지 못해 링크도 쓰지 않는다.
- `scripts/generate-server.sh`가 `Server/Sources/App/Generated`를 만든다. CI가 `--check`로 명세와 생성 코드가 어긋나지 않았는지 확인한다.
- 생성기는 외부 파일 `$ref`(`./examples/*.json`)를 읽지 못해서, `scripts/bundle-spec.rb`로 예시를 펼친 명세를 넘긴다.

### D9. 서버 구조: 인증은 OpenAPI 미들웨어에서, 작업 ID로
- `AuthMiddleware`가 작업(operationID)마다 필요한 인증을 표로 정한다. 표에 없는 작업은 막고, 명세의 모든 작업이 표에 있는지 테스트가 확인한다.
- 수집용 키로 찾은 앱은 `@TaskLocal`로 핸들러에 넘긴다.
- 요청 수 제한은 키별 토큰 버킷(기본 1분 120회)이고 메모리에 둔다. 서버를 여러 대로 늘리면 저장소를 옮겨야 한다.
- OpenAPIVapor는 본문을 스트림으로 넘겨 Vapor의 본문 크기 제한이 걸리지 않으므로 `BodyLimitMiddleware`가 1MB에서 자른다.
- 실행 기록·크래시 보고의 id는 SDK가 만든다. `ON CONFLICT DO NOTHING`으로 다시 보내도 한 번만 저장된다.
- 요약의 버전·OS·칩 분포는 설치마다 기간 중 가장 최근 실행 기록으로 센다 (업데이트한 설치를 두 번 세지 않게). 크래시 없는 비율에 멈춤(hang)은 넣지 않는다.

### D10. SDK 구조: 먼저 디스크에 쓰고, actor 하나가 보낸다
- `Collector`(actor)만 대기열을 고친다. 실행 기록·크래시 보고는 **먼저 디스크에 쓰고** 보낸다. 보내다 앱이 꺼지거나 오프라인이어도 다음 실행 때 이어서 보낸다.
- 보낸 뒤에는 파일을 다시 읽어 **보낸 id만** 지운다. actor는 `await` 중에 다른 호출을 받을 수 있어서(재진입), 보내는 동안 새로 쌓인 기록을 덮어쓰지 않게 하려는 것.
- 응답별 처리: 202 지움 · 400 지움(다시 보내도 같음) · 401 남기고 이번 실행은 멈춤 · 429/5xx/네트워크 오류는 남기고 `Retry-After` 또는 30초부터 두 배씩(최대 1시간) 기다렸다 다시.
- 실행 기록은 기록할 때의 앱 정보와 함께 저장하고, 보낼 때 앱 정보가 같은 것끼리 100개씩 묶는다 (업데이트 전 기록을 새 버전으로 세지 않게).
- 크래시 보고의 id는 진단 내용의 SHA-256으로 만든다. MetricKit이 같은 진단을 다시 넘겨도 서버가 한 번만 센다 (D9의 `ON CONFLICT DO NOTHING`). 앱 버전·OS는 진단의 메타데이터를 따른다 (크래시는 업데이트 전 버전에서 났을 수 있다).
- 대기열 최대치: 실행 기록 1000개, 크래시 50개. 넘으면 오래된 것부터 버린다.
- `start(_:)`는 설정 검사와 상태 저장만 하고, 디스크·네트워크·MetricKit 등록은 백그라운드 작업에서 한다. 메인 스레드 시간은 중앙값 0.14 ms (`scripts/measure-start.sh`, M 시리즈 맥, 20회).
- 사용자가 수집을 끄면 대기열과 설치 ID를 바로 지운다. 다시 켜면 새 설치 ID로 시작한다 (끄기 전후를 이어 붙일 수 없게).
- `PrivacyInfo.xcprivacy`는 SwiftPM 리소스로 넣는다. `swiftc`로 빌드하는 앱은 `*.swift`만 넘기므로 영향이 없고, 필요하면 파일을 앱 번들에 직접 복사한다.

## 저장소 구조

```
등대/
├── api/openapi.yaml            API 명세 (계약)
├── Packages/LighthouseSDK/     앱에 넣는 SDK
├── Server/                     Vapor 서버 (Sources/App/Generated는 생성 코드)
├── Apps/Dashboard/             iOS 대시보드 (3단계)
├── scripts/                    테스트·검사 스크립트
└── .github/workflows/          CI
```
