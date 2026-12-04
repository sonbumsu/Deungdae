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

## 저장소 구조

```
등대/
├── api/openapi.yaml            API 명세 (계약)
├── Packages/LighthouseSDK/     앱에 넣는 SDK
├── Server/                     Vapor 서버 (1단계)
├── Apps/Dashboard/             iOS 대시보드 (3단계)
├── scripts/                    테스트·검사 스크립트
└── .github/workflows/          CI
```
