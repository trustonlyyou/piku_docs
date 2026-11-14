# 인프라 환경 정리

> 작성일: 2026-10-30 (v2 — Docker 배포 방식으로 갱신)
> 대상: 오라파(카드 뽑기) 오프라인 매장 서비스
> 상태: **운영 서버 첫 배포 완료(2026-11-07, HTTP·sslip.io)**. 남은 것: 도메인·HTTPS, admin IP 제한, 배포 자동화, 경보
> 갱신: 2026-11-03 — 1단계(계정 보안) 완료, 2단계(EC2 마무리) 완료(종료 방지만 보류), 3단계 IAM 역할 연결 완료(범위 축소는 5단계 후)
> 갱신: 2026-11-04 — 4단계 RDS `piku-db` 생성·앱 계정까지 완료(백업 1일은 무료 플랜 제한)
> 갱신: 2026-11-15 — 상점 배포: Flyway V5(`store_goods`)가 RDS에 적용됨. 등급 영상은 S3 `static/reveal/v1/`
> 갱신: 2026-11-10 — 두 번째 배포(쿠지): api→store→admin, Flyway V4가 RDS에 적용됨. 절차는 배포/운영.md 그대로 동작
> 갱신: 2026-11-07 — 5단계 S3·CloudFront·IAM 범위 축소 완료. **AWS 콘솔 작업(1~5단계) 끝**. 6단계 코드(Dockerfile 3개·S3MediaStorage·운영 프로필) 세 저장소 `main`에 머지·확인. 배포 파일 초안 `배포/` 작성·로컬 확인. **7·8단계 완료: EC2에 Docker·nginx, 첫 배포, 이미지 업로드(S3)·기기 등록까지 운영 서버에서 확인.** 다음은 9단계 도메인·HTTPS(대표 결정 대기)
> 갱신: 2026-11-11 — 운영 모니터링 설계안 작성([모니터링/설계.md](모니터링/설계.md)). 구축 전
> 검토: 2026-11-03 (사무실, 설계 세션) — **Docker 배포로 확정**(결정기록 9장). 코드와 맞춘 것: Java 25 이미지, actuator 없음, `piku_app`에 DDL 권한(Flyway), 이미지 업로드는 API 경유(Presigned 아님), 포트 3100/3200, 8080·컨테이너 포트는 127.0.0.1에만, nginx에 admin IP 제한·XFF 전달, RDS 파라미터·AZ. 이 파일이 인프라의 기준이고 `0.설계/오프라인/인프라.md`(v1)는 여기로 안내만 한다

---

## 1. 전체 구성

```
                      ┌──────────────────────────────────────────────┐
                      │          AWS ap-northeast-2 (서울)            │
                      │                                              │
 [관리자 사이트] ─────▶│  EC2 (t3.small, Ubuntu 26.04)                 │
 [매장 화면]     ─────▶│   ├─ nginx (호스트 설치, 80/443 분기)          │
                      │   └─ Docker Compose (127.0.0.1에만)           │
                      │        ├─ piku-api    (Spring Boot, :8080)    │
                      │        ├─ piku-admin  (Next.js, :3100)        │
                      │        └─ piku-store  (Next.js, :3200)        │
                      │              │ 3306 (프라이빗)                 │
                      │              ▼                               │
                      │  RDS for MySQL (db.t4g.micro, 비공개)         │
                      │                                              │
                      │  S3 (이미지, 비공개) ◀── CloudFront(OAC)       │
                      └──────────────────────────────────────────────┘
                              ▲
                     GHCR (이미지 레지스트리) ◀── GitHub Actions (빌드)
```

| 구성 요소 | 선택 | 비고 |
|---|---|---|
| 리전 | ap-northeast-2 (서울) | |
| 앱 서버 | EC2 1대 (t3.small) | Docker 컨테이너 3개 + nginx |
| DB | Amazon RDS for MySQL (db.t4g.micro) | EC2+Docker MySQL 대신 RDS (§6) |
| 이미지 저장 | S3 + CloudFront | 관리자 업로드 이미지. 업로드는 브라우저 → admin → `piku_api` → S3 (Presigned 아님, §6-2) |
| 배포 | Docker 이미지 → GHCR → 서버 pull | **서버에서 build 금지** (메모리 부족) |
| 도메인 | 미구매 — 고객사 명의 구매 권장 | HTTPS(9단계) 전까지 IP로 운영 가능 |

