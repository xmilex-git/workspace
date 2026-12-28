# PR #9506 코드 리뷰 보고서

**PR:** [CUBRID/cubrid#9506](https://github.com/CUBRID/cubrid/pull/9506)
**제목:** [CBRD-28710] Keep the order of an ordered inline view only for ROWNUM in the block that reads it
**작성자:** HyunukLee
**HEAD SHA:** `08d0c83733` (develop merge-base `531e34d0c7`)
**JIRA:** CBRD-28710 (Correct Error, Resolved) / 연관: CBRD-29244, CBRD-28446, CBRD-26722
**TC PR:** CUBRID/cubrid-testcases#5418 (`479227e770`) / CUBRID/cubrid-testcases-private-ex#6185 (draft, 변경 없음)
**리뷰 일시:** 2026-12-28
**리뷰 결정:** 엔진 PR Comment, TC PR Comment. shparkcubrid 의 변경 요청이 열려 있고, 받아들이면 엔진 코드와 답안이 바뀐다.

> **TL;DR** (작성자 확인 필요): 보장하기로 한 ROWNUM 과 LIMIT 은 직렬 실행과 같은 값을 냅니다. 새로 찾은 머지를 막을 문제는 없습니다. 최상위 SELECT 의 행 순서(shparkcubrid 요청)는 작성자의 답이 남아 있습니다.

## Summary

- **변경 요약**: 정렬된 뷰의 순서를, 그 뷰를 바로 읽는 블록의 ROWNUM 과 LIMIT 에서만 지키고 나머지는 다시 병렬로 읽는다.
- **주요 이슈**: 없음 (이미 제기된 최상위 SELECT 순서는 Existing Comments)
- **확인 필요 사항**: Remarks 의 "보장하지 않는 형태" 목록에 빠진 형태 두 가지

---

## Findings

### Non-blocking (should consider)

1. PR 본문 Remarks: 자체 ORDER BY 가 없는 `GROUP_CONCAT`, `JSON_ARRAYAGG` 와 `over ()` 의 `first_value`, `last_value`, `lag` 가 목록에 없다. develop 은 3회 모두 직렬과 같고, 이 PR 은 실행마다 다르다.
   `select group_concat(x.a) from (select distinct a, id, b from px_ord order by a, id) x`
   -> develop `1,3,5,7,...` 3회, PR `1,3,5,...` / `6367,6368,...` / `12446,12447,...`
2. PR 본문 Remarks: 뷰를 바로 읽는 블록이라도 `row_number() over (partition by c)` 처럼 키가 있는 분석 함수가 함께 있으면 ROWNUM 이 실행마다 다르다. develop 과 #9212 이전 빌드도 같으므로 이 PR 이 만든 문제는 아니다. 보장 범위를 적은 문장과 어긋나서 한 줄이 필요하다.

## 문제 판정

**실제 문제.** 순서를 정하지 않는 자리(COUNT, GROUP_CONCAT 등)까지 develop 이 직렬로 읽는다. develop `60f8fbe` 의 trace 에서 `GROUP_CONCAT` 블록의 temp scan 은 직렬이고, head 는 worker 4개로 읽는다. 인덱스가 구동하는 hash join 의 ROWNUM 은 develop 에서 직렬과 다르다(TC Case 5 가 develop 에서 NOK). 범위 축소는 CBRD-29244 에서 정한 스펙이다.

## JIRA -> Engine PR

기준: CBRD-28710 의 "보장 범위 (2026-12-24 변경)" 와 CBRD-29244 의 제안.

| 항목 | PR 상태 | 판정 |
|---|---|---|
| 정렬된 뷰를 바로 읽는 블록의 ROWNUM 유지 | s1~s3 의 해당 질의가 PR 5회 모두 직렬 값과 같음. 키 있는 분석 함수가 함께 있을 때만 예외(Finding 2) | 부분 |
| ORDER BY 없는 LIMIT 유지 | LIMIT, OFFSET, `over ()` 와 함께 쓴 LIMIT 모두 같음 | 충족 |
| 나머지는 병렬로 되돌림 | trace 에서 temp scan 이 `parallel workers: 4` | 충족 |
| 보장하지 않는 형태를 안내 | Remarks 에 적음. 두 가지 빠짐(Finding 1, 2), 최상위 SELECT 는 이미 지적됨 | 부분 |

CBRD-29244 는 이 PR 이 머지되면 코드 수정 없이 닫는다(hu lee, 2026-12-24).

## develop 대비 달라지는 것

8만 행, 병렬도 8, optdebug. 값이 어긋난 곳은 정렬 키가 뒤바뀐 인접 행의 수.

| 형태 | develop | head | 문제 해결에 필요한가 |
|---|---|---|---|
| 뷰를 한 단 더 거친 ROWNUM, LIMIT | 직렬 값 | 실행마다 다름 | 예 (스펙) |
| `GROUP_CONCAT`, `JSON_ARRAYAGG`, `over ()` 의 `first_value` 등 | 직렬 값 | 실행마다 다름 | 예 (목록에 없음, Finding 1) |
| 최상위 SELECT 가 UNION ALL 뷰, DISTINCT 파생 테이블을 그대로 반환 | 0곳 | 3곳 (#9212 이전 빌드도 3곳) | 작성자 답 대기 |
| 페이징: `select … from (select rownum rn, … where rownum <= M) where rn > N` | 0곳 | 0곳 (바깥 블록이 병합됨) | 달라지지 않음 |
| 같은 페이징에 `NO_MERGE` | 0곳 | 3곳, `rn` 값은 맞음 | 최상위 SELECT 와 같은 건 |
| 인덱스가 구동하는 hash join 의 ROWNUM | 실행마다 다름 | 직렬 값, 작성자 측정 1,013 -> 1,212 ms | 예. CBRD-28446 의 규칙(ROWNUM 아래 index scan 은 직렬)을 exchange 가 깨던 것이라 막지 않음 |

## TC PRs

| 시나리오 | 근거 | 판정 |
|---|---|---|
| ROWNUM, LIMIT 이 뷰 순서를 따름 (파생 테이블, CTE, GROUP BY 뷰, LEFT OUTER, 2단 probe) | Case 1~9 | 충족 |
| ROWNUM 이 있으면 list 비용을 직렬로 계산 | Case 10, 11 (plan) | 충족 |
| 순서를 보지 않는 블록은 병렬 | Case 13, 14, 17~23 (trace) | 충족 |
| 세션 변수, serial 은 행마다 한 번 | Case 15, 16 | 충족 |
| heap 이 구동하는 hash join 은 ROWNUM 이 있어도 exchange 유지 | Case 12 (trace) | 충족 |
| `over ()` 정렬은 ROWNUM, LIMIT, CONNECT BY 에서만 직렬 | Case 24~27 | 충족 |
| 최상위 SELECT 의 행 순서 | 없음 | 요청을 받아들이면 필요 |

- `cbrd_28710.sql` 은 head 빌드에서 답안과 다른 줄 0, develop 빌드에서 6(Case 5 의 값, Case 5, 13, 26 의 trace). TC PR 본문의 설명과 같다.
- 케이스와 답안이 짝이 맞는다. 요청을 받아들이면 Case 13 의 trace 도 바뀔 수 있다.

## TLA+ Verification

해당 없음. 바뀐 곳은 클라이언트의 플랜 생성(`px_scan_checker.cpp`, `query_planner.c`, `query_graph.c`)과 `qexec_execute_analytic ()` 의 분기 하나이고, 스레드가 함께 쓰는 상태나 그 순서를 바꾸지 않는다.

## Runtime Verification

- 빌드: gha-ci run 52187971176 의 optdebug. head `8242eba6b7`(develop `60f8fbe` 와 합친 PR), develop `60f8fbe`, #9212 이전 `e8ea193be6`. CS 모드.
- 질의 84개: s1, s2 는 61개, s3 는 16개, s4 는 7개. PR 5회(s4 는 3회), develop 2~3회, #9212 이전 3회. 비교 기준은 PR 빌드의 직렬 DB(`parallelism=1`, `max_parallel_workers=1`).
- ROWNUM 을 메모리 hash join, `order by`, 상관 부질의, GROUP BY 와 함께 쓴 형태도 직렬 값과 같다.
- CI: sql, medium, sql_by_cci 통과. shell 실패 3건(cbrd_28802, _06_partition_extend, bug_xdbms913)은 최근 120개 run 중 9, 25, 4개에서 같은 케이스가 실패해 이 PR 과 무관하다.
- develop `45db690359` 와 충돌 없이 합쳐진다(빌드는 하지 않음). #9375 가 고친 `inst_num ()` 재평가와 `keep_input_order` 는 겹치지 않는다.

## Existing Comments

| 작성자 | 내용 | 상태 |
|---|---|---|
| shparkcubrid (Changes requested) | 최상위 SELECT 가 list 를 그대로 돌려줄 때 직렬로 읽기 | 작성자 답 없음. 우리 실행도 같은 결과 |
| beyondykk9 | 같은 건, #9391 과 TC 5305 와의 충돌 | 작성자 답 없음 |
| greptile (P1) | `GROUP BY k ORDER BY k` + `over ()` 의 순서가 깨짐 | 틀림. `mq_rewrite_aggregate_as_derived ()` 가 GROUP BY 를 안쪽으로 내리고 ORDER BY 는 분석 함수 뒤에 정렬한다. 5회 모두 0곳 |
