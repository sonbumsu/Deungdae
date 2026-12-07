# LighthouseSDK

등대 서버로 **실행 기록 · 크래시(MetricKit) · 새 버전 확인**을 처리하는 SDK. macOS 13+ / iOS 16+, 외부 의존성 0개.

## 넣는 법

**SwiftPM:** 이 폴더를 로컬 패키지로 추가하고 `LighthouseSDK`를 import.

**swiftc로 빌드하는 앱 (기존 앱들):** 소스 폴더를 그대로 넘긴다. 모듈을 나누지 않으므로 `import`는 필요 없다.

```sh
swiftc ... Sources/MyApp/*.swift ../등대/Packages/LighthouseSDK/Sources/LighthouseSDK/*.swift
```

## 쓰는 법

```swift
// 앱이 켜질 때 한 번 (AppDelegate.applicationDidFinishLaunching 등)
try Lighthouse.start(.init(
    endpoint: URL(string: "https://<서버 주소>")!,
    ingestKey: "<App register-app 이 출력한 수집용 키>"
))

// 새 버전 확인 (macOS). 이미 최신이거나 이 OS에 설치할 수 없으면 nil
if let release = try await Lighthouse.checkForUpdate() {
    print(release.version, release.downloadURL, release.notes ?? "")
}

// 설정 화면의 "익명 사용 통계 보내기" 스위치 (기본 켜짐, 앱을 다시 켜도 유지)
Lighthouse.isCollectionEnabled = false   // 끄면 쌓인 기록과 설치 ID도 지운다
```

디버그 빌드에서 보내지 않으려면 `Configuration(…, isCollectionEnabled: false)`.

## 하는 일

| 언제 | 무엇을 |
|---|---|
| `start` | 실행 기록 하나를 대기열에 쓰고, 쌓인 기록·크래시를 보낸다 |
| MetricKit이 진단을 줄 때 (보통 다음 실행, 최대 하루 늦게) | 크래시·멈춤 보고를 대기열에 쓰고 보낸다 |
| 보내기 실패 | 디스크에 남겨 두고 30초부터 두 배씩(최대 1시간) 기다렸다 다시 |

대기열은 `~/Library/Application Support/<번들 ID>/Lighthouse/`에 있다. 설계 이유는 [docs/ARCHITECTURE.md](../../docs/ARCHITECTURE.md)의 D3·D5·D10.

## 보내는 정보

익명 설치 ID(앱마다 따로 만드는 무작위 값), 앱 버전·빌드, OS 버전, 칩 종류, 실행 시각, MetricKit 진단(콜스택 주소).
이름·이메일·화면·입력 내용은 보내지 않는다. 앱 Info.plist나 App Store 개인정보 항목은 `PrivacyInfo.xcprivacy`를 참고.

## MetricKit 시험

개발 중에는 Xcode에서 앱을 실행하고 *Debug › Simulate MetricKit Payloads*로 가짜 진단을 받아 볼 수 있다.