---

## 2. 완료된 작업

| 항목 | 값 / 상태 |
|---|---|
| AWS 계정 | `Pikushop` (`242447512354`), Free 플랜, 크레딧 $100(2026-11-03 잔액 $99.88), 만료 2027-04-29 |
| 계정 보안 | 루트 MFA, IAM 사용자 `JungHwan`(AdministratorAccess) + MFA + Budgets `piku-monthly` 월 $10 알림(85%·100%·예상 100%, 메일 2곳) — 2026-11-03 완료. 이후 로그인은 IAM 사용자 |
| 콘솔 리전 | **서울(ap-northeast-2)**. IAM 로그인 시 스톡홀름으로 열릴 수 있으니 작업 전 오른쪽 위 확인 |
| EC2 인스턴스 ID | `i-02ec1e9aa3e7da743` |
| 이름 | `piku-prod` (2026-11-03 변경) |
| 유형 | t3.small (2026-11-03 변경, 크레딧 `standard` 유지) |
| AMI | Ubuntu Server 26.04 LTS (x86_64), 기본 사용자 `ubuntu` |
| 퍼블릭 IP | **탄력적 IP `52.78.99.83`** (`eipalloc-0b3ec106dd969f603`, 2026-11-03 연결). 예전 자동 IP `52.79.173.42`는 더 이상 안 씀 |
| 프라이빗 IP | `172.31.8.161` |
| VPC / 서브넷 | `vpc-07a2e23990087dac8` / `subnet-0eca47f685a2ac041`, AZ `ap-northeast-2a` |
| 스토리지 | `vol-08be88937aad24bae` gp3 **20 GiB**(2026-11-03, `/` 19G 확인) |
| 키 페어 | `piku-dev-key` (ED25519, .pem) |
| 보안 그룹 | `launch-wizard-1` — 인바운드 HTTP 80·HTTPS 443 `0.0.0.0/0`, SSH 22 자택 IP `119.67.221.132/32`만. 아웃바운드 모든 트래픽 |
| IAM 역할 | `piku-ec2-role` — 인라인 `piku-images-prod-rw`만(버킷 하나 읽기·쓰기·삭제) |
| 이미지 | S3 `piku-images-prod`(비공개) → CloudFront `https://d1ubav6vby7ffr.cloudfront.net`(`EA6BITPSZC86H`, OAC) |
| DB | RDS `piku-db` — `piku-db.c96064ge22lf.ap-northeast-2.rds.amazonaws.com:3306`, DB `piku`, 계정 `piku_app`·`piku_ro` (4단계 표) |
| 크레딧 사양 | `standard` (변경 완료) |
| 서버 내부 | `apt upgrade` + 재부팅 완료, 스왑 2 GiB + fstab 등록 완료 |
| 설계 결정 | RDS / S3+CloudFront / Docker 배포 / 사양 확정 |

접속: `ssh -i piku-dev-key.pem ubuntu@52.78.99.83`
사무실에서 접속하려면 보안 그룹 인바운드에 SSH / 내 IP(사무실)를 한 줄 추가한다. 집 IP가 바뀌면 자택 줄도 고친다.

---

## 3. 남은 작업 (순서대로)

### 1단계. 계정 보안 (콘솔, 10분)
- [x] 루트 계정 MFA 등록 — 계정명 → 보안 자격 증명 → MFA 할당
- [x] IAM 사용자 `JungHwan` 생성 (AdministratorAccess, 콘솔 액세스) + MFA → 이후 로그인은 이 계정으로
- [x] AWS Budgets — 템플릿 "월별 비용 예산", $10, 이메일 알림

