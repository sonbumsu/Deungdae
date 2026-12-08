# 배포 (Render + Neon, 무료)

```
git push (main) ─▶ GitHub Actions: 테스트 → 이미지 빌드 → GHCR ─▶ Deploy Hook ─▶ Render(서버) ─▶ Neon(PostgreSQL)
```

- **Render 무료 웹 서비스**: 15분 동안 요청이 없으면 잠들고, 다음 요청 때 수십 초 걸려 깨어난다.
  SDK는 실패한 기록을 디스크에 남겨 두고 다시 보내므로 괜찮다.
- **Neon 무료 PostgreSQL**: 기한 없음, 저장 1GB. Render 무료 DB는 30일 뒤 만료되고 백업이 없어서 쓰지 않는다.
- Render 무료 서버(메모리 512MB)는 Swift를 빌드할 수 없어서, 이미지는 GitHub Actions가 만든다.

처음 한 번만 아래 순서대로 하면, 그 뒤로는 main에 push할 때마다 자동으로 배포된다.

## 1. 서버 이미지 올리기 (GitHub)

1. 이 저장소를 main에 push하면 CI의 **서버 이미지 → GHCR → Render 배포** 작업이 이미지를 만든다 (처음엔 15~20분).
2. GitHub 프로필 › **Packages** › `deungdae-server` › **Package settings** › 맨 아래 **Change visibility** › **Public**.
   (Render가 로그인 없이 이미지를 받을 수 있게. 소스가 공개 저장소라 이미지에 비밀은 없다. 비밀값은 Render 환경 변수로만 넣는다.)

## 2. DB 만들기 (Neon)

1. [neon.com](https://neon.com)에 GitHub 계정으로 가입 → **Create project**
   - 이름: `deungdae`, Postgres 버전: 17, 지역: **AWS Asia Pacific (Singapore)**
2. 프로젝트 화면 › **Connect** › 연결 주소를 복사한다. 이런 모양이다.
   ```
   postgresql://neondb_owner:비밀번호@ep-xxxx.ap-southeast-1.aws.neon.tech/neondb?sslmode=require&channel_binding=require
   ```
3. 뒤의 `&channel_binding=require`는 지우고 `?sslmode=require`만 남긴다. 이것이 `DATABASE_URL`이다.

## 3. 관리자 토큰 만들기 (맥 터미널)

```bash
openssl rand -hex 32
```

나온 값이 `ADMIN_TOKEN`이다. 대시보드·CI가 쓰는 비밀번호이니 비밀번호 관리자에 저장해 둔다.

## 4. 서버 만들기 (Render)

1. [render.com](https://render.com)에 GitHub 계정으로 가입
2. 대시보드 › **New** › **Blueprint** › 이 저장소(`Deungdae`) 선택 → 저장소의 `render.yaml`을 읽어 `deungdae` 서비스를 보여 준다.
3. 값을 물어보는 두 칸에 넣는다.
   - `DATABASE_URL`: 2번에서 만든 주소
   - `ADMIN_TOKEN`: 3번에서 만든 값
4. **Apply** → 배포가 끝나면 서비스 화면 위쪽에 주소가 나온다 (`https://deungdae-xxxx.onrender.com`).
5. 확인: 브라우저에서 `https://<주소>/health` → `ok`

> Blueprint 대신 직접 만들려면: **New › Web Service › Existing Image** › `ghcr.io/sonbumsu/deungdae-server:latest`,
> Instance Type: Free, Region: Singapore, Health Check Path: `/health`, 환경 변수는 `render.yaml`과 같이.

## 5. 자동 배포 연결 (Render → GitHub)

1. Render 서비스 › **Settings** › **Deploy Hook** › 주소 복사
2. GitHub 저장소 › **Settings** › **Secrets and variables** › **Actions** › **New repository secret**
   - Name: `RENDER_DEPLOY_HOOK`, Secret: 복사한 주소

이제 main에 push하면 테스트 → 이미지 빌드 → Render 배포까지 자동으로 된다.

이미지 빌드·배포(7~10분)는 서버에 영향 있는 변경이 있을 때만 한다: `Server/`, `api/`, `.github/workflows/ci.yml`.
문서·SDK만 바꾼 push는 테스트만 돌고 끝난다. 그 밖에:

- **다시 배포하기**: Actions › CI › **Run workflow** (배포가 실패했을 때, Render 설정을 바꾼 뒤 등)
- **주간 재배포**: 매주 월요일 03:00(KST)에 서버 코드가 그대로여도 이미지를 다시 만들어 Ubuntu·Swift 보안 패치를 받는다
- 비교할 이전 커밋이 없는 push(새 브랜치, 강제 push)는 건너뛰지 않고 빌드한다

## 6. 앱 등록하기 (맥에서)

Render 무료 플랜에는 서버 셸이 없으므로, 맥에서 Neon DB에 직접 붙어서 등록한다.

```bash
cd Server
DATABASE_URL='<2번 주소>' ADMIN_TOKEN='<3번 값>' \
  swift run --scratch-path ~/Library/Caches/Lighthouse/Server App register-app com.sonbumsu.padmac 패드맥
```

출력되는 **수집용 키**를 앱의 `Lighthouse.start(...)`에 넣는다 (앱 안에 들어가는 값이라 비밀이 아니다).
앱마다 한 번씩 한다.

## 문제가 생기면

| 증상 | 확인할 것 |
|---|---|
| Render 배포가 `image not found` | 1번의 패키지 공개 설정, CI의 image 작업이 성공했는지 |
| 로그에 `환경 변수가 없어요` | Render › Environment에 `DATABASE_URL`, `ADMIN_TOKEN`(32자 이상) |
| 로그에 DB 연결 오류 | 주소 끝이 `?sslmode=require`인지, `channel_binding`을 지웠는지 |
| 첫 요청이 느림 | 정상. 잠들었던 서버가 깨어나는 중 (수십 초) |
