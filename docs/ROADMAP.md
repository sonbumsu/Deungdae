# 로드맵

학교와 병행 기준 약 10~12주.

## 지금 상태 (2026-12-09)

0~5단계 개발은 끝났고, 6개 앱 모두 0.2.1로 등대에 연결돼 있다. 남은 건 코드 밖의 일 2개.

| 남은 일 | 할 일 |
|---|---|
| 대시보드 실기기 설치 | 개발자 팀 ID를 정해 `Apps/Dashboard/project.yml`의 `DEVELOPMENT_TEAM`에 넣고 `CODE_SIGN_STYLE: Automatic`으로 바꾼 뒤, `xcodegen generate` → Xcode에서 아이폰을 골라 ⌘R |
| 30초 데모 영상 | `/Applications/등대 데모.app`을 `--crash cart`로 크래시 → 다시 켜기 → 대시보드에서 등대 데모 › 크래시 묶음 열기를 녹화 (`Apps/CrashDemo/README.md`) |

평소 운영: 앱 새 버전은 태그 push (`docs/RELEASE.md`), 크래시·통계는 대시보드 (`Apps/Dashboard/README.md`).

## 0단계. 준비 (1주)
- [x] 저장소 구조, 설계 문서
- [x] API 명세 초안 (`api/openapi.yaml`)
- [x] SDK 패키지 골격과 공용 모델, 명세 예시를 디코딩하는 테스트
- [x] CI: SDK 테스트 + 명세 검사

## 1단계. 서버 MVP (2주)
- [x] Vapor + Fluent + PostgreSQL, OpenAPI Generator로 서버 코드 생성
- [x] 수집 API (`/v1/events`, `/v1/crashes`), 새 버전 조회
- [x] 릴리스 등록, 앱 목록·요약 API (크래시 묶음 API는 4단계까지 501)
- [x] 수집용 키·관리자 토큰 인증, 키별 요청 수 제한
- [x] 서버 테스트 (Swift Testing + VaporTesting, 실제 PostgreSQL), CI
- [x] Docker 이미지
- [x] 무료 호스팅에 배포 (Render + Neon, docs/DEPLOY.md)

## 2단계. SDK MVP (2주)
- [x] 실행 기록 묶어 보내기, 오프라인 대기열 (actor)
- [x] 크래시·멈춤 수집 (MetricKit. macOS 크래시는 진단이 오지 않아 OS 크래시 리포트에서 받도록 바꿈, D3)
- [x] 새 버전 확인 (macOS)
- [x] 수집 끄기 설정, `PrivacyInfo.xcprivacy`
- [x] 패드맥에 먼저 적용 (실행 기록이 서버 요약 API까지 오는 것 확인)
- [x] 나머지 앱에 적용 (노티펫, 맥코디언, 베일, 잇다, 트랙패드의 달인. 서버 등록·빌드·테스트 완료, 실행 확인은 각 앱을 새로 빌드해 켤 때)
- [x] SDK가 앱 실행 시간에 주는 영향 측정: 메인 스레드 중앙값 0.11 ms (`scripts/measure-start.sh`)

## 3단계. iOS 대시보드 (3주)
- [x] 앱 목록 → 버전 분포 차트 → 크래시 묶음 → 크래시 상세
- [x] SwiftData 캐시 (오프라인 보기, D12)
- [x] 홈 화면 위젯 "최근 24시간 크래시" (시간대 문제로 "오늘" 대신 24시간)
- [x] 다크 모드, Dynamic Type, VoiceOver (시스템 글꼴 스타일만 사용, 차트·행에 접근성 설명)
- [x] Swift Testing으로 화면 상태·네트워크 계층 테스트 (`scripts/test-dashboard.sh`)
- [ ] 실기기 설치 (개발자 팀 서명 필요)

## 4단계. 자동화와 심볼 처리 (2주)
- [x] 태그 push → Universal 빌드 → GitHub 릴리스 → 서버 등록 (재사용 워크플로, docs/RELEASE.md)
- [x] 심볼 업로드, 서버에서 심볼 처리 후 크래시 묶기 (dSYM 대신 실행 파일의 함수 목록, D4·D11)

## 5단계. 마무리 (1~2주)
- [x] README 구조도·설계 이유·측정 숫자, 대시보드 스크린샷
- [x] velog 개발기 초안 (`docs/blog/velog-등대-개발기.md`)
- [x] 데모용 크래시 앱 (`Apps/CrashDemo`): 크래시 → 서버 묶음 → 대시보드 상세까지 확인
- [x] 앱 6개에 새 SDK 넣고 0.2.1 릴리스 (macOS 크래시 리포트 수집. 릴리스 러너 기본을 Intel로, 베일만 Apple 실리콘)
- [ ] 크래시 → 대시보드 30초 데모 영상