### 2단계. EC2 마무리 (콘솔, 20분)
- [x] 중지 → 작업 → 인스턴스 설정 → 인스턴스 유형 변경 → `t3.small` (무제한 모드 끈 채)
- [x] 탄력적 IP 할당 → 인스턴스에 연결 → `52.78.99.83` (할당만 하고 연결 안 하면 요금만 나감)
- [ ] 작업 → 인스턴스 설정 → 종료 방지 활성화 — **보류**(서버 세팅 후). 그 전까지 "인스턴스 종료(삭제)" 금지, 루트 볼륨이 "종료 시 삭제: 예"
- [x] 이름 태그 `piku-prod`
- [x] 볼륨 수정 20 GiB (콘솔, 줄일 수 없음·6시간 내 재수정 불가)
- [x] 인스턴스 시작 → SSH 확인(2026-11-03): vCPU 2, Mem 1.9Gi, Swap 2.0Gi, `/` 19G(사용 4.6G). 부팅 때 자동 확장돼 growpart 불필요
- [x] 보안 그룹 인바운드: HTTP 80, HTTPS 443 (`0.0.0.0/0`) 추가. SSH 22는 내 IP 유지, 아웃바운드는 "모든 트래픽" 유지(바꾸면 apt·docker pull·RDS가 막힘)

### 3단계. IAM 역할 (콘솔, 5분)
- [x] IAM → 역할 생성 → 신뢰 엔터티 EC2 → `AmazonS3FullAccess` → 이름 `piku-ec2-role` (2026-11-03)
- [x] EC2 → 작업 → 보안 → IAM 역할 수정 → 연결 (2026-11-03)
- [x] (5단계 후) 정책을 `piku-images-prod` 버킷으로 범위 축소 (2026-11-07, `piku-images-prod-rw`)

### 4단계. RDS (콘솔, 15분 + 생성 대기 10분) — 2026-11-04 완료
- [x] RDS → 데이터베이스 생성 → **전체 구성**(빠른 구성 아님) → MySQL **8.4.11** → 템플릿 프리 티어
- [x] `db.t4g.micro`, **gp2** 20 GiB(프리 티어는 gp2만), 자동 조정 최대 **50 GiB**(기본 1000이면 폭주 시 요금 폭탄), Single-AZ, `ap-northeast-2a`
- [x] 연결: "EC2 컴퓨팅 리소스에 연결" → `piku-prod`, 퍼블릭 액세스 **아니요**. 보안 그룹 `rds-ec2-2`(DB) ↔ `ec2-rds-2`(EC2)
- [x] 백업 보존 **1일**(무료 플랜 최대. 7일은 "exceeds the maximum available to free tier" 오류) → **유료 전환 후 7일로 수정**, 삭제 방지 ON, 마스터 암호 Secrets Manager
- [x] 향상된 모니터링·로그 내보내기·RDS 프록시·확장 지원 끔, Database Insights 표준
- [x] **파라미터 그룹**: 기본 `default.mysql8.4` 그대로 사용. 확인 결과 `time_zone=UTC`, `character_set_server=utf8mb4`, `collation_server=utf8mb4_0900_ai_ci`라 새로 만들지 않음(2026-11-04)
- [x] 확인: EC2에서 `mysql -h <엔드포인트> -u admin -p` → 8.4.11, DB `piku` 있음(초기 DB 이름으로 생성)
- [x] 계정 생성: `piku_app` = `piku.*`에 SELECT·INSERT·UPDATE·DELETE·CREATE·DROP·REFERENCES·INDEX·ALTER(Flyway용 DDL 포함), `piku_ro` = SELECT. `piku_app`으로 접속 확인(`piku_app@172.31.%`, `piku`)

| RDS | 값 |
|---|---|
| 식별자 | `piku-db` |
| 엔드포인트 | `piku-db.c96064ge22lf.ap-northeast-2.rds.amazonaws.com:3306` |
| 마스터 | `admin`, 암호는 Secrets Manager `rds!db-b5cf9e30-…` (콘솔 → 보안 암호 값 검색) |
| 앱 계정 | `piku_app`(앱), `piku_ro`(조회) — 암호는 비밀번호 관리자에만. 문서·채팅에 쓰지 않음 |

