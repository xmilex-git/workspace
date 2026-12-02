# PR #8620 코드 리뷰 보고서

- **대상 PR:** https://github.com/CUBRID/cubrid/pull/8620
- **JIRA:** [CBRD-28183](https://jira.cubrid.org/browse/CBRD-28183)
- **작성자 / 브랜치:** `shparkcubrid` (`CBRD-28183` -> `develop`, HEAD `ea498226f8`)
- **검토 커밋:** 엔진 `ea498226f869` (base `2e67e1d948`) / TC `#4310` `dab87e8b95`
- **리뷰 결정:** Request changes (엔진 PR #8620: Request changes / TC PR #4310: Request changes / TC PR #5000: Draft 확인 요청)
- **작성일:** 2026-11-26

> **TL;DR** Blocking — 통계 기반 group-by placement(`qo_rewrite_group_by_placement`, 조인 전 파생 테이블 부분 집계)와 `NO_PUSH_GROUP_BY` 힌트를 `ea498226f8` 기준으로 검토했으며 TC `#4310` 35건은 모두 통과했으나, 실측에서 Major 버그 4건(외부 조인 앞 다중 테이블 묶기 실패, `CAST` 반올림 자리올림 overflow, `orderby_for` 누락, `MONETARY`/`DOUBLE` 대표값 변조)과 최신 커밋 `/run all` 미실행이 확인되어 수정 후 병합을 권고합니다.

## Summary

- **변경 규모:** 7개 파일 `+2278 / -0` (`src/optimizer/rewriter/query_rewrite_select.c` +2259, `query_rewrite.c` +6, `query_rewrite.h` +1, `src/parser/{csql_grammar.y, parse_tree.h, parse_tree_cl.c, scanner_support.c}` 각 +1~+6).
- **동작 요약:** `qo_rewrite_queries_post()`가 블록 재작성과 `ON` 조건 복원을 마친 뒤 `qo_rewrite_group_by_placement()`를 부릅니다. `qo_gbp_analyze()`와 `qo_gbp_is_sure_gain()`이 도달률 0.5 이상과 바깥 `GROUP BY` 유지 시 그룹당 8행 이상 접힘을 확인하면, `qo_gbp_transform()`이 집계 테이블 집합 `C`를 파생 테이블(`derived table`, 중간 결과를 만드는 인라인 뷰)로 내려 부분 집계하고 바깥에서 재집계합니다.
- **기존 코멘트 및 최신 변경(`ea498226f8`):** `greptile-apps[bot]` 3건과 `youngjinj` 3건이 모두 답변 완료되었고, 커밋 `ea498226f8`이 `sum_digits` 가드를 빼면서 Greptile 스레드(`4705334726`)도 철회 종결되었습니다. 다만 `ea498226f8`에는 `/run all` CI 결과가 없고(직전 `/run all`은 `4d111b734c`), `CBRD-28181`(`#8663`) 선병합 뒤 `PT_SELECT_INFO_GBY_ORDER_FREE` 추가 반영이 필요합니다.

## Findings

### Blocking

- **1. 외부 조인 앞 2개 이상 테이블 축약 시 `spec.location` 미갱신 (`src/optimizer/rewriter/query_rewrite_select.c:6815-6854`, `src/optimizer/query_graph.c:2773-2778, 2826-2843`)**
  - `qo_gbp_transform()`은 `|C| >= 2`일 때 첫 `spec`(`FROM` 항목) 자리에 `dspec`을 넣고 나머지 `C` 항목을 `FROM`에서 제거하면서 뒤쪽 `LEFT OUTER JOIN` 테이블의 `spec.info.spec.location`과 `on_cond` `location`을 새 위치로 고치지 않습니다. 그 결과 `query_graph.c`가 `QO_ASSERT` -> `qo_abort()`(`ER_FAILED_ASSERTION` + `longjmp`)를 타고 `xasl_generation.c:21162`로 내려가며, `debug / optdebug / release` 빌드 모두 `probe1a`/`probe1b`(merge-base `2e67e1d94`에서 각 5행)가 `ERROR: Outer join query optimization failed.`로 실패합니다. `FROM` 축약 후 남은 `spec`과 `on_cond`의 `location`을 새 인덱스로 다시 매겨야 합니다.
- **2. `qo_gbp_exact_digits()` `PT_CAST` 반올림 자리올림 누락 (`src/optimizer/rewriter/query_rewrite_select.c:5450-5459`)**
  - `qo_gbp_exact_digits()`가 `PT_CAST`를 `p1 - s1 <= *prec - *scale`로만 검사해 소수부 반올림 자리올림(`round-carry`, 예: `999.99` `NUMERIC(5,2)` -> `NUMERIC(3,0)`/`NUMERIC(4,1)`에서 `1000`)을 놓칩니다. 파생 테이블이 바깥 `WHERE`/`JOIN`에서 탈락할 행까지 먼저 계산하므로 `probe2`에서 merge-base(`2e67e1d94`)가 `'A' | 1000`을 반환하는 반면 `ea498226f8`은 `debug / optdebug / release` 모두 `ERROR: Data overflow on data type "numeric".`을 냅니다. `s1 > *scale`이면 `p1 - s1 + 1 <= *prec - *scale`을 요구하거나 거부해야 합니다.
- **3. `query->info.query.orderby_for` 미검사·미치환 (`src/optimizer/rewriter/query_rewrite_select.c:5874-5880, 6128-6132, 6744-6750, 6860-6868, 6881-6886`)**
  - `qo_gbp_analyze()`, `qo_gbp_needed_columns()`, `qo_gbp_transform()`이 `query->info.query.orderby_for`(`ORDER BY ... FOR ORDERBY_NUM()` 조건절)를 건너뛰어 `ORDER BY`와 `GROUP BY`가 다를 때 `orderby_for`가 그대로 남습니다. 실측(`debug / optdebug / release` 공통)에서 유효 질의(`ORDER BY 2 DESC FOR ORDERBY_NUM() <= 5 AND o.cust_id > 0`)는 merge-base의 5행 대신 `ERROR: Execute: Internal error- reporting semantic error.`로 실패하고, `... AND sum(o.amount) > 0`은 merge-base의 `Semantic` 오류 대신 바깥 `PT_SELECT_INFO_HAS_AGG` 소거로 `(NULL, NULL)` 1행을 반환합니다. `orderby_for`도 검증·치환 대상에 넣거나 단순 제한 외에는 거부해야 합니다.
- **4. `qo_gbp_is_image_equal()`이 `MONETARY`·`DOUBLE` 허용 (`src/optimizer/rewriter/query_rewrite_select.c:5472-5480`, `src/parser/parse_tree.h:133-141`)**
  - `PT_IS_NUMERIC_TYPE`에 `PT_TYPE_MONETARY`와 `PT_TYPE_DOUBLE`(`LOGICAL` 포함)이 들어 있어 `qo_gbp_is_image_equal()`이 `true`를 반환합니다. CUBRID는 `$10.00`과 `\10.00`을 액수만 비교하고 `-0.0`과 `0.0`을 같게 비교하므로, `probe5-flip`에서 `SELECT c.grp, MIN(o.m), MAX(o.m)` 및 `MIN(o.d), MAX(o.d)`가 merge-base와 `NO_PUSH_GROUP_BY`의 `$10.00`, `-0.0` 대신 `ea498226f8`(`debug / optdebug / release` 공통)에서는 `gbp_1`의 `cust_id` 정렬 순서로 `\10.00`, `0.0`을 반환합니다. `PT_TYPE_MONETARY`, `PT_TYPE_FLOAT`, `PT_TYPE_DOUBLE`을 제외해야 합니다.

### Non-blocking

- **5. 코드 정리 및 문서·선언 위생 (`src/optimizer/rewriter/query_rewrite.c:736`, `query_rewrite_select.c:5157-5188, 5379-5386, 5570, 5625, 6677-6678`)**
  - `query_rewrite.c:736`("the planner can cost it as it is")와 `query_rewrite_select.c:6677-6678`("the caller works on a copy, or has checked...")에 구 비용 기반 설계 주석이 남아 있습니다. `ea498226f8` 이후 `qo_gbp_check_output_pre()`의 `prec`/`scale`(5570, 5625)이 쓰기 전용으로 남았고, `5/10/19`(5379-5386)는 `dbtype_def.h:651-657`의 `DB_*_PRECISION` 상수로 대체할 수 있으며, 전방 선언(5157-5188)에 `qo_gbp_exact_digits`/`qo_gbp_widen_sum_arg`가 빠지고 `qo_gbp_is_connected`/`qo_gbp_is_candidate` 순서가 정의와 어긋납니다.

## JIRA -> Engine PR

| JIRA 명세 항목 (`CBRD-28183`, `design.md`, `test.md`) | PR `#8620` (`ea498226f8`) 반영 여부 및 비고 |
|---|---|
| T1~T8 대상/제외 SQL 규칙 및 `NO_PUSH_GROUP_BY` 힌트(시스템 파라미터 없음) | 충족 (`PT_HINT_NO_PUSH_GROUP_BY` bit 50, `cbrd_28183.sql`로 동작 확인) |
| 비용 기반 재작성 (`qo_gbp_plan_cost`로 파생+바깥 플랜 비용 비교) | **미충족 (JIRA 갱신 필요):** `4d111b734c`에서 플래너 비용 비교를 제거하고 통계 휴리스틱(`qo_gbp_is_sure_gain`, 도달률 50% / 8행 접힘)으로 전환했으나 티켓 본문과 `design.md`가 구 설계 상태 |
| 클릭 카운터(`with_increment`) / `ORDERBY_NUM` 제외 (`design.md`) | **미충족:** `orderby_for` 미검사(Blocking 3), `with_increment` 명시 검사 없음 |
| `NUMERIC`/`FLOAT` `AVG` 및 `FLOAT`/`DOUBLE` `SUM` 제외 | 충족 (코드 차단 및 PR 제한 명시; `NUMERIC` `SUM` 40자리 반올림 허용은 Greptile 합의) |
| 관련 이슈 `CBRD-28181` (`#8663`, `OPEN`) | **후속 연동 필요:** `#8663` 선병합 후 `#8620` 파생 블록에 `PT_SELECT_INFO_GBY_ORDER_FREE` 추가 필요 |

## TC PRs

- **공개 TC (`CUBRID/cubrid-testcases#4310`, `tc/pr-8620@dab87e8b95`, OPEN — Request changes):**
  - `sql/_36_guava/cbrd_28183/cases/cbrd_28183.sql` (+114), `answers/cbrd_28183.answer` (+1343), `sql/_34_fig/cbrd_24252/answers/cbrd_24252_31.answer` (+30/-16). TC `develop` drift 없음.
  - `cbrd_28183.answer` 파일 권한이 `100755`로 커밋되어 `100644`로 바꿔야 하며, Blocking 1~4 수정 후 4건의 회귀 케이스를 추가해야 합니다.
- **비공개 TC (`CUBRID/cubrid-testcases-private-ex#5000`, Draft `a89c507884`):** 봇 초기 커밋만 있고 변경 파일 0건 (유지/정리 확인 요청).

## TLA+ Verification

- 면제 (사용자 요청으로 TLA+ 단계 스킵)

## Runtime Verification

- **CTP SQL (`_36_guava/cbrd_28183`, `_34_fig/cbrd_24252`, `tc/pr-8620@dab87e8b95`):**
  - Merge-base `2e67e1d94` (CI `optdebug`): 33/35 통과, 2건(`cbrd_24252_31.sql`, `cbrd_28183.sql`) 실패 — 전체 diff에서 실행 계획/trace 차이만 확인, 데이터 행 차이 0건, core 0건.
  - PR `#8620` HEAD `ea498226f8` (로컬 `optdebug` 빌드): 35/35 통과 (`fail=0`, `cores=0`).
- **CS-mode custom probes (`pr8620b` vs `pr8620h`, `optdebug`):** Blocking 1(`probe1a`/`1b`), 2(`probe2`), 3(`probe 6a-2`/`6a-3`), 4(`probe5-flip`) 모두 재현·확인.
- **`use_system_malloc=yes` + `MALLOC_CHECK_=3 MALLOC_PERTURB_=165` (`ea498226f8`):** `cbrd_28183.sql` 및 비실패 프로브 전체 `exit=0`, 서버 `.err` 로그에 힙 손상/어설션 없음.
- **CI 상태:** `ea498226f8`에서 정적 검사 5종 통과, `/run all`은 미실행 상태이므로 수정 후 `/run all` 재실행 필요.
