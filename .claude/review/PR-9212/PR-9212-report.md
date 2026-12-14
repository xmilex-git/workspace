# PR #9212 코드 리뷰 보고서

**PR:** [CUBRID/cubrid#9212](https://github.com/CUBRID/cubrid/pull/9212)
**제목:** [CBRD-28710] Scan an ordered list serially when its row order is observed
**작성자:** HyunukLee
**HEAD SHA:** `58ab6799a90f5fac25529845278b67f03a18b4e6` (develop merge-base `e0cedd82439b`)
**JIRA:** CBRD-28710 (Correct Error, Confirmed, assignee hulee) / 연관: CBRD-26722 (회귀 원인), CBRD-28446 (같은 원인의 ROWNUM 형태, 이미 머지)
**TC PR:** CUBRID/cubrid-testcases#5040 (`tc/pr-9212` 83cea9e9ba) / CUBRID/cubrid-testcases-private-ex#5790 (draft, 변경 없음)
**리뷰 일시:** 2026-12-14
**리뷰 결정:** 엔진 PR Approve 6327628545 + 인라인 1건(Non-blocking), TC #5040 Approve 6327628840, private-ex #5790 리뷰 없음(변경 없음)

> **TL;DR** (Non-blocking): JIRA Q1~Q5는 merge-base 빌드에서 3회 모두 NOK, head 빌드에서 3회 모두 OK입니다. 다만 정렬된 뷰가 hash join을 구동하면 CBRD-28345의 probe exchange가 probe 행을 워커에 나눠 INSERT … SELECT의 AUTO_INCREMENT 순서가 여전히 섞입니다(develop도 같음).

## Summary

- **변경 요약**: `process_xasl_node_recursive ()`가 순서를 지닌 list를 순서에 기대는 블록이 읽을 때 그 list spec을 직렬로 묶고, 키 없는 분석 정렬(`over ()`)은 직렬로 정렬한다.
- **주요 이슈**: 직렬로 묶인 list가 hash join의 driving scan이면 probe exchange가 순서를 다시 섞는다.
- **확인 필요 사항**: probe exchange 형태를 이 PR에서 막을지, 후속 이슈로 넘길지.

---

## Findings

### Non-blocking (should consider)

1. `src/query/parallel/px_scan/px_scan_checker.cpp:1472` - 정렬된 list spec에 `ACCESS_SPEC_FLAG_NO_PARALLEL_SCAN`(병렬 scan 금지 플래그)을 걸어도, 같은 블록의 `XASL_HASH_PROBE_EXCHANGE_ELIGIBLE`(직렬 driving scan의 probe 단계를 워커에 나눠 주는 CBRD-28345 승격 허용 플래그)은 그대로 걸린다. `hjoin_px_exchange_maybe_setup ()`은 probe stage spec의 플래그만 보고 driving spec의 플래그는 보지 않는다 -> driving scan은 직렬로 읽지만 probe 결과가 워커별로 이어 붙여져 정렬 순서가 섞인다.
   ```sql
   insert into r (a, b) select /*+ ORDERED USE_HASH(t2) */ x.a, x.b
     from (select distinct a, id, b from t order by a, id) x, t2 where x.id = t2.id;
   ```
   head optdebug CS(10만 행): 3/3 NOK. trace는 `SCAN (temp ...)`에 parallel 줄이 없고 `SCAN (hash_probe: #1) (parallel workers: 2, ... input: exchange queue)`. `PARALLEL(1)`과 `USE_NL`은 OK, `NO_PARALLEL_SCAN` 힌트는 NOK. merge-base도 3/3 NOK라 develop에 있던 결함(pre-existing)이고 병렬 list scan과는 다른 경로이므로 Blocking이 아니다. 이 PR이 같은 조건(정렬된 list를 driving spec으로 읽고 블록이 순서를 무시하지 않음)에서 승격 플래그를 걸지 않게 할지, 후속 이슈로 넘길지 묻는다.

## JIRA -> Engine PR

기준: Expected Result가 JIRA 재현 조건에서 성립하고, 수정 항목이 구현되었는가. JIRA 첨부(`design.md`/`test.md`)는 없어 본문 "3. 수정"을 설계로 읽는다.

| 항목 | PR 상태 | 판정 |
|---|---|---|
| Q1·Q2 INSERT … SELECT AUTO_INCREMENT OK | base 3/3 NOK -> head 3/3 OK | 충족 |
| Q3 `row_number() over ()` OK | base NOK -> head OK (분석 정렬 직렬화 포함) | 충족 |
| Q4·Q5 통과 뷰 위 `row_number() over ()`·ROWNUM OK | base NOK -> head OK | 충족 |
| 대조(NO_PARALLEL_SCAN) OK | 양쪽 OK | 충족 |
| 수정: `is_ordered_list_source`·`is_input_order_free`·`mark_list_sources_unobserved`·`is_statement` 지연 | diff에 모두 있음 | 충족 |
| 수정: 키 없는 분석 정렬 직렬 | `qexec_execute_analytic ()`에서 `nkeys > 0`일 때만 `anl_px` 전달 | 충족 |
| 병렬 유지 주장(COUNT 래퍼 아래 통과 블록) | head T4 trace `parallel workers: 3 ... gather: buildvalue` | 충족 |

연관 이슈: CBRD-28446은 ROWNUM 형태만 고쳤고 이 PR이 나머지 형태를 덮는다. 판정: 충족 (hash join probe exchange 형태는 Finding 1, JIRA 범위 밖).

## TC PRs

기준: 엔진 PR 검증 표와 JIRA 재현의 시나리오가 TC PR에 있는가.

| 시나리오 | 근거 | 판정 |
|---|---|---|
| INSERT … SELECT DISTINCT+ORDER BY / ORDER BY+LIMIT / CTE / 통과 뷰 2단 / index로 생략된 ORDER BY | #5040 Case 1~5 | 충족 |
| `row_number() over ()` | Case 6 | 충족 |
| 통과 뷰 위 ROWNUM | Case 7 | 충족 |
| COUNT·SUM·MIN·MAX 래퍼 값과 병렬 유지 | Case 8, Case 10 trace | 충족 |
| 정렬된 list scan 직렬 + 뷰 안 heap scan·정렬 병렬 | Case 9 trace | 충족 |
| GROUP BY 키 아닌 열, GROUP_CONCAT, 클라이언트 행 순서 | PR 본문 로컬 검증에만 있음 | 미포함 |

파일 검토: case와 answer 한 쌍, 헤더 주석에 `;` 없음, 각 Case의 서명이 직렬 쌍둥이와 같다(13333692393720). gha-ci 49213805873(head, `tc/pr-9212` 83cea9e9)에서 `cbrd_28710.sql:ok`. 판정: 부분 (마지막 행). 미포함 세 형태는 JIRA Expected Result 밖이라 게시하지 않는다(P19).

## TLA+ Verification

해당 없음: diff는 XASL 생성 단계에서 클라이언트 스레드 하나가 `thread_local` 집합으로 spec 플래그를 정하는 코드와, `sort_listfile ()`에 병렬 인자를 넘길지 고르는 한 줄만 바꾼다. 스레드 사이에 공유하는 상태나 그 순서는 바뀌지 않는다.

## Runtime Verification

- CI 재사용: gha-ci 49213805873 (head 58ab6799, debug, `tc/pr-9212` 83cea9e9). build/medium/shell pass. sql 실패 4건(`cbrd_26006_float_numeric`)과 sql_by_cci 실패 62건(`issue_16066_BINARY_charset` 등)은 같은 기간 다른 런 20개 이상에서도 같은 목록이라 이 PR과 무관하다.
- 로컬 CS 서버 두 대: head = CI tarball pr/58ab6799 debug(optdebug, libcubrid sha256 b9136727…), base = develop/e0cedd82 debug(c5e56df4…). conf는 엔진 기본값 + `data_buffer_size=512M`, `sort_buffer_size=2M`. JIRA 재현 데이터 10만 행.
  - JIRA Q1~Q5: base 3/3 NOK, head 3/3 OK, 대조 양쪽 OK.
  - P3 hash join 형태: base 3/3 NOK, head 3/3 NOK (trace 위 Finding 1).
  - P4 `sum(@s := @s + x.a)`: head·base 3/3 모두 직렬 값 166671823448687과 같다.
  - P5 GROUP BY 키 아닌 열: 양쪽 같음 (base에서도 틀리지 않아 판별력 없음).
- 실행 스크립트와 출력은 리뷰 뒤 정리했다(위 수치가 기록).

## Existing Comments

| 코멘트 | 요지 | 리뷰어 확인 |
|---|---|---|
| greptile 4909659882 (P1) | 집계 인자의 세션 변수 대입을 `mark_list_sources_unobserved ()`가 놓친다 | 정적으로는 맞다(`check<false>(XASL_NODE *)`가 집계 flag를 `temp`에만 모음). 직접 형태 P4는 head 3/3 직렬 값과 같아 재현 안 됨. 작성자가 스레드에서 답할 항목 |
| greptile 4909659900 (P2) | 비재귀 CTE 통과 본문이 COUNT 아래에서 병렬을 잃는다 | 한 번만 참조한 CTE(T5)는 head도 parallel 유지, 재현 안 됨. 두 번 참조한 CTE는 돌리지 않음. 작성자가 스레드에서 답할 항목 |