- 생성 중 실패 흔적: 첫 시도(백업 7일 오류)가 서브넷 `172.31.65.0/25`를 남겨 두 번째 자동 연결이 CIDR 충돌로 실패 → 생성 후 **작업 → EC2 연결 설정**으로 다시 연결. 쓰지 않는 보안 그룹(`rds-ec2-1`, `ec2-rds-1` 등)과 EC2에 붙은 `ec2-rds-1`, DB의 `default`는 정리 대상(요금 없음)
- EC2 IAM 역할에는 Secrets Manager 권한이 없다. 콘솔 "연결 단계" 스니펫(aws CLI + jq)은 EC2에서 안 됨

### 5단계. S3 + CloudFront (콘솔, 20분) — 2026-11-07 완료
- [x] S3 버킷 **`piku-images-prod`**, 서울, **글로벌 네임스페이스**(콘솔 기본값 "계정 리전 네임스페이스"를 고르면 이름 뒤에 `-<계정ID>-ap-northeast-2-an`이 붙는다), 퍼블릭 액세스 차단 전부 ON, 버전 관리 ON, SSE-S3, 객체 잠금 OFF
- [x] CORS는 **설정 안 함**(브라우저가 S3에 직접 올리지 않는다. 업로드는 `piku_api`가 IAM 역할로 PutObject)
- [x] CloudFront 배포 `piku-images`(ID `EA6BITPSZC86H`) → 원본 S3 `piku-images-prod.s3.ap-northeast-2.amazonaws.com`, 원본 경로 없음, "프라이빗 S3 버킷 액세스 허용"(OAC, 버킷 정책 자동), 권장 캐시, **WAF 없음**(월 $14), Pay-as-you-go
- [x] 도메인 **`https://d1ubav6vby7ffr.cloudfront.net`** → `.env.api`의 `MEDIA_BASE_URL`
- [x] 확인: 시험 이미지가 CloudFront로 200(image/jpeg), S3 직접 주소는 403
- [x] IAM 범위 축소: `piku-ec2-role`에 인라인 `piku-images-prod-rw`(`s3:PutObject·GetObject·DeleteObject` on `piku-images-prod/*`, `s3:ListBucket` on 버킷) 추가 → `AmazonS3FullAccess` 제거

### 6단계. Docker 이미지 (로컬) — 2026-11-07 코드 완료
- [x] Docker Desktop (Mac, arm64)
- [x] Spring API(`main` `02d19c4`): Dockerfile(`eclipse-temurin:25-jre`, 비root, 기본 프로필 prod) + `S3MediaStorage`(`piku.media.storage=local|s3`) + `application-prod.properties`. 샘플 V3는 `db/sample`로 옮겨 dev·통합 테스트에서만
- [x] admin(`main` `b35d733`)·shop(`main` `5584ffb`): `output: 'standalone'` + Dockerfile(포트 3100·3200). 쿠키 secure는 `COOKIE_SECURE=false`로 끌 수 있음(HTTPS 전 `http://IP` 운영용)
- [x] 확인(설계 세션): 이미지 3개 빌드, 컨테이너로 API `/api/admin/me` 401, admin `/login` 200·목업 안내 없음, shop `/`·`/store/setup`·`/online` 200. **prod 프로필로 빈 DB에 기동 → V1·V2만, 샘플 오리파 0개, `super`·`store` 생성**
- [x] 로컬에서 [배포/docker-compose.yml](배포/docker-compose.yml) + nginx 컨테이너로 3개 함께 띄워 확인(2026-11-07): api 401, 매장 주소 `/store` 200·`/online`·`/oripa` 404, IP로 오면 매장으로 302, 관리자 `/login` 200. 메모리 api 420MiB·admin 51MiB·store 50MiB
- [ ] **운영 이미지는 `--platform linux/amd64`로 빌드**(EC2는 x86_64, Mac은 arm64) → [배포/build-push.sh](배포/build-push.sh)가 한다. shop README에는 이 안내가 아직 없음
- [ ] S3 업로드는 EC2에서만 확인 가능(IAM 역할). 컨테이너에서 역할 자격 증명을 못 받으면 EC2 메타데이터 hop limit을 2로

