# 배포 파일 (infrastructure.md 7·8단계)

> 첫 세팅이 끝난 뒤 **혼자 배포·로그 보기**는 [운영.md](운영.md).

서버 `piku-prod`(EC2, `52.78.99.83`)에 올리는 설정 초안이다. 실제 비밀 값은 여기에 없고, 서버의 `/opt/piku/.env.*`에만 둔다.

| 파일 | 서버 위치 | 내용 |
|---|---|---|
| `docker-compose.yml` | `/opt/piku/docker-compose.yml` | 컨테이너 3개(api·admin·store). 포트는 `127.0.0.1`에만 |
| `.env.api.example` | `/opt/piku/.env.api` (600) | RDS·JWT·첫 관리자 비밀번호·S3 |
| `.env.admin.example` | `/opt/piku/.env.admin` (600) | `PIKU_API_URL=http://api:8080`, `COOKIE_SECURE=false`(HTTPS 전) |
| `.env.store.example` | `/opt/piku/.env.store` (600) | 위와 같음 + `STORE_IDLE_SECONDS` |
| `deploy.sh` | `/opt/piku/deploy.sh` | 이미지 받기 → api 먼저 기동·401 확인 → admin·store |
| `nginx/piku-proxy.conf` | `/etc/nginx/snippets/piku-proxy.conf` | 공통 프록시 헤더(`X-Forwarded-For`를 실제 접속 IP로 덮어씀) |
| `nginx/piku.conf` | `/etc/nginx/sites-available/piku.conf` | 매장·관리자 server 블록 |
| `build-push.sh` | (로컬 Mac) | 이미지 3개를 `linux/amd64`로 빌드해 GHCR에 올림 |

## 주소 (도메인 전)

도메인이 없으니 [sslip.io](https://sslip.io)의 이름으로 매장·관리자를 나눈다. `52-78-99-83.sslip.io`는 DNS 설정 없이 `52.78.99.83`으로 풀린다.

| 화면 | 주소 |
|---|---|
| 매장(태블릿) | `http://52-78-99-83.sslip.io/store` (IP로 들어와도 여기로 보냄) |
| 관리자 | `http://admin.52-78-99-83.sslip.io` |

매장 주소에서는 `/store`만 열고 온라인 화면(목업)은 404다. HTTPS 전이라 `.env.admin`·`.env.store`에 `COOKIE_SECURE=false`가 있어야 로그인·기기 등록이 된다.

## 순서

### 1. 로컬: 이미지 올리기
```bash
docker login ghcr.io -u trustonlyyou        # 비밀번호 자리에 write:packages 권한 GitHub 토큰(classic)
cd ~/project/piku-project/docs/1.인프라/배포
./build-push.sh                              # api(테스트 포함)·admin·store, 각 :latest와 :<커밋>
```
에뮬레이션(amd64)이라 Next 두 개는 각 몇 분 걸린다.

### 2. 서버: Docker·nginx 설치 (처음 한 번)
```bash
ssh -i piku-dev-key.pem ubuntu@52.78.99.83
curl -fsSL https://get.docker.com | sudo sh
sudo usermod -aG docker ubuntu && exit       # 다시 접속해야 docker 그룹이 적용된다
```
```bash
ssh -i piku-dev-key.pem ubuntu@52.78.99.83
sudo apt install -y nginx
sudo mkdir -p /opt/piku && sudo chown ubuntu:ubuntu /opt/piku
docker login ghcr.io -u trustonlyyou         # read:packages 권한 토큰
```

### 3. 서버: 파일 올리기 (로컬 Mac에서)
```bash
cd ~/project/piku-project/docs/1.인프라/배포
scp -i <pem 경로> docker-compose.yml deploy.sh .env.*.example ubuntu@52.78.99.83:/opt/piku/
scp -i <pem 경로> nginx/piku-proxy.conf nginx/piku.conf ubuntu@52.78.99.83:/tmp/
```
서버에서:
```bash
cd /opt/piku
for f in api admin store; do cp .env.$f.example .env.$f; done
chmod 600 .env.* && nano .env.api            # DB_PASSWORD, JWT_SECRET, ADMIN_*_PASSWORD 채우기
sudo mv /tmp/piku-proxy.conf /etc/nginx/snippets/
sudo mv /tmp/piku.conf /etc/nginx/sites-available/
sudo ln -sf /etc/nginx/sites-available/piku.conf /etc/nginx/sites-enabled/
sudo rm -f /etc/nginx/sites-enabled/default
sudo nginx -t && sudo systemctl reload nginx
```

### 4. 서버: 컨테이너가 IAM 역할을 쓸 수 있는지 (처음 한 번)
EC2는 IMDSv2 필수라, 메타데이터 hop limit이 1이면 **컨테이너 안에서 역할 자격 증명을 못 받아 이미지 업로드가 실패**한다. 로컬 Mac 터미널(AWS CLI가 있으면)이나 콘솔에서 2로:
- 콘솔: EC2 → `piku-prod` → 작업 → 인스턴스 설정 → **인스턴스 메타데이터 옵션 수정** → 응답 홉 제한 **2**
- CLI: `aws ec2 modify-instance-metadata-options --instance-id i-02ec1e9aa3e7da743 --http-put-response-hop-limit 2 --http-tokens required --region ap-northeast-2`

### 5. 서버: 배포
```bash
cd /opt/piku && ./deploy.sh
docker compose logs api | grep -i flyway      # 첫 배포: V1·V2만 적용(샘플 V3 없음)
```
`deploy.sh` 끝에 `admin /login 200`, `store /store/setup 200`이 나오면 브라우저로 위 주소를 연다.

### 6. 확인 (설계 9장 리허설의 운영판)
- 관리자 `super` 로그인 → 오리파 등록에서 **이미지 업로드** → 이미지 주소가 `https://d1ubav6vby7ffr.cloudfront.net/store/…`로 보이는지 (S3·IAM·hop limit 확인)
- 매장 기기 추가 → 태블릿(또는 휴대폰)에서 매장 주소 → 코드 입력 → 고객 로그인 → 뽑기
- 첫 배포 뒤 `.env.api`의 `ADMIN_*_PASSWORD` 두 줄은 지워도 된다(계정이 이미 있으면 무시됨)

## 다시 배포할 때
```bash
# 로컬
./build-push.sh admin          # 바뀐 것만
# 서버
cd /opt/piku && ./deploy.sh admin
```
되돌리기: `ADMIN_TAG=<이전 커밋> ./deploy.sh admin`

## 도메인이 생기면
1. DNS A 레코드 `<도메인>`, `admin.<도메인>` → `52.78.99.83`
2. `piku.conf`의 `server_name` 두 줄을 바꾸고, 기본 서버의 `return 302 …`를 `return 444;`로
3. `sudo apt install -y certbot python3-certbot-nginx && sudo certbot --nginx -d <도메인> -d admin.<도메인>`
4. `.env.admin`·`.env.store`의 `COOKIE_SECURE=false` 줄 삭제 → `docker compose up -d admin store`
5. 관리자 IP 제한: `piku.conf` admin 블록의 `allow … deny all;` 주석 해제(매장·사무실 고정 IP)
