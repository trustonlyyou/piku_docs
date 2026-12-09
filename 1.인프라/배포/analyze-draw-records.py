#!/usr/bin/env python3
"""export-draw-records.sh가 내보낸 추첨 기록을 통계로 검증한다. 표준 라이브러리만 쓴다.

    python3 analyze-draw-records.py <추첨기록 폴더>

결과: 그 폴더에 '통계검증_결과.md'와 '08_손님별_검증.csv'를 쓴다.

검증 방법(오리파·쿠지):
  기록을 뽑힌 순서대로 다시 따라간다. 한 장을 뽑기 직전에 남은 구성이 (등급 r: n_r장, 전체 N장)이면
  규칙대로일 때 등급 r이 나올 확률은 n_r / N 이다. 실제로 나온 횟수 O, 확률의 합 E, 분산의 합 V = Σ p(1-p)를
  모아 z = (O - E) / √V 를 본다. 규칙대로면 z는 평균 0, 표준편차 1 근처에 흩어진다(|z| > 2는 약 5%, |z| > 3은 약 0.3%).
  쿠지는 번호표가 미리 섞여 있고 손님이 번호를 고르지만, 손님은 번호 안을 모르므로 같은 계산이 성립한다.
"""
import csv
import io
import math
import os
import sys
from collections import defaultdict

RANKS = ['FIRST', 'SECOND', 'THIRD', 'FOURTH', 'FIFTH', 'SIXTH', 'SEVENTH', 'EIGHTH', 'NINTH', 'TENTH']
RANK_KO = {'LAST_ONE': '라스트 원', 'FIRST': '1등', 'SECOND': '2등', 'THIRD': '3등', 'FOURTH': '4등', 'FIFTH': '5등',
           'SIXTH': '6등', 'SEVENTH': '7등', 'EIGHTH': '8등', 'NINTH': '9등', 'TENTH': '10등'}
KIND_KO = {'ORIPA': '오리파', 'KUJI': '쿠지'}


def read(folder, prefix):
    name = next(f for f in sorted(os.listdir(folder)) if f.startswith(prefix) and f.endswith('.csv'))
    with io.open(os.path.join(folder, name), encoding='utf-8-sig', newline='') as f:
        return list(csv.DictReader(f))


def p_two_sided(z):
    return math.erfc(abs(z) / math.sqrt(2))


def p_chi2(x, df):
    """카이제곱 오른쪽 꼬리 확률 (Wilson–Hilferty 근사)"""
    if df <= 0:
        return float('nan')
    z = ((x / df) ** (1 / 3) - (1 - 2 / (9 * df))) / math.sqrt(2 / (9 * df))
    return 0.5 * math.erfc(z / math.sqrt(2))


def p_binom_two_sided(k, n, p=0.5):
    if n == 0:
        return float('nan')
    probs = [math.comb(n, i) * p ** i * (1 - p) ** (n - i) for i in range(n + 1)]
    return min(1.0, sum(q for q in probs if q <= probs[k] * (1 + 1e-9)))


def p_pois_two_sided(o, e):
    """드문 사건(기대가 작을 때): 포아송 근사. 벗어난 쪽 꼬리 확률의 두 배(최대 1)"""
    if e <= 0:
        return float('nan')
    term, cdf = math.exp(-e), 0.0
    for i in range(o + 1):
        cdf += term
        term *= e / (i + 1)
    lower = cdf                                  # P(X <= o)
    upper = 1 - cdf + math.exp(-e) * e ** o / math.factorial(o)   # P(X >= o)
    return min(1.0, 2 * min(lower, upper))


def log_comb(n, k):
    return math.lgamma(n + 1) - math.lgamma(k + 1) - math.lgamma(n - k + 1)


def p_hypergeom_two_sided(x, N, K, k):
    """N장 중 K장이 그 등급일 때 k장을 뽑아 x장이 나올 확률 분포(초기하)에서, 실제만큼 또는 더 드문 경우의 확률 합"""
    lo, hi = max(0, k - (N - K)), min(K, k)
    den = log_comb(N, k)
    pm = {i: math.exp(log_comb(K, i) + log_comb(N - K, k - i) - den) for i in range(lo, hi + 1)}
    return min(1.0, sum(q for q in pm.values() if q <= pm[x] * (1 + 1e-9)))


