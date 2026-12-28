# PR #8620 리뷰 코멘트 (3차, 2026-12-03 게시 완료: 엔진 리뷰 6163453820, 답글 4779714181, TC 리뷰 6163454179)

2차 게시본은 `PR-8620-comments-r2.md`.

## 1. Engine PR: `CUBRID/cubrid#8620`
- **Target commit_id:** `cd3a036535cdaf12d00f1f60440c6934f1ce5e27` (리뷰한 `3cfeb1c1b3`를 리베이스한 head, range-diff는 `#include` 문맥만 다름)
- **Review event:** `COMMENT` (1차의 Request changes 상태 유지)
- 새 인라인 없음. 리뷰 본문 1개 + youngjinj 스레드 4779589674에 답글 1개.

### Top-level comment body
`99f1f294c`부터 `3cfeb1c1b`까지 확인했습니다. youngjinj님의 세 질의, 그리고 집계 뒤 conjunct 변형(HAVING의 OR, 같은 항목의 DISTINCT 집계, ORDER BY와 SELECT에서 집계 뒤에 오는 C 컬럼) 등 질의 17개와 2차 질의 42개를 `3cfeb1c1b` optdebug 빌드(CS 모드)에서 돌렸습니다. 기본, `NO_PUSH_GROUP_BY`, base `3a15f089f` 세 결과가 같습니다. `use_system_malloc=yes`와 `MALLOC_CHECK_=3`에서도 결과가 같고 assert는 없습니다. TC `cd14273f7`의 CTP는 35/35 OK입니다.

확인 부탁드립니다:
- C를 거치지 않고 다른 테이블을 통해서만 닿는 작은 테이블 건은 youngjinj님 스레드에 측정값을 붙였습니다.
- PR 본문 "3. 판단"과 design.md v2의 `reached` 설명은 아직 자기 조건 선택도의 곱만 적고 있습니다. 조인 컬럼 NDV 비율, NULL 쪽 테이블 제외, 통계가 없으면 변환하지 않는 규칙도 함께 적어 주시면 좋겠습니다.

### Reply: 스레드 4779589674 (`query_rewrite_select.c:7353`, youngjinj의 2단 체인)
`3cfeb1c1b` optdebug, CS 모드에서 다른 데이터로도 재현됩니다. jihyekim-0님 스레드의 `dim10`, `fact`(100만 행) 사이에 `bridge (id int primary key, d_id int)` 10만 행(`d_id = mod (id, 10000) + 1`, 인덱스 `d_id`)을 두고 `d.id = b.d_id and b.id = f.dim_id`로 조인하면, 기본은 `fact` 전체를 `gbp_1`로 묶어 4.32초(3회 instructions:u 63.1G)입니다. `NO_PUSH_GROUP_BY`는 0.024초(0.246G), base `3a15f089f`는 0.024초(0.241G)이고 결과 10행은 같습니다.

C 밖 테이블끼리 잇는 등호에도 `qo_gbp_join_coverage ()`와 같은 NDV 비율(적은 쪽 / 많은 쪽)을 `reached`에 곱하는 것은 어떨까요? 이 체인은 `dim10`-`bridge`가 10 / 10000이라 변환하지 않고, TPC-H Q10의 `nation`-`customer`는 25 / 25라 지금처럼 변환됩니다.

---

## 2. TC PR: `CUBRID/cubrid-testcases#4310`
- **Target commit_id:** `91fa46918d46316550f8965d9dbc11745bff7096` (`cd14273f7` 뒤 develop 병합, `cbrd_28183` 파일 변경 없음)
- **Review event:** `APPROVE`

### Top-level comment body
`cd14273f7`을 확인했습니다. 실수 출력을 CAST해서 2차의 `sql_by_cci` 건이 풀렸습니다. 엔진 `1cdcd142f` gha-ci run 46386397986에서 sql, sql_by_cci 모두 OK였고, 답지에도 DOUBLE이나 FLOAT 형식의 값이 남아 있지 않습니다. 엔진 `3cfeb1c1b` optdebug 빌드에서는 `cbrd_28183`, `cbrd_24252_31`이 CTP로 OK입니다. merge-base `3a15f089f`에서는 두 케이스가 NOK이고, `cbrd_28183`에서 다른 줄 285개는 모두 플랜 줄입니다.

---

## 3. TC PR: `CUBRID/cubrid-testcases-private-ex#5000`
리뷰 없음(변경 0건인 draft).

## 다시 올리지 않는 기존 코멘트
- youngjinj 7353 스레드(2단 체인): 같은 내용의 새 인라인을 올리지 않고 답글로 붙인다.
- `test_sql`의 `cbrd_28215`, `cbrd_28371` NOK: develop 시점 차이였고, 작성자가 리베이스했다.