### 7단계. 서버 Docker 세팅 (SSH, 20분) — 2026-11-07 완료
> 파일과 순서는 [배포/README.md](배포/README.md). 도메인 전에는 sslip.io 이름(`52-78-99-83.sslip.io`=매장, `admin.52-78-99-83.sslip.io`=관리자), `COOKIE_SECURE=false`.
- [x] Docker 29.9 + Compose v5.7, nginx 1.28 설치. `/opt/piku` (ubuntu 소유)
- [x] `/opt/piku/docker-compose.yml`, `deploy.sh`, `.env.api`·`.env.admin`·`.env.store`(600) 배치. 비밀 값은 서버에서 직접 입력
- [x] nginx `sites-available/piku.conf` + `snippets/piku-proxy.conf`, `default` 사이트 제거. IP로 오면 매장으로 302, 매장 주소는 `/store`만(온라인 404)
- [ ] nginx admin 블록 `allow/deny` — 매장·사무실 고정 IP 확정 후(주석으로 준비됨)
- [x] `X-Forwarded-For`는 `$remote_addr`로 덮어씀. API 로그에 사용자 IP(`ip=119.67.221.132`)가 찍히는 것 확인
- [x] EC2 메타데이터 홉 제한 2 → 컨테이너에서 IMDS 토큰·IAM 역할 사용 확인

### 8단계. 레지스트리 + 첫 배포 (30분) — 2026-11-07 완료
- [x] 로컬 `docker login ghcr.io`(classic 토큰 `write:packages`) → [배포/build-push.sh](배포/build-push.sh)와 같은 방식으로 amd64 이미지 3개 push: `piku-api:02d19c4`, `piku-admin:b35d733`, `piku-store:5584ffb` (+ `:latest`). 패키지는 **비공개**
- [x] 서버 `docker login ghcr.io`(같은 토큰) → `./deploy.sh` → 3개 running. api 345MiB·admin 41MiB·store 38MiB, 호스트 944Mi/1.9Gi
- [x] `/api/admin/me` 401, admin `/login` 200, store `/store/setup` 200 (서버 안·sslip.io 밖 모두)
- [x] 첫 기동 로그: `prod` 프로필, Flyway **V1·V2만**(샘플 없음), `super`·`store` 계정 생성
- [x] 브라우저: `super` 로그인 → 오리파 이미지 업로드 → S3 `store/2026/11/73aee512….webp` 생성, CloudFront로 200 → 매장 기기 추가 → `/store` 코드 입력 → 기기 등록(device=1)
- [ ] `.env.api`의 `ADMIN_SUPER_PASSWORD`·`ADMIN_STORE_PASSWORD` 두 줄 삭제(계정이 생겼으니 무시됨)
- [ ] 쓰고 난 GitHub 토큰은 90일 만료. 만료 전 재발급해 Mac·서버 `docker login` 다시

### 9단계. 도메인 + HTTPS (20분)
- [ ] 도메인 구매 — 고객사 명의 권장 (가비아/호스팅케이알, Route 53, Cloudflare 중 택1). 고객사 기존 도메인이 있으면 서브도메인만 추가
- [ ] DNS A 레코드: `admin` → 탄력적 IP, `store` → 탄력적 IP
- [ ] `nslookup admin.<도메인>`으로 전파 확인
- [ ] `sudo apt install -y certbot python3-certbot-nginx && sudo certbot --nginx -d admin.<도메인> -d store.<도메인>`

### 10단계. 배포 자동화 (GitHub Actions, 1시간)
- [ ] 워크플로우: push → 이미지 build → GHCR push → SSH로 서버 `docker compose pull && up -d`
- [ ] GitHub Secrets: SSH 키, 호스트
- [ ] 22번 포트: GitHub 러너 IP 허용 또는 SSM Session Manager로 대체

### 11단계. 운영 안정화
> 감시·알림 전체 설계는 [모니터링/설계.md](모니터링/설계.md)(2026-11-11, 구축 전). Slack 알림, 바깥 감시, 서버 감시 스크립트, 헬스 엔드포인트를 A~E단계로 나눴고, 아래 CloudWatch 경보는 그 C단계다.
- [ ] CloudWatch 경보: EC2 CPU 80%, 상태 검사 실패, RDS FreeableMemory → 항목·조건은 [모니터링/설계.md](모니터링/설계.md) C단계
- [ ] EC2 DLM 주간 스냅샷
- [ ] 운영 개시 전 **Free → Paid 플랜 전환** 또는 고객사 명의 계정으로 이전 (Free 플랜은 6개월/크레딧 소진 시 계정 종료)

