# piku 문서 저장소

사무실·자택 어디서든 같은 상태로 이어서 일하기 위한 저장소다. 코드는 `piku_admin`·`piku_shop`·`piku_api`에, **설계·결정·진행 상황·AI 대화 기록은 여기에** 둔다.

저장소는 네 개다. 늘 **네 개를 한 묶음**으로 받고(pull) 올린다(push).

| 저장소 | 역할 | 기본 브랜치 |
| --- | --- | --- |
| `piku_docs` (이 저장소) | 설계·결정·작업현황·세션 기록 | `main` |
| `piku_admin` | 관리자 웹 (Next.js 16) | `main` |
| `piku_shop` | 고객 웹 (Next.js 16) | `main` |
| `piku_api` | API (Spring Boot 4, Java 25, MySQL 8) | `feature/offline-store-api` (오프라인 작업 브랜치) |

## 구조

```
docs/
  README.md                ← 이 파일
  0.설계/
    오프라인/              ← 오프라인 매장 데모 (지금 진행 중)
      매장데모_설계.md      무엇을 만드는지 (설계)
      결정기록.md          왜 그렇게 정했는지 (결정 목록, 아래에 덧붙임)
      작업현황.md          어디까지 됐고 다음에 뭘 할지 + 각 프로젝트 AI에 보낼 요청문
    온라인/                ← 나중에 온라인 개발 때
  sessions/                ← AI 세션 대화 내보내기(zip). 날짜_내용.zip
  etc/                     ← 그날 넘기는 할 일 목록 등 (날짜_내용.md). 끝난 것은 지우지 않고 둔다
```

세 문서의 역할: **설계**는 결론, **결정기록**은 이유, **작업현황**은 현재 위치. 새 AI 세션은 이 셋을 읽으면 이어갈 수 있다. 세션 zip은 근거를 찾을 때만 본다.

---

## 0. 두 환경과 경로 규칙

| 장소 | OS | 프로젝트 루트 |
| --- | --- | --- |
| 사무실 | Windows | `D:\Users\project\` |
| 자택 | **Mac** | `~/project/` |

문서와 AI 요청문의 경로는 **사무실(Windows) 기준**으로 쓰여 있다. 자택에서는 `D:\Users\project\` 를 `~/project/` 로, `\` 를 `/` 로 바꿔 읽는다. AI에게 보낼 때는 요청문 첫 줄에 아래 한 줄을 덧붙이면 알아서 바꿔 읽는다.

```text
이 문서의 경로 D:\Users\project\ 는 이 컴퓨터에서 ~/project/ 야. 그렇게 바꿔 읽어.
```

루트 아래 폴더 이름(`docs`, `piku_admin`, `piku_shop`, `piku_api`)은 양쪽이 같아야 한다.

## 1. 새 환경(자택 Mac)에서 처음 한 번

### 받기

```bash
mkdir -p ~/project && cd ~/project
git clone https://github.com/trustonlyyou/piku_docs.git docs
git clone https://github.com/trustonlyyou/piku_admin.git
git clone https://github.com/trustonlyyou/piku_shop.git
git clone https://github.com/trustonlyyou/piku_api.git
cd piku_api && git checkout feature/offline-store-api
```

### 설치 (Mac)

```bash
# Homebrew가 없으면 https://brew.sh 안내대로 먼저 설치
brew install node                 # Node.js LTS
brew install --cask temurin@25    # JDK 25 (piku_api의 toolchain과 같은 버전)
brew install --cask docker        # Docker Desktop — 설치 후 한 번 실행해 켜 둔다
```

| 무엇 | 왜 | 확인 |
| --- | --- | --- |
| Node.js (LTS) | admin·shop. 각 폴더에서 `npm install` | `node -v` |
| JDK 25 | piku_api. `./gradlew`가 못 찾으면 `export JAVA_HOME=$(/usr/libexec/java_home -v 25)` | `java -version` |
| Docker Desktop | piku_api 통합 테스트(Testcontainers)와 로컬 MySQL. **켜져 있어야** 테스트가 돈다 | `docker ps` |
| Claude Code (데스크톱 앱) | AI 세션 | |

### Mac에서 주의할 것

- git 줄바꿈: Windows에서 커밋한 파일에 CRLF 경고가 나도 무시해도 된다. 섞이는 게 싫으면 Mac에서 `git config --global core.autocrlf input`.
- 한글 파일 이름(`0.설계`, `매장데모_설계.md`): Mac git은 기본값(`core.precomposeunicode=true`)이면 문제없다. 파일이 "수정됨"으로 계속 뜨면 이 설정을 확인한다.
- 명령은 Git Bash가 아니라 macOS 터미널(zsh)에서 그대로 쓴다. 아래 명령들은 둘 다에서 동작한다.

### 로컬 MySQL (한 번만)

```bash
docker run -d --name piku-mysql -e MYSQL_DATABASE=piku -e MYSQL_USER=piku -e MYSQL_PASSWORD=piku -e MYSQL_ROOT_PASSWORD=root -p 3306:3306 mysql:8.4
```

다음부터는 `docker start piku-mysql`. 처음부터 다시 만들고 싶으면 컨테이너를 지우고 위 명령을 다시 실행한다.

### 환경 변수 (git에 올리지 않음)

| 어디 | 파일 | 내용 |
| --- | --- | --- |
| piku_api | 실행 환경 변수 | `SPRING_PROFILES_ACTIVE=dev`, `JWT_SECRET`(32자 이상), `ADMIN_SUPER_PASSWORD`, `ADMIN_STORE_PASSWORD`(8~64자) |
| piku_admin | `.env.local` | `PIKU_API_URL=http://localhost:8080` (연결 단계 C1부터. 없으면 목업) |
| piku_shop | `.env.local` | `PIKU_API_URL=http://localhost:8080` (연결 단계 C2부터. 없으면 목업) |