class Acc:
    __slots__ = ('o', 'e', 'v', 'n')

    def __init__(self):
        self.o = 0
        self.e = 0.0
        self.v = 0.0
        self.n = 0

    def add(self, hit, p):
        self.o += 1 if hit else 0
        self.e += p
        self.v += p * (1 - p)
        self.n += 1

    @property
    def z(self):
        return (self.o - self.e) / math.sqrt(self.v) if self.v > 1e-9 else float('nan')


def p_count(a):
    """실제 횟수가 기대에서 벗어난 정도의 확률. 기대가 작으면 포아송, 크면 정규 근사"""
    if a.v < 1e-9:
        return float('nan')
    return p_pois_two_sided(a.o, a.e) if a.e < 20 else p_two_sided(a.z)


def fmt_z(a):
    return '-' if math.isnan(a.z) else f'{a.z:+.2f}'


def fmt_p(p):
    return '-' if math.isnan(p) else (f'{p:.3f}' if p >= 0.001 else f'{p:.1e}')


def main(folder):
    prizes = read(folder, '01_')
    items = read(folder, '02_')
    tickets = read(folder, '03_')
    steps = read(folder, '04_')
    summary = {r['항목']: r['값'] for r in read(folder, '00_')}
    out = []
    w = out.append

    # ── 0. 구성 ──
    kind = {}
    title = {}
    pool = defaultdict(lambda: defaultdict(int))      # 오리파 → 등급 → 등록 수량 (라스트 원 제외)
    bad_diff = 0
    drawn = defaultdict(lambda: defaultdict(int))     # 오리파 → 등급 → 뽑힌 수 (라스트 원 제외)
    for r in prizes:
        oid = r['오리파번호']
        kind[oid] = r['종류']
        title[oid] = r['이름']
        if int(r['차이']) != 0:
            bad_diff += 1
        if r['등급'] != 'LAST_ONE':
            pool[oid][r['등급']] += int(r['등록수량'])
            drawn[oid][r['등급']] += int(r['뽑힌수'])

    # ── 1. 순서대로 다시 따라가기 ──
    rem = {oid: dict(p) for oid, p in pool.items()}
    by_rank = defaultdict(Acc)        # (종류, 등급)
    by_cell = defaultdict(Acc)        # (오리파, 등급)
    by_cust = defaultdict(Acc)        # (손님, 등급)
    by_dev = defaultdict(Acc)         # (기기, 등급)
    cust_items = defaultdict(int)
    impossible = 0
    last_one = 0
    for it in items:
        oid, rank = it['오리파번호'], it['등급']
        if rank == 'LAST_ONE':
            last_one += 1
            continue
        pool_now = rem[oid]
        total = sum(pool_now.values())
        if total <= 0 or pool_now.get(rank, 0) <= 0:
            impossible += 1
            continue
        cust_items[it['손님번호']] += 1
        for r, n in pool_now.items():
            if n <= 0:
                continue
            p = n / total
            hit = r == rank
            by_rank[(kind[oid], r)].add(hit, p)
            by_cell[(oid, r)].add(hit, p)
            by_cust[(it['손님번호'], r)].add(hit, p)
            by_dev[(it['기기번호'], r)].add(hit, p)
        pool_now[rank] -= 1

    w('# 추첨 기록 통계 검증 결과')
    w('')
    w(f"- 대상: 운영 DB에서 내보낸 기록 (내보낸 시각 {summary.get('내보낸 시각(한국)', '?')}, 한국 시각)")
    w(f"- 기간: {items[0]['뽑은시각_한국']} ~ {items[-1]['뽑은시각_한국']}" if items else '- 뽑기 기록 없음')
    w(f"- 규모: 오리파 {sum(1 for k in kind.values() if k == 'ORIPA')}개, 쿠지 {sum(1 for k in kind.values() if k == 'KUJI')}개, "
      f"뽑힌 상품 {len(items):,}건(라스트 원 {last_one}건 포함), 손님 번호 {len(cust_items)}개, 쿠지 도전 {len(steps)}회")
    w('- 계산은 `analyze-draw-records.py`가 했고, 같은 파일로 누구나 다시 돌려 같은 숫자를 얻을 수 있다.')
    w('')
    w('## 1. 기록이 서로 맞는가')
    w('')
    w('| 검사 | 결과 |')
    w('| --- | --- |')
    w(f'| 상품 {len(prizes):,}줄 각각 "등록 수량 − 남은 수량 = 뽑힌 수"인가 | 어긋난 줄 {bad_diff}개 |')
    w(f'| 뽑힌 순서대로 따라갈 때, 그 순간 남아 있지 않은 상품이 뽑힌 적이 있는가 | {impossible}건 |')

    # 쿠지 번호판 대조
    item_by_ticket = {(it['뽑기번호'], it['쿠지번호']): it['등급'] for it in items if it['쿠지번호']}
    taken = [t for t in tickets if t['상태'] == 'TAKEN']
    mismatch = sum(1 for t in taken if item_by_ticket.get((t['뽑기번호'], t['번호'])) != t['등급'])
    seen = set()
    dup = 0
    for t in tickets:
        key = (t['오리파번호'], t['번호'])
        dup += key in seen
        seen.add(key)
    w(f'| 쿠지에서 뽑힌 번호 {len(taken):,}개의 등급이 그 손님의 뽑기 기록과 같은가 | 다른 것 {mismatch}개 |')
    w(f'| 쿠지 번호가 겹치는가 (전체 {len(tickets):,}개) | 겹침 {dup}개 |')
    w('')

    # ── 2. 등급별 ──
    w('## 2. 남은 수량대로 고르게 뽑혔는가 — 등급별')
    w('')
    w('"기대"는 뽑는 순간마다 (그 등급의 남은 수 ÷ 전체 남은 수)를 더한 값이다. z가 ±2 안이면 우연히 생길 수 있는 차이다.')
    w('')
    for k in ('ORIPA', 'KUJI'):
        rows = [(r, by_rank[(k, r)]) for r in RANKS if (k, r) in by_rank]
        if not rows:
            continue
        w(f'**{KIND_KO[k]}**')
        w('')
        w('| 등급 | 실제 뽑힌 수 | 기대 | 차이 | z | 우연일 확률(p) |')
        w('| --- | ---: | ---: | ---: | ---: | ---: |')
        for r, a in rows:
            w(f'| {RANK_KO[r]} | {a.o:,} | {a.e:,.1f} | {a.o - a.e:+.1f} | {fmt_z(a)} | {fmt_p(p_two_sided(a.z)) if not math.isnan(a.z) else "-"} |')
        w('')

    # ── 3. 오리파×등급: 초기하 분포로 정확히 ──
    cells = []
    for oid, pl in pool.items():
        N, k = sum(pl.values()), sum(drawn[oid].values())
        if not 0 < k < N:
            continue                                   # 하나도 안 뽑혔거나 전부 뽑힌 것은 따질 것이 없다
        for r, K in pl.items():
            if 0 < K < N:
                x = drawn[oid][r]
                cells.append((p_hypergeom_two_sided(x, N, K, k), oid, r, x, k * K / N, N, K, k))
    w('## 3. 오리파 하나하나에서도 그런가')
    w('')
    w(f'판매가 끝까지 가지 않은 오리파·쿠지에서, "N장 중 그 등급이 K장일 때 지금까지 k장을 뽑아 x장이 나올 확률"을 정확히 계산했다(초기하 분포). '
      f'오리파와 등급의 조합 {len(cells)}개.')
    w('')
    w('| | 실제 | 규칙대로일 때 |')
    w('| --- | ---: | ---: |')
    w(f'| p < 0.05 인 조합 | {sum(1 for c in cells if c[0] < 0.05)}개 | 많아야 약 {len(cells) * 0.05:.1f}개 |')
    w(f'| p < 0.01 인 조합 | {sum(1 for c in cells if c[0] < 0.01)}개 | 많아야 약 {len(cells) * 0.01:.1f}개 |')
    w(f'| 가장 작은 p | {fmt_p(min(c[0] for c in cells)) if cells else "-"} | {len(cells)}개를 보면 {1 / max(len(cells), 1):.3f} 근처가 보통 |')
    w('')
    w('가장 많이 벗어난 다섯 조합:')
    w('')
    w('| 번호 | 이름 | 종류 | 등급 | 전체(N) | 그 등급(K) | 뽑은 수(k) | 실제(x) | 기대 | p |')
    w('| ---: | --- | --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |')
    for pv, oid, r, x, e, N, K, k in sorted(cells)[:5]:
        w(f'| {oid} | {title[oid]} | {KIND_KO[kind[oid]]} | {RANK_KO[r]} | {N:,} | {K:,} | {k:,} | {x:,} | {e:.1f} | {fmt_p(pv)} |')
    w('')
    sold = sum(1 for oid, pl in pool.items() if sum(pl.values()) > 0 and sum(drawn[oid].values()) == sum(pl.values()))
    w(f'끝까지 다 뽑힌 오리파·쿠지는 {sold}개이고, 이들은 등급별 뽑힌 수가 등록 수량과 정확히 같다(1장의 검사).')
    w('')

    # ── 4. 손님별 ──
    w('## 4. 특정 손님에게 치우쳤는가')
    w('')
    w('손님마다 1등과 2등이 기대보다 많이 또는 적게 나왔는지 본다. 손님은 번호로만 적는다. p는 그만큼 벗어날 확률이다(기대가 20 미만이면 포아송 근사, 그 이상이면 정규 근사).')
    w('')
    w('| 손님 번호 | 뽑은 수 | 1등 실제 | 1등 기대 | p | 2등 실제 | 2등 기대 | p |')
    w('| ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |')
    cust_rows = []
    cust_ps = []
    for c in sorted(cust_items, key=lambda c: -cust_items[c]):
        a1, a2 = by_cust.get((c, 'FIRST'), Acc()), by_cust.get((c, 'SECOND'), Acc())
        w(f'| {c} | {cust_items[c]:,} | {a1.o} | {a1.e:.1f} | {fmt_p(p_count(a1))} | {a2.o} | {a2.e:.1f} | {fmt_p(p_count(a2))} |')
        cust_ps += [x for x in (p_count(a1), p_count(a2)) if not math.isnan(x)]
        cust_rows.append([c, cust_items[c], a1.o, f'{a1.e:.2f}', fmt_p(p_count(a1)), a2.o, f'{a2.e:.2f}', fmt_p(p_count(a2))])
    w('')
    with io.open(os.path.join(folder, '08_손님별_검증.csv'), 'w', encoding='utf-8-sig', newline='') as f:
        wr = csv.writer(f)
        wr.writerow(['손님번호', '뽑은수', '1등_실제', '1등_기대', '1등_p', '2등_실제', '2등_기대', '2등_p'])
        wr.writerows(cust_rows)

    if cust_ps:
        w(f'위 표의 p는 {len(cust_ps)}개다. 이만큼을 한꺼번에 보면 가장 작은 값이 {1 / len(cust_ps):.3f} 근처로 나오는 것이 보통이고, 실제 가장 작은 값은 {fmt_p(min(cust_ps))}다.')
        w('')
    devs = sorted({d for d, _ in by_dev})
    w('기기(태블릿)별 1등:')
    w('')
    w('| 기기 번호 | 1등 실제 | 1등 기대 | p |')
    w('| ---: | ---: | ---: | ---: |')
    for d in sorted(devs, key=lambda d: -by_dev.get((d, 'FIRST'), Acc()).n):
        a = by_dev.get((d, 'FIRST'), Acc())
        if a.n:
            w(f'| {d} | {a.o} | {a.e:.1f} | {fmt_p(p_count(a))} |')
    w('')

    # ── 5. 쿠지 도전 ──
    w('## 5. 쿠지 도전 — 반반인가')
    w('')
    n = len(steps)
    if n:
        passed = sum(1 for s in steps if s['통과'] == 'Y')
        win_left = sum(1 for s in steps if s['서버가정한통과쪽'] == 'LEFT')
        pick_left = sum(1 for s in steps if s['손님이고른쪽'] == 'LEFT')
        wrong = sum(1 for s in steps if (s['손님이고른쪽'] == s['서버가정한통과쪽']) != (s['통과'] == 'Y'))
        pl_wl = sum(1 for s in steps if s['손님이고른쪽'] == 'LEFT' and s['서버가정한통과쪽'] == 'LEFT')
        pr_wl = sum(1 for s in steps if s['손님이고른쪽'] == 'RIGHT' and s['서버가정한통과쪽'] == 'LEFT')
        w('| 검사 | 실제 | 반반일 때 기대 | 우연일 확률(p) |')
        w('| --- | ---: | ---: | ---: |')
        w(f'| 연 횟수 {n}회 중 통과 | {passed}회 ({100 * passed / n:.1f}%) | {n / 2:.1f}회 | {fmt_p(p_binom_two_sided(passed, n))} |')
        w(f'| 서버가 정한 통과 쪽이 왼쪽 | {win_left}회 ({100 * win_left / n:.1f}%) | {n / 2:.1f}회 | {fmt_p(p_binom_two_sided(win_left, n))} |')
        w(f'| "고른 쪽 = 통과 쪽"인데 꽝이거나 그 반대인 기록 | {wrong}건 | 0건 | - |')
        w('')
        w(f'손님이 왼쪽을 고른 {pick_left}회 중 통과 쪽이 왼쪽이었던 것은 {pl_wl}회, 오른쪽을 고른 {n - pick_left}회 중 통과 쪽이 왼쪽이었던 것은 {pr_wl}회다. '
          '손님이 어느 쪽을 고르든 통과 쪽이 따라 움직이지 않아야 한다.')
        w('')
        w('| 단계 | 연 횟수 | 통과 | 꽝 |')
        w('| ---: | ---: | ---: | ---: |')
        for st in sorted({int(s['단계']) for s in steps}):
            ss = [s for s in steps if int(s['단계']) == st]
            ps = sum(1 for s in ss if s['통과'] == 'Y')
            w(f'| {st} | {len(ss)} | {ps} | {len(ss) - ps} |')
        w('')
        w('| 손님 번호 | 연 횟수 | 통과 | p |')
        w('| ---: | ---: | ---: | ---: |')
        for c in sorted({s['손님번호'] for s in steps}, key=lambda c: -sum(1 for s in steps if s['손님번호'] == c)):
            ss = [s for s in steps if s['손님번호'] == c]
            ps = sum(1 for s in ss if s['통과'] == 'Y')
            w(f'| {c} | {len(ss)} | {ps} | {fmt_p(p_binom_two_sided(ps, len(ss)))} |')
        w('')
    else:
        w('기록 없음.')
        w('')

    w('## 읽는 법')
    w('')
    w('- z는 "실제가 기대에서 우연의 폭(표준편차)의 몇 배만큼 떨어져 있는가"다. 규칙대로 뽑아도 20번에 1번쯤은 ±2를 넘는다.')
    w('- p는 "규칙대로 뽑았을 때 이만큼 또는 더 벗어날 확률"이다. 아주 작으면(예: 0.001 아래) 우연으로 보기 어렵다. 여러 개를 한꺼번에 보면 그중 몇 개는 0.05 아래로 나오는 것이 정상이다.')
    w('- 이 검증은 기록이 규칙과 어긋나지 않는지를 본다. 기록 자체가 고쳐졌는지는 가려내지 못한다.')
    w('')

    with io.open(os.path.join(folder, '통계검증_결과.md'), 'w', encoding='utf-8') as f:
        f.write('\n'.join(out))
    print('\n'.join(out))


if __name__ == '__main__':
    main(sys.argv[1])
