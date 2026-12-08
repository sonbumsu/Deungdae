# 앱 릴리스 (태그 하나로)

```
git tag v0.2.0 && git push origin v0.2.0
   └▶ GitHub Actions (앱 저장소의 .github/workflows/release.yml)
        └▶ 등대의 .github/workflows/release-app.yml
             빌드 → 배포 파일에서 앱 정보 읽기 → 태그와 버전 확인 → GitHub 릴리스 → 심볼 올리기 → 등대 서버에 등록
                                                                        └▶ 앱들이 "새 버전" 알림을 띄운다
```

## 새 버전 내기

1. 앱 버전을 올리고 커밋한다. 앱마다 버전이 있는 곳이 다르다.

   | 앱 | 버전 위치 |
   |---|---|
   | 패드맥, 맥코디언, 트랙패드의 달인 | 태그에서 정해진다 (`build.sh`가 `VERSION` 환경 변수를 따름) |
   | 노티펫 | `NotiPet/App/Info.plist`의 `CFBundleShortVersionString` |
   | 베일 | `Resources/Info.plist`의 `CFBundleShortVersionString` |
   | 잇다 | `Mac/Info.plist`의 `CFBundleShortVersionString` |

2. 태그를 push한다.
   ```bash
   git tag v0.2.0 && git push origin main v0.2.0
   ```
3. 앱 저장소의 Actions 탭에서 **Release**가 끝나면,
   - GitHub 릴리스에 배포 파일이 올라가 있고 (노트는 직전 태그 이후 커밋 제목),
   - 이전 버전 앱의 메뉴에 "⬆️ 새 버전 0.2.0 내려받기…"가 뜬다.

태그와 앱 버전이 다르면 릴리스를 만들지 않고 멈춘다. 같은 태그로 다시 돌리면 배포 파일만 바꿔 올리고, 서버는 이미 등록된 버전으로 보고 넘어간다.

## 서버에 등록되는 값

모두 배포 파일 안의 앱에서 읽는다. 사람이 따로 적지 않는다.

| 값 | 어디서 |
|---|---|
| 번들 ID, 버전, 빌드 | `Info.plist`의 `CFBundleIdentifier`, `CFBundleShortVersionString`, `CFBundleVersion` |
| 최소 macOS | `LSMinimumSystemVersion` |
| 지원 칩 | 실행 파일 (`lipo -archs`). 맥코디언처럼 Apple Silicon 전용이면 Intel 맥에는 알리지 않는다 |
| 내려받기 주소, SHA-256 | GitHub 릴리스의 배포 파일 |

## 심볼

릴리스마다 실행 파일의 함수 목록을 아키텍처별로 서버에 올린다 (`scripts/release/upload-symbols.sh`).
서버는 이걸로 크래시 콜스택에 함수 이름을 붙이고 같은 크래시끼리 묶는다 (`docs/ARCHITECTURE.md` D11).
새 버전 등록보다 먼저 올리므로, 사용자가 새 버전을 받을 때는 이미 심볼이 있다.

## 빌드만 시험하기 (dry run)

앱 저장소의 Actions › **Release** › **Run workflow**. 태그가 아니면 빌드, 앱 정보 검사, 심볼 뽑기(올리지 않음)만 하고, 배포 파일은 Actions 결과물(dry-run, 3일 보관)로 남긴다.

## 새 앱에 붙이기

1. 등대 서버에 앱 등록 (`docs/DEPLOY.md` 6번) → 앱에 SDK 넣기 (`Packages/LighthouseSDK/README.md`)
2. 앱 저장소에 `.github/workflows/release.yml`:
   ```yaml
   name: Release
   on:
     push:
       tags: ["v*"]
     workflow_dispatch:
   jobs:
     release:
       uses: sonbumsu/Deungdae/.github/workflows/release-app.yml@main
       permissions:
         contents: write
       with:
         build: ./build.sh release          # 배포 파일을 만드는 명령
         asset: dist/MyApp-*.zip            # 만들어진 zip 또는 dmg
         # runner: macos-latest             # 기본은 Intel(macos-15-intel). 빌드는 arm64·x86_64 둘 다 만들어야 한다
       secrets:
         lighthouse-admin-token: ${{ secrets.LIGHTHOUSE_ADMIN_TOKEN }}
   ```
3. 앱 저장소 시크릿 `LIGHTHOUSE_ADMIN_TOKEN`에 관리자 토큰 (`Server/.env`의 `ADMIN_TOKEN`):
   ```bash
   sed -n 's/^ADMIN_TOKEN=//p' Server/.env | gh secret set LIGHTHOUSE_ADMIN_TOKEN --repo sonbumsu/<앱 저장소>
   ```

> 러너: Apple 실리콘 러너(`macos-latest`)는 대기가 길어, 15분 안에 러너를 받지 못하고 취소되는 일이 잦았다 (0.2.1 릴리스 때 6개 중 5개).
> 그래서 기본을 Intel(`macos-15-intel`)로 바꿨다. 빌드 스크립트가 두 칩용을 모두 만들므로 결과물은 같다.
> 취소된 실행은 `gh run rerun <id>`로 다시 돌리면 된다 (이미 만든 릴리스는 파일만 바꾸고, 서버 등록은 409를 성공으로 본다).

## 직접 등록하기

워크플로 없이 맥에서:

```bash
scripts/release/inspect-app.sh dist/MyApp-0.2.0.zip /tmp/inspect > /tmp/app.json
LIGHTHOUSE_SERVER=https://deungdae-server-latest.onrender.com LIGHTHOUSE_ADMIN_TOKEN=<토큰> \
  scripts/release/register-release.sh /tmp/app.json <내려받기 주소> dist/MyApp-0.2.0.zip
```