---

## 2. 매번 작업을 시작할 때 (사무실·자택 공통)

**다른 곳에서 올린 것을 먼저 받는다. 받기 전에 작업을 시작하지 않는다.**

```bash
cd ~/project          # 사무실(Git Bash)은 cd /d/Users/project
for d in docs piku_admin piku_shop piku_api; do echo "== $d"; git -C $d status -sb | head -1; git -C $d pull --ff-only; done
```

- `git status`가 깨끗하지 않은 저장소가 있으면 **먼저 처리**한다. 지난번 그 자리에서 커밋을 빠뜨린 것이다 → 내용을 보고 커밋하거나 버린다.
- `pull --ff-only`가 거부되면 양쪽에서 같은 브랜치에 다른 커밋이 생긴 것이다 (아래 "충돌 났을 때").

받은 뒤:

1. `docs/0.설계/오프라인/작업현황.md`의 **현재 상태 · 다음 할 일**을 읽는다. 지난 작업 장소에서 어디까지 했는지 여기에 있다.
2. 설계 세션: `docs/0.설계/오프라인` 폴더에서 Claude Code 세션을 열고 `작업현황.md` 맨 위의 **"새 AI 세션에 처음 보낼 말"**을 붙여 넣는다 (Mac이면 경로 한 줄 포함).
3. 프로젝트 세션: 필요한 프로젝트 폴더(`piku_admin` 등)에서 세션을 열고, `작업현황.md`에 있는 해당 요청문을 복사해 보낸다.

AI 세션은 장소를 옮길 수 없다. 매번 새로 열고 문서로 이어 준다. 그래서 문서가 최신이어야 한다.

---

## 3. 매번 작업을 끝낼 때 (자리를 뜨기 전에)

**순서가 중요하다. 문서를 먼저 갱신하고, 코드와 문서를 같이 올린다.**

1. **문서 갱신** — 설계 세션 AI에게:
   ```text
   오늘 한 일을 반영해 줘. 작업현황.md의 '현재 상태'·'다음 할 일'·'작업 일지'를 갱신하고,
   새로 정한 것은 결정기록.md 맨 아래에 오늘 날짜로 덧붙여 줘. 설계가 바뀌었으면 매장데모_설계.md도 고쳐 줘.
   ```
2. **세션 내보내기** — 오늘 쓴 세션(설계·admin·shop·api)을 각각 세션 메뉴의 Export(또는 AI에게 "이 세션을 내보내 줘")로 zip을 받아 `docs/sessions/`에 넣는다. 이름: `YYYY-MM-DD_프로젝트_내용.zip` (예: `2026-11-02_api_통합테스트.zip`). 세션이 아직 안 끝났어도 그날 분량을 올린다.
3. **코드 커밋·푸시** — 프로젝트별로 (각 프로젝트 AI에게 "지금까지 작업을 커밋해 줘"라고 해도 된다):
   ```bash
   cd ~/project/piku_api && git status && git add -A && git commit -m "..." && git push
   ```
   admin·shop도 같게. **커밋하지 않은 변경을 남기고 자리를 뜨지 않는다.**
4. **문서 커밋·푸시** — 마지막에:
   ```bash
   cd ~/project/docs && git add -A && git commit -m "docs: YYYY-MM-DD 작업현황 갱신, 세션 기록" && git push
   ```
5. 확인:
   ```bash
   cd ~/project
   for d in docs piku_admin piku_shop piku_api; do echo "== $d"; git -C $d status -sb | head -1; done
   ```
   네 줄 모두 `## 브랜치...origin/브랜치` 뒤에 `[ahead …]`나 `[behind …]`가 없고, 아래에 바뀐 파일이 없어야 끝난 것이다.

---

## 4. 충돌 났을 때

같은 저장소를 두 곳에서 각각 고치고 올리려 할 때 생긴다. 3번 순서를 지키면 거의 생기지 않는다.

```bash
git pull --rebase
```

- 충돌 파일이 나오면 AI에게 "충돌을 풀어 줘"라고 한다. `작업현황.md`·`결정기록.md`는 **양쪽 내용을 모두 살리는** 쪽으로 (덧붙이는 문서라서).
- 풀고 나면 `git push`.
- 세션 zip은 파일 이름이 다르면 충돌하지 않는다. 같은 이름이면 날짜 뒤에 장소를 붙인다 (`…_자택.zip`).

---

## 5. 세션 zip은 어떻게 쓰나

평소에는 세 문서가 기준이고, zip은 **근거를 찾을 때만** 본다. 통째로 읽히지 않는다 — 오래된 결정과 최신 결정이 섞여 있어서 새 AI가 헷갈린다.

```text
docs\sessions\2026-10-30_오프라인_설계세션.zip 을 풀어서, 그 안의 대화에서 ○○에 대해 어떻게 논의했는지만 찾아 줘.
```

---

## 6. 지금 상태 (요약)

자세한 것은 `0.설계/오프라인/작업현황.md`.

- admin·shop 오프라인 UI: 완료 (목업)
- piku_api 오프라인 API: 코드 완료, 단위 테스트 통과. **통합 테스트(Docker)는 아직 한 번도 통과하지 않음 → 자택에서 첫 번째로 할 일**
- admin·shop ↔ API 연결(C1·C2): 미착수. 요청문은 `작업현황.md`에
