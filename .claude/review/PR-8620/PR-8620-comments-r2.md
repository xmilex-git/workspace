# PR #8620 리뷰 코멘트 (2차, 2026-11-30 게시 완료)

1차 게시본은 `PR-8620-comments-r1.md`.

## 1. Engine PR: `CUBRID/cubrid#8620`
- **Target commit_id:** `7db2e6901f69d5b638c74b75097d65ddc1a46a20`
- **Review event:** `COMMENT` (리뷰 6106449916, 답글 4734613726 / 4734613882)
- 새 인라인 없음. 리뷰 본문 1개 + 기존 스레드 답글 2개(`pulls/8620/comments/<id>/replies`).

### Top-level comment body
`320ea81569`와 `7db2e6901f`를 확인했습니다. 1차에 남긴 재현 질의를 CI 빌드(optdebug, base `3a15f089f9` / head `7db2e6901f`)에서 다시 돌렸고 네 건 모두 base와 같은 결과입니다. `l, o, c LEFT OUTER JOIN n`은 5행, `CAST(o.x AS NUMERIC(3,0))` 질의는 `'A' | 1000`, `ORDERBY_NUM() <= 5 AND o.cust_id > 0`은 5행, `MIN`/`MAX`는 `$10.00`과 `-0.0`입니다.

외부 조인이 C 뒤에 1~3개 오는 모양, LIMIT과 `ORDERBY_NUM ()`, NUMERIC CAST, 타입별 키를 섞은 질의 42개도 기본, `NO_PUSH_GROUP_BY`, base 세 결과가 같았습니다(25개가 `gbp_1`로 변환). JIRA 본문과 design.md v2도 확인했습니다.

확인 부탁드립니다:
- jihyekim-0님의 `reached` 스레드는 이 빌드에서 재현되어 그 스레드에 수치를 남겼습니다.
- `test_sql_by_cci`에서 `cbrd_28183`이 NOK입니다. TC PR #4310에 남겼습니다.

### Reply 1: 스레드 4705758688 (`query_rewrite_select.c`, 1차 NIT)
`NIT:` 전방 선언 세 곳이 아직 정의 순서와 다릅니다. `qo_gbp_analyze`(정의 5884)가 `qo_gbp_term_mask`(5862)보다 앞에 선언되어 있고, `qo_gbp_is_lookup`은 `qo_gbp_transform` 뒤(7067)에, `qo_gbp_is_connected`/`qo_gbp_is_candidate`는 `qo_gbp_collect_needed_pre` 앞(6102, 6137)에 정의되어 있습니다.

### Reply 2: 스레드 4716369905 (`query_rewrite_select.c:7320`, jihyekim-0의 `reached`)
`7db2e6901f` optdebug 빌드, CS 모드에서도 같은 결과입니다. `dim10` 질의는 기본이 `Hash join(d.id=gbp_1.gbp_a_1)`로 `fact` 100만 행을 먼저 묶어 8.9초, 8.0초이고, `NO_PUSH_GROUP_BY`는 `Nested loops`와 `Index scan(fact, i_fact_dim)`으로 0.012초, 0.0075초입니다(각 2회, 결과 10행은 같음).

`qo_gbp_is_sure_gain ()`의 `reached`는 C 밖 테이블의 자기 조건 선택도만 곱해서, 조건이 없는 `dim10`은 1.0이 됩니다. C와 직접 조인하는 테이블마다 (행 수 * 자기 조건 선택도) / (C 쪽 조인 컬럼 NDV)를 1.0 상한으로 `reached`에 곱하는 것은 어떨까요? `dim10`은 10 / 100000이라 변환하지 않고, TPC-H Q13은 customer 150000 / `o_custkey` NDV 100000이라 1.0으로 남습니다.

---

## 2. TC PR: `CUBRID/cubrid-testcases#4310`
- **Target commit_id:** `4c87d675c77194a9b2e91b955f5bf31837d98826`
- **Review event:** `REQUEST_CHANGES` (리뷰 6106450406)

### Top-level comment body
T10~T13 회귀 케이스와 `.answer` 권한 수정을 확인했습니다. merge-base(`3a15f089f9`) optdebug 빌드에서는 `cbrd_28183`과 `cbrd_24252_31` 두 건만 NOK이고, `cbrd_28183`에서 다른 줄 285개는 모두 플랜 줄입니다. `test_sql_by_cci`에서 이 케이스가 NOK여서 인라인으로 남깁니다.

### Inline comments

#### 1) `sql/_36_guava/cbrd_28183/cases/cbrd_28183.sql:63` (`side: "RIGHT"`)
gha-ci run 45948258705의 `test_sql_by_cci`(엔진 `7db2e6901f` release, TC `4c87d675c`)에서 이 케이스가 NOK입니다. CCI 드라이버는 DOUBLE, FLOAT을 JDBC와 다른 자릿수로 출력해서, 이 줄의 `avg(o_amount)`가 답지의 `49.74812240235277` 대신 `49.748122402`로, T12의 `v_f`가 `1.6777216E7` 대신 `16777216.0`으로 나옵니다. 나머지 줄은 같습니다. `answers/cbrd_28183.answer_cci`를 추가해야 하는 것으로 보입니다.

---

## 3. TC PR: `CUBRID/cubrid-testcases-private-ex#5000`
리뷰 없음(변경 0건인 draft, 작성자가 엔진 PR 머지 때 닫겠다고 답함).

## 다시 올리지 않는 기존 코멘트
- jihyekim-0, TC #4310 `cbrd_28183.sql:150`(T13 동점 순서), `:52`(null-strict 케이스): 작성자 답 대기 중이며 같은 내용을 올리지 않는다.
- `test_sql`의 `cbrd_28215`, `cbrd_28371` NOK: develop 시점 차이, 게시하지 않는다.
