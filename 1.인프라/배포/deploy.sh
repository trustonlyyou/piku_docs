#!/usr/bin/env bash
# 서버(/opt/piku)에서 실행: 새 이미지를 받아 api → admin·store 순서로 바꾼다. 매장 영업시간 밖에.
# 사용: ./deploy.sh            (셋 다)
#       ./deploy.sh admin      (그것만)
# 특정 버전으로: API_TAG=1a2b3c4 ./deploy.sh api   (build-push.sh가 커밋 해시 태그도 올린다)
set -euo pipefail
cd "$(dirname "$0")"

services=("$@"); [ ${#services[@]} -eq 0 ] && services=(api admin store)

# 컨테이너를 새로 만들면 이전 로그가 사라진다. 배포 전에 날짜별로 떠 둔다(~/log-backup/daily). 건너뛰려면 SKIP_LOG_BACKUP=1
if [ "${SKIP_LOG_BACKUP:-}" != 1 ]; then
  ./log-backup.sh || { echo "로그 백업에 실패해 배포를 멈춘다. 원인을 보고 다시 하거나 SKIP_LOG_BACKUP=1 로 건너뛴다"; exit 1; }
fi

docker compose pull "${services[@]}"

if printf '%s\n' "${services[@]}" | grep -qx api; then
  # api가 먼저: 기동 때 Flyway가 DB를 바꾼다. 뜰 때까지 기다린 뒤 나머지를 바꾼다
  docker compose up -d api
  echo -n "api 기동 대기"
  for _ in $(seq 1 60); do
    code=$(curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:8080/api/admin/me || true)
    [ "$code" = 401 ] && { echo " → 401 정상"; break; }
    echo -n "."; sleep 2
  done
  [ "$code" = 401 ] || { echo; echo "api가 2분 안에 뜨지 않았다. docker compose logs --tail=100 api 확인"; exit 1; }
fi

rest=()
for s in "${services[@]}"; do [ "$s" != api ] && rest+=("$s"); done
[ ${#rest[@]} -gt 0 ] && docker compose up -d "${rest[@]}"

sleep 3
docker compose ps
curl -s -o /dev/null -w "admin /login %{http_code}\n" http://127.0.0.1:3100/login || true
curl -s -o /dev/null -w "store /store/setup %{http_code}\n" http://127.0.0.1:3200/store/setup || true
# 쓰지 않는 옛 이미지 정리(디스크 20GiB)
docker image prune -f >/dev/null
