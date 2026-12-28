# PR #8620 코드 리뷰 보고서 (2차)

**PR:** [CUBRID/cubrid#8620](https://github.com/CUBRID/cubrid/pull/8620)
**제목:** [CBRD-28183] Group the aggregated tables below the joins when statistics show it pays (group-by placement)
**작성자:** shparkcubrid
**HEAD SHA:** `7db2e6901f` (develop merge-base `3a15f089f9`), 1차 리뷰는 `ea498226f8` (`PR-8620-report-r1.md`)
**JIRA:** CBRD-28183 (Development Subject, Develop) / 연관: CBRD-28181 (#8663 머지), CBRD-28193 (NDV 곱 overflow, 별건)
**TC PR:** CUBRID/cubrid-testcases#4310 (`tc/pr-8620` `4c87d675c7`) / CUBRID/cubrid-testcases-private-ex#5000 (빈 draft `1d542333bb`, 변경 0건)
**리뷰 일시:** 2026-11-30
**리뷰 결정:** 엔진 PR #8620 Comment (리뷰 6106449916 + 답글 2개, 1차의 Request changes 상태 유지) / TC PR #4310 Request changes (리뷰 6106450406) / #5000 리뷰 없음. 2026-11-30 게시

> **TL;DR** (Blocking): 1차의 Blocking 4건은 `320ea81569`에서 모두 고쳐졌고, base와 head의 결과 행이 같다. 남은 것은 둘이다. TC `cbrd_28183`이 `test_sql_by_cci`에서 실패하고(DOUBLE, FLOAT 출력 형식), 다른 리뷰어가 올린 성능 회귀(작은 테이블과의 조인)가 답변 없이 열려 있으며 head에서 재현된다.

## Summary

- **변경 요약**: 1차 이후 커밋 2개. `320ea81569`가 리뷰 지적(외부 조인 location, CAST 자리올림, `orderby_for`, image-equal, 타입이 다른 `열 = 열`, 그룹 키 순 LIMIT)을 고치고, `7db2e6901f`가 바깥 GROUP BY가 남는 파생 블록에 `PT_SELECT_INFO_GBY_ORDER_FREE`를 세운다. 앞의 6개 커밋은 `git range-diff`에서 1차 때와 같다.
- **주요 이슈**: `cbrd_28183`의 `sql_by_cci` 실패(Blocking 1). 엔진 코드에서 새로 찾은 결함은 없다.
- **확인 필요 사항**: jihyekim-0의 `reached` 스레드(Existing Comments)에 대한 작성자 답.

---

## Findings

### Blocking (must fix)

1. **`cbrd_28183`이 `test_sql_by_cci`에서 NOK** (`sql/_36_guava/cbrd_28183/cases/cbrd_28183.sql:63`, `:146`, TC PR #4310). `sql_by_cci`(sql 케이스를 CCI 드라이버로 실행하는 CI 묶음)는 DOUBLE, FLOAT을 JDBC와 다른 자릿수로 출력한다. gha-ci run 45948258705 (엔진 `7db2e6901f` release, TC `4c87d675c7`)에서 결과 2줄이 답지와 다르다.
   ```
   T5  avg(o_amount)  answer 49.74812240235277   result 49.748122402
   T12 v_f            answer 1.6777216E7         result 16777216.0
   ```
   `answers/cbrd_28183.answer_cci`를 추가해야 한다(`sql_by_cci`는 `.answer_cci`가 있으면 그것과 비교한다. TC develop에 2180개). 같은 run의 `test_sql`(optdebug)에서는 OK다.

### Non-blocking (should consider)

2. **전방 선언 순서가 정의 순서와 아직 다르다** (`src/optimizer/rewriter/query_rewrite_select.c:5173-5181`). `qo_gbp_analyze` 선언(5173)이 `qo_gbp_term_mask`(5174)보다 앞인데 정의는 5884, 5862 순서다. `qo_gbp_is_lookup`(선언 5179)은 `qo_gbp_transform` 뒤(7067)에 정의되고, `qo_gbp_is_connected`와 `qo_gbp_is_candidate`(선언 5180-5181)는 `qo_gbp_collect_needed_pre`(6175) 앞(6102, 6137)에 정의된다. 1차 NIT 스레드의 답글로 남긴다.

## JIRA -> Engine PR

PR이 JIRA를 충족하려면 Acceptance Criteria가 성립하고, design.md(v2)의 변경이 모두 구현되어야 한다. design.md v2에 미정 항목은 없다.

| 항목 | PR 상태 | 판정 |
|---|---|---|
| AC1: TPC-H Q13, Q10(SF1)이 힌트 없이 변환되고 결과가 같음 | PR 본문 성능 표(`7db2e6901f`, 작성자 측정). 같은 모양은 TC T1, T4 | 충족 (TPC-H는 이 리뷰에서 다시 돌리지 않음) |
| AC2: `c_custkey = 5` 블록과 `NO_PUSH_GROUP_BY` 블록은 원래 플랜 | TC T2, T8 (CI `test_sql` OK) | 충족 |
| AC3: 대상, 제외 대상 모두 결과가 변환 전과 같음 | CI `test_sql` OK, 프로브 42개 질의 base/head/힌트 차이 0줄 | 충족 |
| design 1절: LIMIT, `groupby_num ()`, `ORDERBY_NUM ()` 제외, image-equal | `qo_gbp_limit_reads_groups_in_key_order`, `qo_gbp_is_image_equal` (`320ea81569`) | 충족 |
| design 3절: `reached` 0.5 규칙 | 설계대로 구현. 조건 없는 작은 테이블은 1.0으로 계산됨 | 부분 (Existing Comments 1) |
| design 4절: location 재배치, `GBY_ORDER_FREE` | `qo_gbp_relocate_pre`, `7db2e6901f` | 충족 |
| JIRA 본문, design.md가 통계 규칙을 반영 (1차 요청) | 본문 갱신, design.md v2 첨부(11-27) | 충족 |

연관 이슈: CBRD-28181은 #8663으로 머지됐고 이 PR이 그 플래그를 쓴다. CBRD-28193은 develop에도 있는 추정 결함으로, 이 PR이 고치지 않는다.

판정: 충족. `reached` 건은 다른 리뷰어의 스레드에서 다룬다.

## TC PRs

시나리오는 JIRA test.md의 T1~T8과 엔진 PR 리뷰에서 나온 회귀 케이스다.

| 시나리오 | 근거 | 판정 |
|---|---|---|
| T1~T8 (test.md) | test.md, #4310 `cbrd_28183.sql` T1~T8 | 통과 |
| T9 RIGHT OUTER JOIN, HAVING | #4310 T9 | 통과 |
| T10 C 둘 뒤의 LEFT OUTER JOIN | #4310 T10 | 통과 |
| T11 CAST 자리올림, MONETARY/DOUBLE/자릿수 없는 NUMERIC의 MIN/MAX | #4310 T11 | 통과 |
| T12 한 테이블의 FLOAT = INTEGER | #4310 T12 | 통과 |
| T13 컬럼을 읽는 `ORDERBY_NUM ()`, 그룹 키 순 LIMIT | #4310 T13 | 통과 |

TC 파일 검토: `cbrd_28183.sql`과 `.answer`가 짝이 맞고, 주석 줄에 `;`가 없다. `.answer` 권한은 `100644`로 고쳐졌다. "develop 빌드는 플랜 줄만 달라 NOK"라는 본문 주장은 merge-base 실행에서 확인했다(다른 줄 285개 모두 플랜 줄). `sql_by_cci`용 답지가 없다(Blocking 1).

판정: 시나리오는 모두 있으나 CI 한 묶음이 실패하므로 승인 보류.

## TLA+ Verification

면제: 사용자 요청("tla 없이 리뷰")으로 Step 3d를 돌리지 않았다.

## Runtime Verification

- **CI (gha-ci run 45948258705, 엔진 `7db2e6901f`, TC `4c87d675c7`)**: build debug/release, `test_medium`, `test_shell` 통과. `test_sql` NOK 2건(`cbrd_28215`, `cbrd_28371`), `test_sql_by_cci` NOK 3건(앞의 둘 + `cbrd_28183`).
  - `cbrd_28215`: TC 브랜치에는 케이스가 있고 엔진 base에는 수정(`861720720c`, #8746)이 없다. `cbrd_28371`: 답지 개정(TC #4535)이 TC 브랜치에 없다. 둘 다 엔진과 TC의 develop 시점 차이이며 이 PR의 변경과 무관하다.
- **1차 재현 질의 (CS 모드, optdebug, CI tarball: head `7db2e6901f` libcubrid `4fa19e6aca16`, base `3a15f089f9` `69dd9bd08dde`)**: Blocking 1~4의 재현이 모두 base와 같은 결과다. 외부 조인 5행, CAST `'A' | 1000`, `ORDERBY_NUM` 5행과 Semantic 오류, `$10.00`과 `-0.0`. 남은 차이는 1차 때와 같은 NUMERIC SUM 40자리 영역 2줄(PR 본문에 기록, Greptile 스레드에서 종결).
- **2차 프로브 42개 질의**: 외부 조인 1~3개가 C 뒤에 오는 모양, ANSI INNER JOIN, LIMIT/`ORDERBY_NUM`/`groupby_num` 9종, 타입별 키와 MIN/MAX 8종, NUMERIC CAST 5종, 바인딩. head 기본 대 `NO_PUSH_GROUP_BY` 0줄, head 대 base 0줄. 이 중 25개가 `gbp_1`로 변환된 플랜이다(`;plan simple`).
- **`GBY_ORDER_FREE` 경로**: fact 100만 행을 10만 그룹으로 묶는 블록에서 파생 GROUPBY가 `hash: partial`, `parallel workers: 3`으로 돌고 결과가 힌트 실행과 같다.
- **메모리 점검**: head 설치 사본에 `use_system_malloc=yes`, 서버와 csql에 `MALLOC_CHECK_=3 MALLOC_PERTURB_=165`. 프로브 8개 파일과 `cbrd_28183.sql`이 모두 exit 0, 결과 행 차이 0줄, 서버 로그에 assert/abort 0건, core 0개.
- **CTP fail-before (merge-base `3a15f089f9` optdebug, TC `4c87d675c7`, `_36_guava/cbrd_28183` + `_34_fig/cbrd_24252`)**: 33/35 OK, NOK 2건(`cbrd_28183`, `cbrd_24252_31`), core 0. head의 pass는 CI `test_sql` 결과를 썼다.

## Existing Comments

| # | 작성자 | 위치 | 내용 | 상태 |
|---|---|---|---|---|
| 1 | jihyekim-0 | 엔진 `query_rewrite_select.c:7320` | 조건 없는 작은 테이블은 `reached`가 1.0이라 fact 전체를 먼저 묶음 | 답변 없음. head optdebug CS에서 재현: `dim10`(10행) 조인이 8.9초, `NO_PUSH_GROUP_BY`는 0.012초 |
| 2 | jihyekim-0 | TC #4310 `cbrd_28183.sql:150` | T13 첫 질의의 동점 순서 | 답변 없음 |
| 3 | jihyekim-0 | TC #4310 `cbrd_28183.sql:52` | null-strict 검사에 걸리는 케이스 추가 | 답변 없음 |
