# PR #8676 코드 리뷰 보고서

**PR:** [CUBRID/cubrid#8676](https://github.com/CUBRID/cubrid/pull/8676)
**제목:** [CBRD-28206] Emit the NULL-extended row of a merge RIGHT OUTER JOIN only for right rows no left row matched
**작성자:** HyunukLee
**HEAD SHA:** `3c1f47820a3944a01cede264f19d48c442c57792` (develop merge-base `baf3db02070df6e4e6e1a5a932b9721357615e05`)
**JIRA:** CBRD-28206 (Correct Error, Open) / 연관: CBRD-27992 (Resolved), 본문 언급 CBRD-28205 (Open, PR #8675)
**TC PR:** CUBRID/cubrid-testcases#4375 (`tc/pr-8676` `d3b5447a35e6`, Draft) / CUBRID/cubrid-testcases-private-ex#5072 (`tc/pr-8676` `dfcd0d3b3901`, 빈 Draft)
**리뷰 일시:** 2026-11-25
**리뷰 결정:** 엔진 PR #8676 Approve / TC PR #4375 Approve / TC PR #5072 리뷰 생략

> **TL;DR** (Non-blocking): 엔진 변경(`src/query/query_executor.c` 1개 파일, +158/-12)에서 정합성·메모리·동시성·컨벤션 결함이 발견되지 않았다. merge RIGHT OUTER JOIN의 키 그룹별 미매칭 오른쪽 튜플 정산 4개 지점과 오류 경로 정리가 코드와 optdebug CS 실행에서 모두 일치하며, TLA+ 단계는 사용자 요청으로 생략했다.

## Summary

- **변경 요약**: `qexec_merge_list_outer()`가 during-join 항(조인 결합 시점에 평가되는 비-키 ON 조건)이 있는 RIGHT OUTER merge join에서 키 그룹의 첫 왼쪽 행 실패 즉시 NULL 확장 행을 내지 않고, 그룹별 매칭 플래그(`inner_matched[]`)를 기록해 그룹 종료 4개 지점에서 미매칭 오른쪽 행만 정산하도록 변경
- **주요 이슈**: 없음 (CI `sql_by_cci` 실패 2건은 TC 브랜치 skew로 확인)
- **확인 필요 사항**: 없음

---

## Findings

없음

## JIRA -> Engine PR

CBRD-28206 Expected Result 3건은 CI와 로컬 optdebug 검증에서 모두 충족했다. JIRA에 `design.md`/`test.md`/`test_result.md` 첨부는 없다.

| 항목 | PR 상태 | 판정 |
|---|---|---|
| Expected Result Q1: `(2,100) (NULL,200) (NULL,300)` | CI `cbrd_28206.sql` J1 ok, 로컬 CTP A/B(base 4행 NOK -> head 3행 OK), 힌트 없는 merge(CS optdebug) 일치 | 충족 |
| Expected Result Q2: `(2,10,100) (NULL,NULL,200) (NULL,NULL,300)` | CI `cbrd_28206.sql` J2 ok, 로컬 CTP A/B(base 4행 NOK -> head 3행 OK), 힌트 없는 merge 일치 | 충족 |
| Expected Result 다른 형태(g1/g2): `(2,1,2), (NULL,2,2)` | CI `cbrd_28206.sql` J3 ok, 로컬 CTP A/B(base 3행 NOK -> head 2행 OK), 힌트 없는 merge 일치 | 충족 |
| `design.md` 변경 항목 / 미정 항목 | JIRA 첨부 없음 (PR 본문 Implementation에 설계·검증 요약 기재) | 미첨부 |

연관 이슈: `CBRD-27992`(왼쪽이 조인 결과인 RIGHT OUTER JOIN 힌트 무시, PR #8457 해결)와 PR Remarks의 `CBRD-28205`(ON 항 분류, 별도 PR #8675 진행 중)는 별개 결함이며 이 PR의 해결 대상이 아니다.

## TC PRs

엔진 PR 검증 항목과 JIRA 재현 질의 기준 시나리오 점검 결과다(`test.md` 미첨부).

| 시나리오 | 근거 | 판정 |
|---|---|---|
| JIRA Q1, Q2, g1/g2 | #4375 `cbrd_28206.sql` J1, J2, J3 | 통과 |
| 다대다 키 그룹(처음/중간/마지막 통과, 전부 실패, NULL 키, 한쪽만 있는 키) | #4375 `cbrd_28206.sql` M1, M2 | 통과 |
| 4개 정산 지점 각각 미매칭 행(site 1~4) | #4375 `cbrd_28206.sql` M1(k=6,7,11), J1, J3, B1 | 통과 |
| LEFT 대칭 가드 | #4375 `cbrd_28206.sql` L1 | 통과 |
| 왼쪽이 LEFT JOIN 결과 + 왼쪽만 읽는 during-join 항 | #4375 `cbrd_28206.sql` J2, O1 | 통과 |
| 여러 페이지에 걸친 오른쪽 키 그룹(20x200) | #4375 `cbrd_28206.sql` B1 | 통과 |
| 빈 입력, 다중 컬럼 키, 힌트 없는 merge(`optimizer_enable_merge_join=yes`) | 엔진 PR 본문 SA 검증에만 기재, #4375 미포함 (로컬 CS optdebug T2/T5/T10 PASS 확인) | 미포함 (선택 검토) |

- **CUBRID/cubrid-testcases#4375** (`tc/pr-8676` `d3b5447a35e6`, Draft): `cbrd_28206.sql`과 `cbrd_28206.answer` 짝이 맞고 헤더 주석에 `;`가 없으며 시작/끝 `drop table if exists`와 `order by`를 갖췄다. PR 본문의 전/후 판정(base에서 J1~J3·M1·M2·O1·B1 NOK, L1 OK; head에서 전부 OK)이 로컬 CTP A/B 결과와 일치한다.
- **CUBRID/cubrid-testcases-private-ex#5072** (`tc/pr-8676` `dfcd0d3b3901`, Draft): 변경 파일 0건. SQL 정합성 건으로 별도 shell TC가 필요 없어 리뷰 불필요.

## TLA+ Verification

- 판정: **미실행 (사용자 요청으로 생략)** — 사용자 지시(`tla 단계는 스킵하고 진행`)에 따라 Step 3d(`cubrid-tla`)를 건너뛰었다.

## Runtime Verification

- **정적 점검 근거**: `qexec_merge_list_outer()`의 `inner_sid`는 `make_mergelist_proc()`(`plan_generation.c:614`)에서 항상 `scan_pred == NULL`로 열리고 `QPROC_SINGLE_OUTER`는 `JOIN_INNER` 전용(`plan_generation.c:359`)이다. `setobj_compare_order()`가 `NULL`을 비-NULL보다 앞에 두므로 `group_cnt > 0`에서 `val_cmp == DB_LT`는 도달할 수 없고, `qexec_merge_outer_add_unmatched_inners()`의 `assert_release(false)`(`query_executor.c:10258`)는 고정된 임시 리스트 파일(`QFILE_LIST_ID`)의 `group_cnt` 재스캔 중 `S_END` 불변식 위반 경로에서만 닿는다. `db_private_realloc`(스레드 사설 힙 재할당) 실패 시 `hl_lea_realloc()`이 `ER_OUT_OF_VIRTUAL_MEMORY`를 설정하고 기존 `inner_matched`를 `exit_on_end`에서 `db_private_free_and_init()`으로 해제한다. RIGHT merge가 `ORDER BY` 정렬 생략을 하지 않는다는 Remarks 주장도 `query_planner.c:4925`에서 확인했다.
- **CI (gha-ci run `45528999366`, head `3c1f47820a39`, `tc/pr-8676` `d3b5447a35e6` / `dfcd0d3b3901`)**:
  - `build (debug/optdebug)` pass, `build (release)` pass, `test_sql` (optdebug, 17,856건; `cbrd_28206.sql` shard 09 ok 0.105s) pass, `test_medium` (optdebug, 975건) pass, `test_shell` (optdebug, 3,665건) pass.
  - `test_sql_by_cci` (release, 17,856건): 2건 fail (`cbrd_28202.sql` 6줄 diff, `cbrd_27752.sql` 2줄 diff — 모두 `autocommit off;` `Error:-493`). `tc/pr-8676`이 `cubrid-testcases` develop 대비 36커밋 뒤처져 #4405/#4406 수정 전 커밋을 쓴 skew(엔진 기준 커밋과 TC 브랜치 기준 불일치 실패)이며 PR #8675(run `45561261763`)에서도 같은 2건이 실패했다. `cbrd_28206.sql` 자체는 shard 09 ok(0.092s).
- **로컬 CTP Fail-before / Pass-after (`just ctp sql _36_guava/cbrd_28206`, `PR=8676` `d3b5447a35e6`, optdebug CI tarball)**:
  - merge-base `baf3db02070d` (`libcubrid.so` `f0b9d6ac...`): NOK (13줄 diff — J1/J2/J3/M1 중복 NULL 행, M2/O1/B1 FAIL, L1 PASS).
  - PR head `3c1f47820a39` (`libcubrid.so` `f6dc6cb0...`): OK (fail=0, total=1, 0줄 diff).
- **로컬 CS optdebug 및 메모리 검증 (`en_US.utf8`, `data_buffer_size=512M`, `parallelism=4`, `use_system_malloc=yes` + `MALLOC_CHECK_=3 MALLOC_PERTURB_=165`)**:
  - 다중 컬럼 키(2번째 컬럼 NULL 포함), `exit_on_end` 6개 조합(1/2/3행 x 후속 그룹 유무), site 2 3개 분기 + site 1, 빈 입력/전부 NULL, 300행 멀티페이지 3모드(전부/일부/0 매칭), `utf8_en_ci`, 힌트 없는 merge(`optimizer_enable_merge_join=yes`, `max_hash_list_scan_size=0`), `INT`/`NUMERIC` 혼합 키, `SET`/`MULTISET`/`SEQUENCE` NULL 원소 키 모두 head에서 `USE_NL`과 일치(base에서는 T1a/T1b/T2/T3c~f/T6/T8/T10/PSET/PMS 실패).
  - 그룹 도중 `1/0` 오류 경로(`pending_group_cnt > 0` 및 `group_cnt == 0`)에서 정상 오류 반환, 일반·`use_system_malloc=yes` 서버 `.err` 로그 모두 assert·리소스 트래커 누수·크래시 0건.
- **Develop drift**: merge-base `baf3db020` 이후 develop 54커밋 중 `src/query/query_executor.c` 변경 4건(`5eb6d8310`, `a9b8876f4`, `30eb0c4b8`, `dae48c05e`) 모두 `qexec_merge_*`와 무관.
