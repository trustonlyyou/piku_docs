# 인프라 환경 정리

> 작성일: 2026-10-30 (v2 — Docker 배포 방식으로 갱신)
> 대상: 오라파(카드 뽑기) 오프라인 매장 서비스
> 상태: 1차 설계 확정, EC2 1대 기본 세팅 완료, 나머지 구축 진행 중
> 갱신: 2026-11-03 — 1단계(계정 보안) 완료, 2단계(EC2 마무리) 완료(종료 방지만 보류), 3단계 IAM 역할 연결 완료(범위 축소는 5단계 후)

---

## 1. 전체 구성

```
                      ┌──────────────────────────────────────────────┐
                      │          AWS ap-northeast-2 (서울)            │
                      │                                              │
 [관리자 사이트] ─────▶│  EC2 (t3.small, Ubuntu 26.04)                 │
 [매장 화면]     ─────▶│   ├─ nginx (호스트 설치, 80/443 분기)          │
                      │   └─ Docker Compose                          │
                      │        ├─ piku-api    (Spring Boot, :8080)    │
                      │        ├─ piku-admin  (Next.js, :3000)        │
                      │        └─ piku-store  (Next.js, :3001)        │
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
| 이미지 저장 | S3 + CloudFront | 관리자 업로드 이미지, Presigned URL |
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
| IAM 역할 | `piku-ec2-role` (`AmazonS3FullAccess`, 버킷 생성 후 범위 축소 예정) |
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
- [ ] (5단계 후) 정책을 `piku-images-prod` 버킷으로 범위 축소

### 4단계. RDS (콘솔, 15분 + 생성 대기 10분)
- [ ] RDS → 데이터베이스 생성 → 표준 생성 → MySQL 8.x → 템플릿 프리 티어(없으면 개발/테스트)
- [ ] `db.t4g.micro`, gp3 20 GiB, Single-AZ
- [ ] 연결: "EC2 컴퓨팅 리소스에 연결" → piku 인스턴스 (SG 자동), 퍼블릭 액세스 **아니요**
- [ ] 백업 보존 7일, 삭제 방지 ON, 마스터 암호 Secrets Manager 관리
- [ ] 확인: `sudo apt install -y mysql-client && mysql -h <엔드포인트> -u admin -p`
- [ ] 계정 생성
  ```sql
  CREATE USER 'piku_app'@'172.31.%' IDENTIFIED BY '...';
  GRANT SELECT, INSERT, UPDATE, DELETE ON piku.* TO 'piku_app'@'172.31.%';
  CREATE USER 'piku_ro'@'172.31.%' IDENTIFIED BY '...';
  GRANT SELECT ON piku.* TO 'piku_ro'@'172.31.%';
  ```

### 5단계. S3 + CloudFront (콘솔, 20분)
- [ ] S3 버킷 `piku-images-prod`, 서울, 퍼블릭 액세스 차단 전부 ON
- [ ] 권한 → CORS: 관리자 도메인에서 `PUT` 허용
- [ ] CloudFront 배포 생성 → 원본 S3 → OAC 생성 → 안내되는 버킷 정책 적용
- [ ] 3단계 IAM 정책 범위 축소

### 6단계. Docker 로컬 학습 (로컬, 2~3일)
- [ ] Docker Desktop 설치
- [ ] Spring API: Dockerfile 추가 → `./gradlew bootJar && docker build -t piku-api . && docker run -p 8080:8080 piku-api`
- [ ] Next.js: `next.config.js`에 `output: 'standalone'` + Dockerfile → 동일 확인
- [ ] 로컬 `docker-compose.yml`로 3개 `docker compose up`

### 7단계. 서버 Docker 세팅 (SSH, 20분)
- [ ] 설치
  ```bash
  curl -fsSL https://get.docker.com | sudo sh
  sudo usermod -aG docker ubuntu     # 재접속 필요
  sudo apt install -y nginx
  sudo mkdir -p /opt/piku && sudo chown ubuntu:ubuntu /opt/piku
  ```
- [ ] `/opt/piku/docker-compose.yml`, `.env.api`, `.env.admin`, `.env.store` 배치
- [ ] `.env.api`에 RDS 엔드포인트 + `piku_app` 계정
- [ ] nginx: `admin.<도메인>` → :3000, `store.<도메인>` → :3001, `/api` → :8080 (도메인 전에는 IP 기준 location 분기)

### 8단계. 레지스트리 + 첫 배포 (30분)
- [ ] 로컬 `docker login ghcr.io` → 이미지 3개 build & push (`ghcr.io/<org>/piku-{api,admin,store}:latest`)
- [ ] 서버 `docker login ghcr.io` (읽기 토큰) → `cd /opt/piku && docker compose pull && docker compose up -d`
- [ ] `docker compose ps` 3개 running, `curl localhost:8080/actuator/health`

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
- [ ] CloudWatch 경보: EC2 CPU 80%, 상태 검사 실패, RDS FreeableMemory
- [ ] EC2 DLM 주간 스냅샷
- [ ] 운영 개시 전 **Free → Paid 플랜 전환** 또는 고객사 명의 계정으로 이전 (Free 플랜은 6개월/크레딧 소진 시 계정 종료)

---

## 4. 배포 파일

### Spring Boot `Dockerfile`
```dockerfile
FROM eclipse-temurin:17-jre
WORKDIR /app
COPY build/libs/*.jar app.jar
ENTRYPOINT ["java", "-Xms256m", "-Xmx512m", "-jar", "app.jar"]
```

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
EXPOSE 3000
CMD ["node", "server.js"]
```

### 서버 `/opt/piku/docker-compose.yml`
```yaml
services:
  api:
    image: ghcr.io/<org>/piku-api:latest
    env_file: .env.api
    ports: ["8080:8080"]
    restart: always
    mem_limit: 700m

  admin:
    image: ghcr.io/<org>/piku-admin:latest
    env_file: .env.admin
    ports: ["3000:3000"]
    restart: always
    mem_limit: 300m

  store:
    image: ghcr.io/<org>/piku-store:latest
    env_file: .env.store
    ports: ["3001:3000"]
    restart: always
    mem_limit: 300m
```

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
- Presigned URL: API는 URL만 발급, 브라우저가 S3에 직접 PUT → 서버 부하 없음
- DB에는 S3 키만 저장 (`orapa/{gameId}/{uuid}.webp`)
- 허용 contentType: `image/png`, `image/jpeg`, `image/webp`

### 6-3. 배포: Docker (jar+systemd 대신)
- 서버에 JDK/Node 설치 불필요, 로컬·서버 환경 일치, 컨테이너별 `mem_limit`로 격리
- Docker 데몬이 systemd 서비스로 돌고 `restart: always`로 재부팅·장애 시 자동 복구
- 빌드는 반드시 로컬/CI에서 — 서버 build 시 메모리 부족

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