---

## 4. 배포 파일

### Spring Boot `Dockerfile` (`piku_api`는 **Java 25**)
```dockerfile
FROM eclipse-temurin:25-jre
WORKDIR /app
COPY build/libs/*.jar app.jar
ENTRYPOINT ["java", "-Xms256m", "-Xmx512m", "-jar", "app.jar"]
```
`build/libs`에 `-plain.jar`가 같이 생기면 `COPY build/libs/piku_api-*[!n].jar` 대신 `bootJar`만 남기도록 `jar { enabled = false }`를 두거나 파일명을 지정한다.

### Next.js `Dockerfile` (`output: 'standalone'` 필요)
```dockerfile
FROM node:22-alpine AS build
WORKDIR /app
COPY package*.json ./
RUN npm ci
COPY . .
RUN npm run build

FROM node:22-alpine
WORKDIR /app
COPY --from=build /app/.next/standalone ./
COPY --from=build /app/.next/static ./.next/static
COPY --from=build /app/public ./public
ENV NODE_ENV=production HOSTNAME=0.0.0.0 PORT=3000
EXPOSE 3000
CMD ["node", "server.js"]
```
`piku_admin`은 `public/`이 비어 있다. 빈 폴더는 git에 남지 않으므로 `.gitkeep`을 두거나 그 `COPY` 줄을 뺀다.

### 서버 `/opt/piku/docker-compose.yml`
```yaml
services:
  api:
    image: ghcr.io/<org>/piku-api:latest
    env_file: .env.api
    ports: ["127.0.0.1:8080:8080"]   # nginx도 안 거침. 호스트 안에서 확인용
    restart: always
    mem_limit: 700m

  admin:
    image: ghcr.io/<org>/piku-admin:latest
    env_file: .env.admin             # PIKU_API_URL=http://api:8080
    ports: ["127.0.0.1:3100:3000"]
    depends_on: [api]
    restart: always
    mem_limit: 300m

  store:                             # 저장소 이름은 piku_shop
    image: ghcr.io/<org>/piku-store:latest
    env_file: .env.store             # PIKU_API_URL=http://api:8080
    ports: ["127.0.0.1:3200:3000"]
    depends_on: [api]
    restart: always
    mem_limit: 300m
```
포트를 `127.0.0.1`에 묶는 이유: Docker는 ufw를 우회해 `0.0.0.0`에 열린 포트를 그대로 내보낸다. 보안 그룹이 막더라도 이중으로.

### 운영 명령
```bash
cd /opt/piku
docker compose pull && docker compose up -d   # 배포
docker compose ps                              # 상태
docker compose logs -f api                     # 로그
```

---

## 5. 운영 DB 접근 방법

RDS는 퍼블릭 액세스 OFF + 보안 그룹(앱 서버 SG만 3306)으로 외부 직접 접속 불가. 로컬에서는 EC2 경유 SSH 터널 사용.

- **DBeaver/DataGrip**: Main 탭에 RDS 엔드포인트:3306, SSH 탭에 EC2 탄력적 IP / `ubuntu` / `piku-dev-key.pem`
- **터미널**: `ssh -i piku-dev-key.pem -N -L 3307:<RDS엔드포인트>:3306 ubuntu@<탄력적IP>` → `127.0.0.1:3307`
- 평소 조회는 `piku_ro`(읽기 전용) 계정 사용

---

## 6. 설계 결정 사항 및 근거

### 6-1. DB: RDS (EC2+Docker MySQL 대신)
| 비교 | EC2 + Docker | RDS (db.t4g.micro) |
|---|---|---|
| 월 비용 | 약 $13~16 | 약 $21 |
| 백업 / PITR | 직접 구성 | 자동 |
| 패치 / 장애 복구 | 직접 | AWS 관리 |

월 $6~10 차이로 백업·시점 복구·패치를 AWS에 위임. 고객사 운영 데이터이므로 사고 시 설명 가능성과 운영 공수 절감이 비용 차이보다 큼.

