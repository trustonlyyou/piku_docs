#!/usr/bin/env bash
# 서버(/opt/piku)에서 실행: 컨테이너 로그와 웹 서버 접근 로그를 날짜별 파일로 ~/log-backup/daily/ 에 쌓는다.
# 매일 한 번 cron으로 돌고(crontab -l 참고), deploy.sh가 배포 직전에도 부른다(배포하면 컨테이너 로그가 사라지므로).
# - 복사만 한다. 원래 로그와 컨테이너는 건드리지 않는다. 여러 번 돌려도 같은 결과(이미 있는 날짜는 더 큰 쪽만 남김).
# - 파일 이름: <서비스>-<한국 날짜>-<컨테이너 id 앞 8자>.log. 같은 날 배포로 컨테이너가 바뀌면 파일이 둘이 된다.
# - api 줄은 원문 그대로(줄 안의 시각은 UTC). admin·store는 줄에 시각이 없어 도커가 붙인 시각(UTC)을 앞에 둔다.
# - 지우지 않는다. 하루 1~2MB씩 늘어난다(디스크 20GiB).
set -euo pipefail
cd "$(dirname "$0")"
B="${LOG_BACKUP_DIR:-$HOME/log-backup/daily}"
mkdir -p "$B/api" "$B/admin" "$B/store" "$B/nginx"

for s in api admin store; do
  c=$(docker compose ps -q "$s" 2>/dev/null || true)
  [ -n "$c" ] || continue
  docker compose logs --no-log-prefix -t "$s" 2>&1 | python3 -c '
import os, re, sys
from datetime import datetime, timedelta
out, svc, cid = sys.argv[1], sys.argv[2], sys.argv[3][:8]
pat = re.compile(r"^(\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2})\.\d+Z ")
days, day = {}, None
for line in sys.stdin.buffer:
    text = line.decode("utf-8", "replace")
    m = pat.match(text)
    if m:
        day = (datetime.strptime(m[1], "%Y-%m-%dT%H:%M:%S") + timedelta(hours=9)).strftime("%Y-%m-%d")
        if svc == "api":
            text = text[m.end():]
    if day is None:
        continue
    days.setdefault(day, []).append(text)
for day, lines in days.items():
    path = os.path.join(out, svc, f"{svc}-{day}-{cid}.log")
    data = "".join(lines).encode("utf-8")
    # 로그 한도(30MB)로 앞부분이 잘린 날은 예전에 떠 둔 더 큰 파일을 남긴다
    if os.path.exists(path) and os.path.getsize(path) >= len(data):
        continue
    with open(path + ".tmp", "wb") as f:
        f.write(data)
    os.replace(path + ".tmp", path)
' "$B" "$s" "$c"
done

# 웹 서버 접근 로그: 하루가 끝난 파일만(쓰는 중인 access.log는 빼고). 그 파일의 첫 줄 시각(UTC)으로 이름을 붙인다
# (서버가 자정 전후에 파일을 넘기므로 날짜만으로는 이름이 겹칠 수 있다)
for f in /var/log/nginx/access.log.*; do
  [ -e "$f" ] || continue
  raw=$({ sudo zcat -f "$f" 2>/dev/null || true; } | head -1 | sed -E 's/^[^[]*\[([0-9]{2})\/([A-Za-z]{3})\/([0-9]{4}):([0-9]{2}):([0-9]{2}).*/\1 \2 \3 \4:\5/')
  first=$(date -d "$raw" +%F_%H%M 2>/dev/null || true)
  [ -n "$first" ] || continue
  ext=log; case "$f" in *.gz) ext=log.gz ;; esac
  dst="$B/nginx/access-${first}부터.$ext"
  if [ ! -e "$dst" ] || [ "$(sudo stat -c %s "$f")" -gt "$(stat -c %s "$dst")" ]; then
    sudo cat "$f" > "$dst.tmp" && mv "$dst.tmp" "$dst"
  fi
  # 같은 구간의 압축 전 파일이 남아 있으면 지운다(압축본이 생긴 뒤)
  if [ "$ext" = log.gz ]; then rm -f "$B/nginx/access-${first}부터.log"; fi
done

chmod -R go-rwx "$(dirname "$B")"
echo "$(date -u '+%F %T')Z 백업 완료: $(find "$B" -type f | wc -l)개 파일, $(du -sh "$B" | cut -f1)" >> "$(dirname "$B")/backup.log"
