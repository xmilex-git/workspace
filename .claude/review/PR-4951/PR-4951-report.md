# PR #4951 코드 리뷰 보고서

**PR:** [CUBRID/cubrid-testcases#4951](https://github.com/CUBRID/cubrid-testcases/pull/4951)
**제목:** [CBRD-28247] Extend the testcase with cases for a CTE that returns rows, two CTEs, and PREPARE/EXECUTE
**작성자:** kimhak-tech
**HEAD SHA:** `bdfbfd829742840818c5aa1ad691ebec61b655b8` (develop merge-base `e2cc911db`; GitHub merge ref `edf93e749` = develop `7d426158d` + 이 PR)
**JIRA:** CBRD-28247 (Correct Error, Test, assignee 송일한) / 연관: CBRD-28126. 엔진 수정 CUBRID/cubrid#8556 (`46957b87d6`), CUBRID/cubrid#9133 (`8a4a85407e`), 둘 다 머지됨
**TC PR:** 이 PR 자체가 TC-only PR (cubrid-tc-author review mode 기준)
**리뷰 일시:** 2026-12-14
**리뷰 결정:** CUBRID/cubrid-testcases#4951 Approve (지적 없음, 리뷰 세션 판단 P41)

> **TL;DR** (Non-blocking): 지적 없음. 세 케이스의 결과값을 데이터에서 손으로 계산한 값과 답안이 같고, #9133 이 들어간 최신 develop optdebug 에서 `_26_2h` 269건과 CCI run 이 모두 통과한다.

## Summary

- **변경 요약**: 기존 `cbrd_28247.sql` 에 Case 2(행을 내는 CTE, 캐시 플랜 3회), Case 3(실행기를 각자 가진 CTE 둘), Case 4(PREPARE 1회, EXECUTE 4/1/4)를 더한다. Case 1 과 답안 기존 줄은 그대로.
- **주요 이슈**: 없음
- **확인 필요 사항**: 없음. 작성자의 질문(Case 3 위치)에는 이 TC 에 두자고 답한다.

---

## Findings

없음

## JIRA -> Engine PR

해당 없음. 엔진 PR 두 개는 이미 머지되었고 이 리뷰의 대상이 아니다.

## TC PRs

| 시나리오 | 근거 | 판정 |
|---|---|---|
| 캐시 플랜 재실행에서 CTE 결과가 남거나 두 번 채워지면 숫자가 바뀜 | c = {1 x5, 2 x10, 4 x5} 에서 Case 2 = n^2 (25/100/25), Case 3 = n^3 (125/1000/125), Case 4 bind 1 = 1 x5 -> `2 1.00 25` 한 줄. 답안과 같음 | 충족 |
| 병렬 부질의 실행기가 실제로 돔 (positive control) | Case 2/3 trace: 바깥 `SUBQUERY` 와 CTE 안 `SUBQUERY` 에 `parallel workers` 줄, serial 짝 trace 는 같은 노드에 그 줄 없음. Case 4 는 SQL-level EXECUTE 뒤 trace 가 null 이라 Case 2 로 대신(주석) | 충족 |
| 수정 전 빌드에서 실패 | 작성자: 1ecb2e7 (#8556 이전) 에서 Case 2, Case 4 단독 실행이 `push_task` assert 로 서버 종료. Case 3 은 trace 만 다름(헤더에 명시) | 작성자 증거 |
| #9133 이후 develop 통과 | 작성자 빌드 2997/3266/3331 은 모두 #9133 이전(`merge-base --is-ancestor`). 최신 develop 에서 새로 실행(아래) | 충족 |
| 파생 테이블 형태 | #9133 의 TC `cbrd_28247_derived_table.sql` (#4953) 가 덮음. 이 PR 머지 뒤 우리가 Case 5 로 옮기는 후속 PR 을 연다 | 해당 없음 |

- 파일 검토: 헤더에 `;`, `--`, `'`, `?` 없음. `Coverage:` 4줄 = evaluate 4개. `set trace on/off` 4/4, 마지막 off. prepare 2개 deallocate, 테이블/뷰 모두 drop. `NO_PARALLEL_SUBQUERY` 는 develop `csql_grammar.y:24591` 힌트 표에 있음. 새 이름 `t_ra`, `t_rb`, `v_rb*`, `q_cte*` 는 develop `sql/`, `medium/` 에 없음.
- Case 3 위치: `qexec_execute_ctes_first ()` 는 #8556 이 이 이슈를 위해 넣은 경로이고, #9133 의 `delete_parallel_query_executors ()` 는 child executor 가 있을 때 두 번째 walk 로 지운다. Case 3 은 CTE 본문 두 블록에 child executor 를 두고 캐시 플랜을 세 번 돌리므로 그 walk 를 매번 지난다. 이 TC 에 둔다.
- 판정: 통과.

## TLA+ Verification

해당 없음. diff 는 `sql/_13_issues/_26_2h/` 의 case 1개와 answer 1개이고 엔진 코드가 없다.

## Runtime Verification

- 엔진: CI 아카이브 develop `67d510a07b` debug 슬롯(optdebug, `~/optdebug/CUBRID-cbrd28247-dev`). #8556, #9133, 오늘 들어온 CBRD-27460 포함.
- TC ref: `edf93e749` (GitHub `refs/pull/4951/merge`, develop `7d426158d` + `bdfbfd8297`). CTP `42b3fa7` (cubrid-testtools#820 포함).
- `just ctp sql _13_issues/_26_2h`: run `sql-20261214T065900Z-306754`, `RESULT: PASSED (fail=0, total=269)`, cores 0. `cbrd_28247` 와 `cbrd_28247_derived_table` 이 한 DB 에서 함께 돈다.
- `just ctp sql_by_cci _13_issues/_26_2h/cases/cbrd_28247.sql`: run `sql_by_cci-20261214T070239Z-349460`, `RESULT: PASSED (fail=0, total=1)`, cores 0. `.answer_cci` 없이 `.answer` 와 같음(작성자가 로컬에서 못 본 CCI 확인).
- 반복 실행(결정성)은 작성자의 3266 3회를 인용하고 다시 돌리지 않았다. release 빌드는 돌리지 않았다.
- §4 코드 리딩 Workflow 는 돌리지 않았다(리뷰 세션 판단): 이 PR 은 #8556 경로의 케이스를 더할 뿐이고, 판정 근거는 #9133 diff 와 develop 코드를 직접 읽은 것이다.
