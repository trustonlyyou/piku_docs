#!/usr/bin/env bash
# 운영 DB의 추첨 기록을 읽기 전용으로 내보낸다(제출·검증용). Mac에서 실행한다.
#   ./export-draw-records.sh
# 결과: docs/제출자료/추첨기록_<날짜_시각>/ 아래 CSV(엑셀에서 열림)와 요약, 파일 지문(SHA256SUMS.txt)
# - 서버(/opt/piku/.env.api)의 DB 계정을 서버 안에서만 쓴다. 비밀번호는 화면·파일에 남지 않는다.
# - SELECT만 한다(세션을 읽기 전용으로 건다). 운영 데이터는 바뀌지 않는다.
# - 손님은 번호(customer_id)로만 나간다. 닉네임·연락처는 내보내지 않는다.
# - 쿠지의 아직 안 뽑힌 번호에 든 상품은 내보내지 않는다(파일이 새면 남은 당첨 번호가 드러나므로).
set -euo pipefail

KEY="${PIKU_PEM:-$HOME/project/piku-project/AWS/piku-dev/piku-dev-key.pem}"
SERVER="${PIKU_SERVER:-ubuntu@52.78.99.83}"
DOCS="$(cd "$(dirname "$0")/../.." && pwd)"

remote_script() {
  cat <<'REMOTE'
set -euo pipefail
ENV_FILE="${ENV_FILE:-/opt/piku/.env.api}"
# docker env_file 형식이라 source 하지 않고 줄에서 값을 읽는다(DB_URL의 & 때문에)
val() { local v; v=$(grep -m1 "^$1=" "$ENV_FILE" | cut -d= -f2-); v=${v%$'\r'}; v=${v#\"}; v=${v%\"}; printf '%s' "$v"; }
url=$(val DB_URL); user=$(val DB_USERNAME); MYSQL_PWD=$(val DB_PASSWORD); export MYSQL_PWD
hp=${url#jdbc:mysql://}; hp=${hp%%\?*}; hostport=${hp%%/*}; db=${hp##*/}
host=${hostport%%:*}; port=3306; case "$hostport" in *:*) port=${hostport##*:} ;; esac
out=$(mktemp -d); trap 'rm -rf "$out"' EXIT
q() { mysql -h "$host" -P "$port" -u "$user" --batch --default-character-set=utf8mb4 "$db" \
        -e "SET SESSION TRANSACTION READ ONLY; $2" > "$out/$1"; }
KST="INTERVAL 9 HOUR"

q 01_오리파별_등급집계.tsv "
SELECT o.id AS 오리파번호, o.kind AS 종류, o.title AS 이름, o.status AS 상태, IF(o.blind, 'Y', 'N') AS 블라인드,
       p.rank_code AS 등급, p.name AS 상품, p.total AS 등록수량, p.remaining AS 남은수량,
       (SELECT COUNT(*) FROM store_draw_items i WHERE i.prize_id = p.id) AS 뽑힌수,
       p.total - p.remaining - (SELECT COUNT(*) FROM store_draw_items i WHERE i.prize_id = p.id) AS 차이
FROM store_oripa_prizes p JOIN store_oripas o ON o.id = p.oripa_id
WHERE o.kind IN ('ORIPA', 'KUJI') AND o.status <> 'DRAFT'
ORDER BY o.id, p.sort_order, p.id"

q 02_뽑기내역.tsv "
SELECT DATE_FORMAT(DATE_ADD(d.created_at, $KST), '%Y-%m-%d %H:%i:%s') AS 뽑은시각_한국, o.id AS 오리파번호, o.kind AS 종류, o.title AS 이름,
       d.id AS 뽑기번호, d.customer_id AS 손님번호, d.device_id AS 기기번호, d.draw_count AS 한번에뽑은수, d.points_used AS 쓴포인트,
       i.id AS 상품기록번호, i.ticket_number AS 쿠지번호, i.rank_code AS 등급, i.name AS 상품
FROM store_draw_items i JOIN store_draws d ON d.id = i.draw_id JOIN store_oripas o ON o.id = d.oripa_id
WHERE o.kind IN ('ORIPA', 'KUJI')
ORDER BY d.created_at, d.id, LENGTH(i.id), i.id"

q 03_쿠지_번호판.tsv "
SELECT t.oripa_id AS 오리파번호, o.title AS 이름, t.number AS 번호, t.status AS 상태,
       CASE WHEN t.status = 'TAKEN' THEN p.rank_code END AS 등급,
       CASE WHEN t.status = 'TAKEN' THEN DATE_FORMAT(DATE_ADD(t.taken_at, $KST), '%Y-%m-%d %H:%i:%s') END AS 뽑은시각_한국,
       t.draw_id AS 뽑기번호
FROM store_kuji_tickets t JOIN store_oripas o ON o.id = t.oripa_id
LEFT JOIN store_oripa_prizes p ON p.id = t.prize_id AND t.status = 'TAKEN'
ORDER BY t.oripa_id, t.number"

q 04_쿠지도전_단계기록.tsv "
SELECT DATE_FORMAT(DATE_ADD(s.created_at, $KST), '%Y-%m-%d %H:%i:%s') AS 연시각_한국, r.oripa_id AS 게임번호, o.title AS 이름,
       s.draw_id AS 판번호, r.customer_id AS 손님번호, s.device_id AS 기기번호, s.stage AS 단계,
       s.picked_side AS 손님이고른쪽, s.win_side AS 서버가정한통과쪽, IF(s.passed, 'Y', 'N') AS 통과
FROM store_challenge_steps s JOIN store_challenge_runs r ON r.draw_id = s.draw_id JOIN store_oripas o ON o.id = r.oripa_id
ORDER BY s.created_at, s.draw_id, s.stage"

q 05_쿠지도전_판기록.tsv "
SELECT DATE_FORMAT(DATE_ADD(r.created_at, $KST), '%Y-%m-%d %H:%i:%s') AS 시작시각_한국, r.oripa_id AS 게임번호, o.title AS 이름,
       r.draw_id AS 판번호, r.customer_id AS 손님번호, r.status AS 결과, r.cleared_stage AS 통과한단계,
       r.reward_stage AS 보상단계, r.reward_kind AS 보상종류, r.reward_points AS 보상포인트, IF(r.item_replaced, 'Y', 'N') AS 상품대신포인트,
       DATE_FORMAT(DATE_ADD(r.ended_at, $KST), '%Y-%m-%d %H:%i:%s') AS 끝난시각_한국
FROM store_challenge_runs r JOIN store_oripas o ON o.id = r.oripa_id
ORDER BY r.created_at, r.draw_id"

q 06_쿠지도전_단계별_집계.tsv "
SELECT s.stage AS 단계, COUNT(*) AS 연횟수, SUM(s.passed) AS 통과, COUNT(*) - SUM(s.passed) AS 꽝,
       ROUND(100 * SUM(s.passed) / COUNT(*), 1) AS 통과율_퍼센트,
       SUM(s.picked_side = 'LEFT') AS 손님이왼쪽고름, SUM(s.win_side = 'LEFT') AS 통과쪽이왼쪽
FROM store_challenge_steps s GROUP BY s.stage WITH ROLLUP"

q 00_요약.tsv "
SELECT '내보낸 시각(한국)' AS 항목, DATE_FORMAT(DATE_ADD(UTC_TIMESTAMP(), $KST), '%Y-%m-%d %H:%i:%s') AS 값
UNION ALL SELECT 'DB 버전(Flyway)', (SELECT MAX(CAST(version AS UNSIGNED)) FROM flyway_schema_history WHERE success = 1)
UNION ALL SELECT '오리파 수(임시 저장 제외)', (SELECT COUNT(*) FROM store_oripas WHERE kind = 'ORIPA' AND status <> 'DRAFT')
UNION ALL SELECT '쿠지 수(임시 저장 제외)', (SELECT COUNT(*) FROM store_oripas WHERE kind = 'KUJI' AND status <> 'DRAFT')
UNION ALL SELECT '쿠지 도전 게임 수(임시 저장 제외)', (SELECT COUNT(*) FROM store_oripas WHERE kind = 'CHALLENGE' AND status <> 'DRAFT')
UNION ALL SELECT '뽑기 횟수(오리파·쿠지, 결제 단위)', (SELECT COUNT(*) FROM store_draws d JOIN store_oripas o ON o.id = d.oripa_id WHERE o.kind IN ('ORIPA', 'KUJI'))
UNION ALL SELECT '뽑힌 상품 수(오리파·쿠지)', (SELECT COUNT(*) FROM store_draw_items i JOIN store_draws d ON d.id = i.draw_id JOIN store_oripas o ON o.id = d.oripa_id WHERE o.kind IN ('ORIPA', 'KUJI'))
UNION ALL SELECT '뽑은 손님 수(오리파·쿠지)', (SELECT COUNT(DISTINCT d.customer_id) FROM store_draws d JOIN store_oripas o ON o.id = d.oripa_id WHERE o.kind IN ('ORIPA', 'KUJI'))
UNION ALL SELECT '등록수량 - 남은수량 - 뽑힌수가 0이 아닌 상품 수(0이어야 함)', (SELECT COUNT(*) FROM store_oripa_prizes p JOIN store_oripas o ON o.id = p.oripa_id WHERE o.kind IN ('ORIPA', 'KUJI') AND p.total - p.remaining <> (SELECT COUNT(*) FROM store_draw_items i WHERE i.prize_id = p.id))
UNION ALL SELECT '쿠지 도전 판 수', (SELECT COUNT(*) FROM store_challenge_runs)
UNION ALL SELECT '쿠지 도전 연 횟수', (SELECT COUNT(*) FROM store_challenge_steps)
UNION ALL SELECT '쿠지 도전 통과 횟수', (SELECT COALESCE(SUM(passed), 0) FROM store_challenge_steps)"

if command -v docker >/dev/null 2>&1 && [ -f /opt/piku/docker-compose.yml ]; then
  ( cd /opt/piku
    for s in api admin store; do
      c=$(docker compose ps -q "$s")
      printf '%s\t%s\t%s\n' "$s" "$(docker inspect --format '{{index .RepoDigests 0}}' "$(docker inspect --format '{{.Image}}' "$c")")" \
        "$(docker inspect --format '{{.State.StartedAt}}' "$c")"
    done ) > "$out/07_운영_프로그램_식별값.tsv"
  sed -i '1i 서비스\t이미지 식별값\t시작 시각(UTC)' "$out/07_운영_프로그램_식별값.tsv"
fi
tar -C "$out" -cf - .
REMOTE
}

if [ "${1:-}" = "--remote-script" ]; then remote_script; exit 0; fi

OUT="$DOCS/제출자료/추첨기록_$(date +%Y%m%d_%H%M%S)"
mkdir -p "$OUT"
echo "운영 서버에서 추첨 기록을 읽는 중…"
remote_script | ssh -o ConnectTimeout=15 -i "$KEY" "$SERVER" 'bash -s' | tar -x -C "$OUT"

# 엑셀에서 한글이 깨지지 않게 CSV(UTF-8 BOM)로 바꾼다
python3 - "$OUT" <<'PY'
import csv, glob, io, os, sys
out = sys.argv[1]
for tsv in sorted(glob.glob(os.path.join(out, '*.tsv'))):
    with io.open(tsv, encoding='utf-8', newline='') as f:
        rows = [['' if c == 'NULL' else c for c in line.rstrip('\n').split('\t')] for line in f]
    with io.open(tsv[:-4] + '.csv', 'w', encoding='utf-8-sig', newline='') as f:
        csv.writer(f).writerows(rows)
    os.remove(tsv)
PY
( cd "$OUT" && shasum -a 256 *.csv > SHA256SUMS.txt )

echo
echo "== 요약"
python3 - "$OUT/00_요약.csv" <<'PY'
import csv, io, sys
for r in list(csv.reader(io.open(sys.argv[1], encoding='utf-8-sig')))[1:]:
    print(f"  {r[0]}: {r[1]}")
PY
echo
echo "저장한 곳: $OUT"
ls -1 "$OUT" | sed 's/^/  /'
