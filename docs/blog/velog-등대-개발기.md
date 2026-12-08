# 내 맥 앱 6개를 위한 크래시 수집 · 업데이트 알림 플랫폼을 직접 만들었다 — 등대 개발기

> 앱에 넣는 SDK, Vapor 서버, iOS 대시보드, 릴리스 자동화까지 전부 Swift로 만든 이야기.
> 코드: https://github.com/sonbumsu/Deungdae

![대시보드 앱 목록](https://raw.githubusercontent.com/sonbumsu/Deungdae/main/docs/images/dashboard-apps.png)

## 시작: 앱을 6개 만들고 나니 생긴 문제

그동안 macOS 앱을 6개 만들어 GitHub로 배포했다. 노티펫, 맥코디언, 베일, 잇다, 패드맥, 트랙패드의 달인. 만드는 건 재밌었는데, 배포하고 나니 세 가지가 계속 불편했다.

1. **사용자는 새 버전이 나와도 모른다.** GitHub 릴리스 페이지에 직접 들어가 봐야 한다.
2. **앱이 죽어도 나는 모른다.** 누가 알려 주지 않으면 그냥 끝이다.
3. **어떤 macOS 버전, 어떤 칩에서 쓰이는지 모른다.** Intel 맥 지원을 계속해야 하는지 정할 근거가 없다.

Firebase Crashlytics나 Sentry를 붙이면 2번은 해결된다. 그런데 내 앱들은 Xcode 프로젝트도 SwiftPM도 없이 **`swiftc`에 소스 파일을 직접 넘겨서 빌드**한다. 의존성을 넣기가 번거롭고, 필요한 건 생각보다 적었다. 그래서 필요한 만큼만 직접 만들기로 했다. 이름은 **등대(Lighthouse)**.

## 전체 구조

```
[맥 앱 6개] ── LighthouseSDK ──▶ [서버: Vapor + PostgreSQL] ◀── [iOS 대시보드]
  실행 기록 · 크래시 · 새 버전 확인     수집 · 크래시 묶기 · 릴리스 관리       차트 · 크래시 목록 · 위젯
                                              ▲
                     GitHub Actions: 태그 push → 빌드 → 릴리스 → 심볼 업로드 → 서버 등록
```

- **SDK**: 앱이 켜질 때 `Lighthouse.start(...)` 한 줄. 실행 기록을 모아 보내고, 지난 실행의 크래시를 보내고, 새 버전이 있으면 알려 준다.
- **서버**: Vapor + Fluent + PostgreSQL. Render 무료 서버 + Neon 무료 DB에서 돈다.
- **릴리스 자동화**: 앱 저장소에 `v0.2.0` 태그를 push하면 빌드부터 서버 등록까지 끝난다.
- **iOS 대시보드**: SwiftUI + Swift Charts + SwiftData + WidgetKit.

0단계(설계)부터 4단계(자동화)까지 계획을 세우고 단계별로 진행했다. 아래는 각 단계에서 고민했던 것들이다.

---

## 1. 명세를 먼저 쓰고, 모두 그 계약을 따른다

SDK, 서버, 대시보드가 같은 API를 말하는데, 셋을 따로 만들면 언젠가 반드시 어긋난다. 그래서 **OpenAPI 명세(`api/openapi.yaml`)를 먼저 쓰고** 나머지가 그걸 따르게 했다.

- **서버와 대시보드**: Apple의 [swift-openapi-generator](https://github.com/apple/swift-openapi-generator)로 명세에서 코드를 만든다. 요청·응답 타입이 어긋나면 컴파일이 안 된다.
- **SDK**: 아래에서 말할 이유로 생성 코드를 못 쓴다. 대신 **SDK 테스트가 명세 안의 예시 JSON을 그대로 디코딩**해서, 명세와 어긋나면 테스트가 깨진다.
- **CI**: 생성 코드가 명세와 같은지 `--check`로 확인한다. 명세만 고치고 코드를 안 만들면 CI가 실패한다.

빌드 플러그인 대신 생성기 CLI로 만들고 생성 코드를 커밋했다. 명세는 저장소 맨 위에 있어서 서버 패키지 안에 넣을 수 없었고, iCloud Drive가 심볼릭 링크를 제대로 다루지 못했기 때문이다 (네, 저장소가 iCloud 안에 있다. 이것 때문에 고생을 꽤 했다).

## 2. SDK: 외부 의존성 0개, 앱 실행을 0.11ms만 늦춘다

앱들이 `swiftc`로 빌드되니까 SDK도 **폴더째 `swiftc`에 넘기면 빌드되어야** 했다. 그래서 외부 의존성 0개, 매크로 없음, 리소스 번들 없음. Swift 파일 10개, 약 1,200줄이다.

```swift
// AppDelegate.applicationDidFinishLaunching
try Lighthouse.start(.init(
    endpoint: URL(string: "https://<서버>")!,
    ingestKey: "lh_..."
))

// 새 버전 확인
if let release = try await Lighthouse.checkForUpdate() {
    showUpdateAlert(release.version, release.downloadURL)
}
```

### 먼저 디스크에 쓰고, actor 하나가 보낸다

수집 SDK에서 제일 중요한 건 **잃어버리지 않는 것**이다. 보내는 도중에 앱이 꺼질 수도 있고, 오프라인일 수도 있다. 그래서 모든 기록은 **먼저 디스크에 쓰고**, `Collector`라는 actor 하나만 대기열을 만지게 했다.

여기서 하나 걸렸던 게 **actor 재진입**이다. actor는 `await` 중에 다른 호출을 받을 수 있다. 처음엔 "보내고 → 대기열 비우기"로 짰는데, 이러면 보내는 동안 새로 쌓인 기록까지 같이 지워진다. 그래서 보낸 뒤에 **파일을 다시 읽어서 보낸 id만 지우도록** 바꿨다.

```swift
let batch = store.loadEvents()
let result = await client.send(batch)      // ← 여기서 다른 호출이 끼어들 수 있다
if result == .accepted {
    try store.removeEvents(ids: Set(batch.map(\.id)))   // 보낸 것만 지운다
}
```

같은 기록을 두 번 보내도 괜찮도록, id는 SDK가 만들고 서버는 `ON CONFLICT DO NOTHING`으로 한 번만 저장한다. 실패하면 30초부터 두 배씩(최대 1시간) 기다렸다 다시 보내고, 서버가 `Retry-After`를 주면 따른다.

### 앱 실행을 얼마나 늦출까

`start`는 설정 검사와 상태 저장만 하고, 디스크·네트워크 일은 전부 백그라운드로 넘겼다. 측정 스크립트로 20번 재 보니 **메인 스레드 시간 중앙값 0.11ms**였다.

## 3. 크래시: MetricKit을 믿었다가 배신당한 이야기

크래시 수집은 처음에 **MetricKit**으로 했다. 직접 시그널 핸들러를 다는 방식은 안전하게 만들기 어렵다. 시그널 핸들러 안에서 부를 수 있는 함수가 거의 없고, 다른 크래시 도구와 충돌한다. MetricKit은 OS가 크래시를 모아 두었다가 다음 실행 때 `MXCrashDiagnostic`으로 넘겨 준다. Apple 문서에도 macOS 12부터는 다음 실행 때 바로 넘겨 준다고 되어 있다.

그런데 데모 영상을 찍으려고 **일부러 크래시를 내는 앱**을 만들어서 돌려 보니…

```swift
final class CartViewModel {
    private var items = ["사과", "배", "귤"]

    func removeItem(at index: Int) {
        let removed = items[index]   // index 3 → 범위 밖 → 크래시
        items.removeAll { $0 == removed }
    }
}
```

크래시는 확실히 났다 (`~/Library/Logs/DiagnosticReports`에 리포트가 생겼다). 그런데 앱을 세 번 다시 켜고 몇 분씩 기다려도 **MetricKit이 넘겨 준 진단이 0개**였다 (`pastDiagnosticPayloads.count == 0`). 찾아보니 macOS에서 진단이 오지 않는다는 포럼 글은 있는데, 확실한 원인은 없었다.

이게 데모 앱에서만 생기는 문제가 아니라면, **앱 6개의 크래시 수집이 사실상 안 되고 있었던 것**일 수도 있다. 그래서 방법을 바꿨다.

### macOS가 항상 남기는 크래시 리포트(.ips)를 읽는다

macOS는 앱이 죽으면 `~/Library/Logs/DiagnosticReports/<실행 파일>-<시각>.ips`를 **반드시** 남긴다. SDK가 다음 실행 때 이 파일을 읽어서 보내면 된다.

여기서 고민한 건 **서버를 고치지 않는 것**이었다. 서버는 이미 MetricKit 진단 JSON(`callStackTree`)을 읽어서 심볼 처리하고 묶는다. 그래서 .ips를 **MetricKit과 같은 모양의 JSON으로 바꿔서** 보내기로 했다.

| .ips | MetricKit 모양 |
|---|---|
| `usedImages[i].uuid` | `binaryUUID` |
| `usedImages[i].name` | `binaryName` |
| `frames[j].imageOffset` | `offsetIntoBinaryTextSegment` |
| `exception.type` `"EXC_BREAKPOINT"` | `exceptionType` `6` |
| `exception.signal` `"SIGTRAP"` | `signal` `5` |

`imageOffset`과 `offsetIntoBinaryTextSegment`는 둘 다 실행 파일의 `__TEXT` 시작에서 잰 거리라 그대로 옮기면 된다. 몇 가지 더 챙겼다.

- **두 번 세지 않기**: 보고 id로 리포트의 `incident_id`를 쓴다. 같은 파일을 다시 읽어도 서버는 한 번만 센다. 리포트를 읽는 동안에는 MetricKit의 크래시는 버리고 멈춤(hang)만 받는다.
- **다시 읽지 않기**: 마지막으로 훑은 파일의 수정 시각을 저장해 둔다. 처음 실행할 때는 최근 7일까지만 본다.
- **개인정보**: .ips에는 기기 식별 키, 파일 경로, 모든 스레드가 들어 있다. 이건 보내지 않고 크래시 난 스레드의 콜스택과 예외 종류만 보낸다.
- **샌드박스 앱**은 이 폴더를 못 읽으니 예전처럼 MetricKit을 쓴다.

결과: 크래시를 내고 앱을 다시 켜면 **몇 초 안에** 대시보드에 크래시 묶음이 뜬다.

![크래시 상세](https://raw.githubusercontent.com/sonbumsu/Deungdae/main/docs/images/dashboard-crash-detail.png)

## 4. dSYM 없이 함수 이름 붙이기

크래시 콜스택은 원래 `바이너리 UUID + 주소`뿐이다. 사람이 읽으려면 함수 이름을 붙여야 한다(심볼 처리). 보통은 dSYM과 `llvm-symbolizer`를 쓴다. 그런데,

- 내 앱들은 `swiftc -O`로 빌드해서 **dSYM이 없다.**
- Render 무료 서버는 **디스크가 없다.**

그래서 **실행 파일의 함수 목록**을 쓰기로 했다. 최적화 빌드여도 실행 파일에는 함수 심볼이 남아 있다.

```bash
# 릴리스할 때 아키텍처마다
nm -n --defined-only -arch arm64 MyApp | awk '$2 ~ /^[tT]$/'   # 함수만
  | swift demangle --simplified                                   # 사람이 읽는 이름으로
# 주소는 __TEXT vmaddr 기준 거리로 바꿔서 서버에 올린다
```

서버는 `(파일, 시작 위치)`를 기본 키로 넣어 두고 **"이 위치 이하에서 가장 가까운 함수"**를 찾는다. 앱 하나·아키텍처 하나에 함수 600~3,400개, 40~300KB 정도다. 계산한 위치가 맞는지는 `atos`로 교차 확인했다. 파일·줄 번호는 안 나오지만 함수 이름이면 충분했다.

### 무엇을 기준으로 묶을까

같은 크래시끼리 묶는 기준(지문)은 **"앱 코드의 맨 위 함수 이름"**으로 정했다. 주소가 아니라 이름이라서 버전이 바뀌어 주소가 달라져도 같은 묶음이 된다.

여기서도 함정이 하나 있었다. 데모 앱에서 처음엔 `items.remove(at: 3)`으로 크래시를 냈는데, 맨 위 앱 프레임이 `specialized Array.remove(at:)`였다. 제네릭 표준 라이브러리 코드가 **특수화되면서 앱 실행 파일 안에 복사**되기 때문이다. 이러면 배열 범위 밖 크래시가 전부 `Array.remove`라는 이름으로 묶여 버린다. 데모 앱은 첨자 접근(`items[index]`)으로 바꿨는데, 서버에서 `specialized` 표준 라이브러리 프레임을 건너뛰는 게 맞는 해결이라 다음 할 일로 남겨 뒀다.

## 5. 서버를 0원에 운영하기

- **Render 무료 웹 서비스** + **Neon 무료 Postgres**
- 문제: Render 무료 서버는 메모리가 작아서 **Swift를 빌드할 수 없다.**
- 해결: **GitHub Actions에서 Docker 이미지를 만들어 GHCR에 올리고**, Render는 이미지를 받아서 실행만 한다.

처음엔 push할 때마다 이미지를 만들었는데, 대시보드만 고쳐도 서버를 다시 빌드하는 게 아까웠다. 그래서 **서버에 영향 있는 파일(`Server/`, `api/`, CI 설정)이 바뀔 때만** 만들도록 했다. 대신 놓치는 게 없도록 장치를 붙였다.

- 이전 커밋과 비교할 수 없으면(새 브랜치, 강제 push) 건너뛰지 않고 빌드한다.
- 수동 실행 버튼을 둔다.
- **매주 한 번은 무조건 빌드**한다. 서버 코드가 그대로여도 이미지 바탕(Ubuntu·Swift)의 보안 패치를 받기 위해서다.

## 6. 태그 하나로 릴리스

앱 6개의 릴리스 과정을 **재사용 워크플로** 하나로 만들었다. 각 앱 저장소에는 이것만 있으면 된다.

```yaml
jobs:
  release:
    uses: sonbumsu/Deungdae/.github/workflows/release-app.yml@main
    with:
      build: ./build.sh release
      asset: dist/MyApp-*.zip
    secrets:
      lighthouse-admin-token: ${{ secrets.LIGHTHOUSE_ADMIN_TOKEN }}
```

`v0.2.1` 태그를 push하면 이렇게 돌아간다.

1. 유니버설(arm64 + x86_64) 빌드
2. 빌드된 앱의 Info.plist와 `lipo`로 버전·최소 OS·지원 칩을 읽는다 (사람이 따로 적지 않는다)
3. 태그와 앱 버전이 같은지 확인한다
4. GitHub 릴리스 (릴리스 노트는 직전 태그 이후의 커밋 제목)
5. 함수 목록(심볼) 업로드
6. 등대 서버에 새 버전 등록 → SDK가 사용자에게 업데이트를 알린다

심볼을 **서버에 새 버전을 알리기 전에** 올리는 게 포인트다. 그래야 새 버전에서 난 첫 크래시부터 함수 이름이 붙는다.

### 실제로 돌려 보니

SDK를 바꾼 0.2.1을 6개 앱에 한꺼번에 릴리스했더니 **6개 중 5개가 실패했다.** 코드 문제가 아니었다. GitHub의 Apple 실리콘 macOS 러너가 부족해서 15분 동안 러너를 못 받고 취소된 것이다. 그래서 기본 러너를 **Intel 러너**로 바꿨다. 빌드 스크립트가 어차피 두 칩용을 다 만드니까 결과물은 같다.

그런데 이번엔 베일이 깨졌다. Intel 러너의 기본 Xcode는 16.4였고, 설치된 가장 새 Xcode도 26.3(macOS 26.2 SDK)까지라, 베일이 쓰는 최신 번역 API가 없었다. 결국 워크플로가 설치된 가장 새 Xcode를 고르게 하고, 베일만 Apple 실리콘 러너를 쓰도록 했다. **러너도 의존성**이라는 걸 배웠다.

## 7. iOS 대시보드: 캐시 먼저

![앱 상세 (다크 모드)](https://raw.githubusercontent.com/sonbumsu/Deungdae/main/docs/images/dashboard-app-detail.png)

화면은 앱 목록 → 앱 상세(기간별 활성 설치 차트, 버전·macOS·칩 분포, 크래시 없는 설치 비율) → 크래시 묶음 → 호출 스택 순서다.

- **서버 통신**: 서버와 같은 명세·같은 생성기로 클라이언트를 만들었다. 생성된 타입은 화면용 모델로 옮겨 담아, 명세가 바뀌어도 화면 코드가 덜 흔들리게 했다.
- **오프라인 보기**: 응답을 **JSON 그대로 SwiftData에** 넣어 두고, 화면은 캐시를 먼저 보여 준 뒤 새로 받는다. 실패하면 이전 화면에 "오프라인 · n분 전" 띠를 띄운다. 응답을 테이블로 쪼개지 않은 건, 대시보드는 읽기만 하고 오프라인에서 필요한 건 "마지막으로 본 화면"이기 때문이다.
- **위젯**: 원래 계획은 "오늘의 크래시"였다. 그런데 "오늘"은 시간대마다 경계가 다르다. 서버는 UTC로 저장하는데 나는 한국에 있다. 그래서 서버가 세는 **"최근 24시간 크래시"**로 바꿨다.
- **테스트**: 화면(SwiftUI)을 뺀 모든 것을 `DashboardCore` 패키지로 분리해서 맥에서 `swift test`로 돌린다. 서버 통신은 가짜 `ClientTransport`로, 화면 상태는 가짜 서비스로 시험한다.

## 숫자로 보면

| 항목 | 값 |
|---|---|
| SDK가 앱 실행에 더하는 메인 스레드 시간 | 중앙값 0.11ms (20회) |
| SDK 크기 | Swift 파일 10개, 약 1,200줄, 외부 의존성 0개 |
| 크래시 → 대시보드 | 다시 켠 뒤 수 초 안에 함수 이름으로 묶임 |
| 테스트 (Swift Testing) | SDK 42개 · 서버 34개(실제 PostgreSQL) · 대시보드 13개 |
| 운영 비용 | 0원 (Render 무료 + Neon 무료 + GitHub Actions) |

## 배운 것

- **문서를 믿되, 직접 돌려 보자.** MetricKit은 문서대로라면 동작해야 했다. 데모 영상을 찍으려고 실제로 크래시를 내 보지 않았다면, 크래시 수집이 안 되는 걸 한참 뒤에야 알았을 것이다. "실제 앱에서 진단이 오는지는 나중에 확인"이라고 적어 둔 할 일이 바로 그 구멍이었다.
- **계약을 하나로 두면 바꾸기가 쉽다.** 크래시 수집 방법을 통째로 바꿨는데 서버는 한 줄도 고치지 않았다. SDK가 MetricKit 모양으로 맞춰 보냈기 때문이다.
- **무료 인프라에는 각자 제약이 있다.** Render는 메모리, GitHub Actions는 러너 대기와 Xcode 버전. 제약을 알면 우회할 수 있다.

## 다음에 할 것

- 표준 라이브러리 특수화 프레임(`specialized Array…`)을 묶는 기준에서 건너뛰기
- 대시보드 실기기 설치 (개발자 서명)
- 크래시 → 대시보드 30초 데모 영상

전체 코드와 설계 결정(D1~D12)은 GitHub에 있다: https://github.com/sonbumsu/Deungdae