### 6-2. 이미지: S3 + CloudFront (EC2 디스크 대신)
- EC2 디스크는 인스턴스 교체·증설 시 이미지가 따라가지 않고, 앱 서버가 이미지 트래픽까지 받음
- **업로드 흐름은 지금 코드 그대로**: 브라우저 → admin 서버(`/api/store/media`) → `piku_api` `POST /api/admin/store/media` → `MediaStorage`. 운영에서는 `S3MediaStorage`(AWS SDK v2, EC2 IAM 역할로 인증)가 PutObject, 로컬은 `LocalDiskMediaStorage`. 10MB 이하라 서버 경유로 충분. Presigned URL 직접 업로드는 트래픽이 늘면 그때(설계 3.4)
- DB `media.storage_key`에는 키만: 지금 규칙 **`store/{yyyy}/{MM}/{uuid}.{확장자}`** 그대로. 화면 URL은 `MEDIA_BASE_URL`(CloudFront) + 키
- 허용 형식은 API의 `ImageProbe`가 정한다(png·jpeg·webp 등). 확장자는 실제 바이트로 판별

### 6-3. 배포: Docker (jar+systemd 대신)
- 서버에 JDK/Node 설치 불필요, 로컬·서버 환경 일치, 컨테이너별 `mem_limit`로 격리
- Docker 데몬이 systemd 서비스로 돌고 `restart: always`로 재부팅·장애 시 자동 복구
- 빌드는 반드시 로컬/CI에서 — 서버 build 시 메모리 부족
- 설계 3.4의 처음 안(산출물 scp + systemd 3개)은 2026-11-03에 이것으로 바꿨다(결정기록 9장). 비용은 Docker 학습(6단계)과 Dockerfile 3개. 배포 순서는 같다: `api` 먼저(기동 시 Flyway) → admin·store, 영업시간 밖에

### 6-4. 사양: 작게 시작, 모니터링 후 증설
| 리소스 | 시작 | 증설 기준 | 증설 대상 |
|---|---|---|---|
| EC2 | t3.small (2GB) | Swap used 500MB+ 지속, CPUCreditBalance 0 근처 | t3.medium |
| RDS | db.t4g.micro (1GB) | DatabaseConnections 40+, FreeableMemory 100MB 이하 | db.t4g.small |

증설은 5~10분이면 가능하므로 처음부터 크게 잡지 않음.

### 6-5. 계정 구조
- 루트는 MFA 걸고 봉인, 일상 작업은 IAM 사용자
- OS: `ubuntu`로 접속, 앱은 `/opt/piku`에 배치, 컨테이너로 실행 (홈 디렉터리에서 작업하지 않음)

---

## 7. 예상 월 비용 (서울 리전, 온디맨드)

| 항목 | 사양 | 월 비용 |
|---|---|---|
| EC2 | t3.small | 약 $19 |
| EBS | 20 GiB gp3 | 약 $2 |
| 퍼블릭 IPv4 (탄력적 IP) | 1개 | 약 $3.6 |
| RDS MySQL | db.t4g.micro | 약 $18 |
| RDS 스토리지 | 20 GiB (백업 포함) | 약 $3 |
| S3 + CloudFront | 이미지 | 약 $1~2 |
| 도메인 | .com 기준 | 연 $10~15 |
| **합계** | | **약 $47 / 월 (약 6~7만 원, VAT 별도)** |

- DB를 db.t4g.small로 증설 시 전체 약 $65
- 1년 예약 인스턴스 적용 시 20~30% 절감

---

## 8. 운영 주의사항

- **종료(Terminate) 금지** — 디스크까지 삭제됨. 끌 때는 **중지(Stop)**
- 탄력적 IP 연결 전까지는 중지 → 재시작 시 퍼블릭 IP 변경됨
- 스왑은 OOM 방지 버퍼이지 RAM이 아님
- 서버에서 `docker build`, `next build` 금지
- Free 플랜 계정은 운영용 부적합 — 운영 개시 전 Paid 플랜 전환 필수
- `.pem` 키 파일 = 서버 열쇠. 분실 시 재발급 불가, 유출 시 즉시 키 페어 교체
