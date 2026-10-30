# 오프라인 매장 ERD

기준: `piku_api/src/main/resources/db/migration/V2__store.sql` (2026-10-30). 열은 관계를 보는 데 필요한 것과 핵심 값만 적었다. 전체 열은 [매장데모_설계.md](매장데모_설계.md) 4.2.

- **공통** (온라인과 같이 씀): `admins`, `admin_refresh_tokens`, `audit_logs`, `media`
- **오프라인 전용**: `store_*` 9개. 온라인 `users`·`point_transactions`와는 연결하지 않는다.

```mermaid
erDiagram
    admins {
        bigint id PK
        varchar login_id UK
        varchar role "SUPER OPERATOR CS SHIPPING STORE SYSTEM"
        boolean locked "수동 잠금"
        datetime locked_until "5회 실패 자동 잠금"
    }
    admin_refresh_tokens {
        bigint id PK
        bigint admin_id FK
        char token_hash UK
        datetime expires_at
        datetime revoked_at
    }
    audit_logs {
        bigint id PK
        varchar area "STORE ONLINE"
        bigint admin_id FK
        varchar action
        varchar target
    }
    media {
        bigint id PK
        varchar area "STORE ONLINE"
        varchar slot "ORIPA_MAIN ORIPA_DETAIL PRIZE PACK CARD_BACK"
        varchar storage_key "store/yyyy/MM/uuid.ext"
        varchar original_name
        bigint created_by FK
    }

    store_customers {
        bigint id PK
        varchar nickname UK
        varchar pin_hash
        varchar status "ACTIVE SUSPENDED WITHDRAWN"
        bigint point_balance "매장 포인트 잔액"
        int pin_fail_count
        datetime pin_locked_until
        varchar suspend_reason
        datetime consented_at
        varchar idempotency_key UK
        bigint created_by FK
        datetime last_visit_at
    }
    store_point_entries {
        bigint id PK
        bigint customer_id FK
        varchar type "CHARGE DEDUCT DRAW"
        bigint amount "+충전 -차감·뽑기"
        bigint balance_after
        varchar reason
        bigint admin_id FK "충전·차감한 직원"
        varchar draw_id FK
        varchar idempotency_key UK
    }
    store_oripas {
        bigint id PK
        varchar status "DRAFT SCHEDULED ON_SALE PAUSED SOLD_OUT CLOSED"
        varchar title
        varchar category "store_settings categories key"
        int price_per_draw "매장 포인트"
        int total_count
        int remaining_count
        json draw_counts
        int max_per_user
        varchar limit_period "TOTAL DAILY"
        bigint image_media_id FK
        bigint pack_media_id FK
        bigint card_back_media_id FK
        bigint last_one_winner_id FK
        datetime started_at
        datetime ends_at
        bigint created_by FK
    }
    store_oripa_prizes {
        bigint id PK
        bigint oripa_id FK
        varchar rank_code "LAST_ONE FIRST SECOND THIRD FOURTH"
        varchar name
        int value_point
        int total
        int remaining
        bigint image_media_id FK
    }
    store_draws {
        varchar id PK "SD+무작위"
        varchar idempotency_key UK
        bigint customer_id FK
        bigint oripa_id FK
        bigint device_id FK
        int draw_count
        int points_used
    }
    store_draw_items {
        varchar id PK "drawId-순번"
        varchar draw_id FK
        bigint prize_id FK
        varchar rank_code
        varchar name "뽑힌 시점 값 복사"
        varchar status "HOLD PICKED_UP"
        datetime picked_up_at
        bigint picked_up_by FK
    }
    store_settings {
        varchar group_key PK "categories tags ranks reveal"
        json value
        bigint updated_by FK
    }
    store_devices {
        bigint id PK
        varchar name
        char token_hash UK
        char pairing_code_hash
        datetime pairing_expires_at
        boolean kiosk
        varchar status "PENDING ACTIVE REVOKED"
        datetime token_expires_at "등록+1년"
        int fail_count "기기별 로그인 실패"
        bigint created_by FK
    }
    store_sessions {
        char id PK "고객 토큰 jti"
        bigint customer_id FK
        bigint device_id FK
        datetime expires_at
        datetime revoked_at
    }

    admins ||--o{ admin_refresh_tokens : "로그인 유지"
    admins ||--o{ audit_logs : "작업 기록"
    admins ||--o{ media : "올림"
    admins ||--o{ store_customers : "등록"
    admins ||--o{ store_oripas : "등록"
    admins ||--o{ store_devices : "추가"
    admins |o--o{ store_point_entries : "충전·차감"
    admins |o--o{ store_draw_items : "수령 처리"
    admins |o--o{ store_settings : "수정"

    store_customers ||--o{ store_point_entries : "원장"
    store_customers ||--o{ store_draws : "뽑음"
    store_customers ||--o{ store_sessions : "로그인"
    store_customers |o--o{ store_oripas : "라스트 원 당첨"

    store_oripas ||--o{ store_oripa_prizes : "상품"
    store_oripas ||--o{ store_draws : "뽑힘"
    store_draws ||--o{ store_draw_items : "뽑힌 상품"
    store_oripa_prizes ||--o{ store_draw_items : "어떤 상품"
    store_draws |o--o| store_point_entries : "DRAW 원장"

    store_devices ||--o{ store_sessions : "기기에 묶임"
    store_devices ||--o{ store_draws : "어느 태블릿"

    media |o--o{ store_oripas : "대표·팩·뒷면"
    media |o--o{ store_oripa_prizes : "상품 이미지"
```

## 읽는 법

| 흐름 | 표 |
| --- | --- |
| 직원이 고객 등록 → 충전 | `admins` → `store_customers` → `store_point_entries`(CHARGE) |
| 태블릿 등록 → 고객 로그인 | `store_devices` → `store_sessions`(고객 토큰, 기기에 묶임) |
| 뽑기 1회 | `store_draws` 1행 + `store_draw_items` N행 + `store_point_entries`(DRAW) 1행, `store_oripa_prizes.remaining`·`store_oripas.remaining_count` 감소 |
| 상품 수령 | `store_draw_items.status` HOLD → PICKED_UP, `picked_up_by`에 직원 |
| 중복 요청 방지 | `idempotency_key` UNIQUE: 고객 등록·충전·차감·뽑기 |
| 잠금 순서 | `store_devices` → `store_customers` → `store_oripas` → `store_oripa_prizes` |

온라인 표(`users`, `terms`, `refresh_tokens`, `point_transactions` 등)는 같은 DB에 있지만 여기 표들과 FK로 연결되지 않는다. 합칠 때는 설계 4.7.
