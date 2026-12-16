# PR #9212 코드 리뷰 보고서 (r5)

**PR:** [CUBRID/cubrid#9212](https://github.com/CUBRID/cubrid/pull/9212)
**제목:** [CBRD-28710] Scan an ordered list serially when its row order is observed
**작성자:** HyunukLee
**HEAD SHA:** `f0f8b4cd251b080a36685f2c0c5dc5a28e273a4e` (develop merge-base `89c0e7a6e2`; r4 `c5fb24ff65` 위 커밋 4개 `f3daac37d1`, `bb6a08f146`, `866186427b`, `f0f8b4cd25`)
**JIRA:** CBRD-28710 (Correct Error, Confirmed, assignee hulee) / 연관: CBRD-26722, CBRD-28446, CBRD-28345, 후속 CBRD-29019 (순서 보존 gather, 작성자 등록)
**TC PR:** CUBRID/cubrid-testcases#5040 (`tc/pr-9212` `342902e604`, Case 16~24 추가) / CUBRID/cubrid-testcases-private-ex#5790 (draft, develop 대비 변경 파일 0개)
**리뷰 일시:** 2026-12-16 (r4: 엔진 Request changes 6345361301)
**리뷰 결정:** 엔진 PR Approve `6363540379` (`f0f8b4cd25`, review session judgment P41), TC #5040 Approve `6363540473` (`342902e604`), #5790 리뷰 없음

> **TL;DR** (Non-blocking): r4의 두 지적(`GROUP BY a ORDER BY a` 뷰 누락, 자기 ORDER BY 블록의 list scan 직렬)과 Hamkua의 두 지적(옵티마이저가 직렬 scan을 병렬로 계산, 집합 연산 피연산자 scan 직렬)이 모두 고쳐졌습니다. TC #5040을 PR head와 develop debug 빌드에서 돌려 head는 통과, develop은 Case 16~18 오답·Case 19 병렬·Case 23 `parallel idx-join`으로 갈립니다.

## Summary

- **변경 요약**: r4 이후 네 커밋이 (1) `qo_reduce_order_by ()`가 지운 ORDER BY를 `PT_SELECT_INFO_ORDERBY_BY_GROUPBY` -> `XASL_G_ORDER_ASKED`로 남겨 `is_ordered_list_source ()`가 읽게 하고, (2) `sorts_own_output` 블록의 list scan을 병렬로 두며, (3) INTERSECT·DIFFERENCE·UNION(DISTINCT)와 순서 미관측 UNION ALL의 피연산자를 순서 미관측으로 표시하고, (4) `qo_scan_runs_parallel ()`이 순서를 지닌 파생 테이블을 순서대로 읽는 블록의 scan을 직렬로 계산한다.
- **주요 이슈**: 없음
- **확인 필요 사항**: 없음

---

## Findings

없음

## JIRA -> Engine PR

기준은 r1~r4와 같다(JIRA 첨부 없음, 본문 "3. 수정"을 설계로 읽음). r4 미충족 항목과 이번 증분만 적는다.

| 항목 | PR 상태 | 판정 |
|---|---|---|
| r1~r3 Q1~Q5, hash probe exchange, 집계 인자 세션 변수 | 변경 없음, TC Case 1~15 head 통과 | 충족 |
| `GROUP BY a ORDER BY a` (및 `LIMIT`, index GROUP BY) 뷰 순서 보존 (r4 Finding 1) | `f3daac37d1`: `XASL_G_ORDER_ASKED`는 `g_order_free`의 새 비트이고, 실행기 판정 `qexec_gby_order_reaches_result ()`는 `KEPT`·`FREE_SET`·`FREE_ORDERBY`만 읽어 동작이 바뀌지 않음. Case 16~18 head 통과, develop 오답 | 충족 |
| 자기 ORDER BY 블록의 list scan 병렬 (r4 Finding 2) | `bb6a08f146`: `!sorts_own_output` 추가, `XASL_SKIP_ORDERBY_LIST` 블록 제외. Case 20 trace `parallel workers ... topnsort: true` | 충족 |
| 옵티마이저 비용 (Hamkua 1) | `f0f8b4cd25`: `qo_query_reads_list_in_order ()`가 체커의 블록 조건(`is_order_free_function ()`과 같은 집계 목록, `sorts_own_output`, ROWNUM)을 파스 트리에서 따름. CTE 노드는 `TCARD=1`이라 원래 병렬로 계산되지 않음. Case 23 head `hash-join`, develop `parallel idx-join` | 충족 |
| 집합 연산 피연산자 (Hamkua 2) | `866186427b`: 집합 연산은 `qexec_end_mainblock_iterations ()`의 `qfile_combine_two_list ()` 한 곳에서 합쳐지고, UNION ALL 외에는 두 입력을 `qfile_sort_list ()`로 전 컬럼 정렬함. Case 21 병렬, Case 22(LIMIT) 직렬 쌍둥이와 같은 값 | 충족 |

## TC PRs

| 시나리오 | 근거 | 판정 |
|---|---|---|
| r1~r3 Case 1~15 | `342902e604`에서 Case 1~15 answer 줄 불변, head 통과 | 충족 |
| GROUP BY가 덮는 ORDER BY 뷰 (+LIMIT, index) | Case 16~19 | 충족 |
| 자기 ORDER BY 블록의 병렬 scan | Case 20 | 충족 |
| 집합 연산 피연산자, LIMIT 있는 UNION ALL | Case 21, 22 | 충족 |
| 옵티마이저 계획 | Case 23, 24 (`--@queryplan`) | 충족 |

- 머리 주석에 `;` 없음. 모든 Case가 쌍둥이(`NO_PARALLEL_SCAN`, `PARALLEL(1)`)와 같은 값을 answer에 고정. PR 본문의 develop/PR 빌드 계획 차이(Case 23) 주장은 아래 실행과 일치.
- #5790: draft, develop 대비 변경 파일 0개. 모든 시나리오가 #5040에 있으므로 리뷰 없음.

## TLA+ Verification

해당 없음: 이번 증분은 클라이언트의 재작성(`qo_reduce_order_by ()`), XASL 생성(`pt_to_buildlist_proc ()`), 체커(`px_scan_checker.cpp`, 스레드 로컬 집합), 옵티마이저 비용(`qo_scan_runs_parallel ()`)뿐이고, 스레드·트랜잭션이 공유하는 상태를 바꾸지 않는다.

## Runtime Verification

- 빌드: PR head CI debug(optdebug) tarball `db2f221148` (head `f0f8b4cd25` + develop `e635818` 머지, `libcubrid.so` sha256 `ff329f43f6d3`), develop CI debug tarball `e6358187d5` (`ae8c4823b573`). develop의 같은 영역 커밋 `514b6a775f`(CBRD-28114)를 둘 다 포함한다.
- TC #5040 `cbrd_28710.sql` (`342902e604`), `just ctp sql` adhoc(`--testcases-as-is`):
  - head: PASSED (fail=0, total=1).
  - develop: FAILED, diff 36줄. Case 16 `11301959742262`, Case 17 `4116145637682`, Case 18 `10534796574518` (정답 `13333692393720`, `5625164372440`, `13333692393720`), Case 19 첫 trace에 그룹 list scan의 `parallel workers` 줄, Case 23 `parallel idx-join` + `iscan`. Case 1~15의 develop 차이는 r1~r3에서 본 것과 같은 종류.
- 리뷰 프로브(head와 develop, 20000행): SERIAL `next_value`가 자기 ORDER BY 블록의 출력식이나 `SUM` 인자에 있으면 두 빌드 모두 그 블록의 `SCAN (temp)`이 직렬이고 3/3 직렬 쌍둥이와 같은 값(`13333692393720`)이다. `sorts_own_output`과 순서 무관 집계 면제에 SERIAL이 새로 뚫는 경로는 없다.
- gha-ci 런 49687849137 (`db2f221148`): `cbrd_28710.sql` ok. sql NOK 1건 `_36_guava/cbrd_28114`는 다른 PR 런 49683605322 (`d441598a4d`)와 answer diff가 0줄 차이로 같고, sql_by_cci NOK 58건도 같은 시기 다른 PR 런 다수에서 같은 수로 나와 이 PR과 무관하다.

## Existing Comments

r4의 두 인라인 스레드(4924943289, 4924943296)와 Hamkua 코멘트(7726473622)에 작성자가 답했고, 미해결 스레드가 없다.
