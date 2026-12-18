# PR #9212 코드 리뷰 보고서 (r6, 승인 뒤 증분)

**PR:** [CUBRID/cubrid#9212](https://github.com/CUBRID/cubrid/pull/9212)
**제목:** [CBRD-28710] Scan an ordered list serially when its row order is observed
**작성자:** HyunukLee
**HEAD SHA:** `3a98295600` (develop merge-base `89c0e7a6e2`; 승인한 r5 `f0f8b4cd25` 위 커밋 3개 `6a35e7c6fe`, `f38b193555`, `3a98295600`, `px_scan_checker.cpp` +175/-37, `query_planner.c` +15/-3)
**JIRA:** CBRD-28710 (Correct Error, Confirmed, assignee hulee) / 연관: CBRD-26722, CBRD-28446, CBRD-28345, 후속 CBRD-29019
**TC PR:** CUBRID/cubrid-testcases#5040 (`tc/pr-9212` `21128ca6d`, Case 25~50 추가) / CUBRID/cubrid-testcases-private-ex#5790 (draft, 변경 없음)
**리뷰 일시:** 2026-12-18
**리뷰 결정:** 게시 없음. r5 엔진 Approve `6363540379` (`f0f8b4cd25`)와 TC #5040 Approve `6363540473`을 그대로 둔다 (critical 결함 없음, cubrid-orchestrate P52)

> **TL;DR** (Non-blocking): 범위는 증분 `f0f8b4cd25..3a98295600`이고 critical 결함(오답, 크래시, 데이터 손실, hang, 큰 회귀)만 찾았다. 찾은 것은 없다. 이번 증분이 새로 병렬로 읽게 한 scan(DISTINCT, 키와 순서 무관 집계만 읽는 GROUP BY, 자기 ORDER BY 블록, ORDER BY가 있는 UNION ALL의 피연산자, hash build 입력)을 head·이전 head·develop optdebug에서 돌렸다. SQL이 약속하는 순서 서명은 head의 반복 실행과 직렬 쌍둥이가 모두 같고, 달라지는 것은 ORDER BY 동순위 안의 순서와, hash join에서 probe 행 하나에 붙는 build 행들의 순서뿐이다.

## Summary

- **변경 요약**: soheejung-cs 인라인 2건(정렬 뷰를 묶은 UNION ALL과 CONNECT BY 뷰를 순서를 지닌 list로 보기, serial `NEXT_VALUE`·컬럼 참조 없는 WHERE의 세션 변수가 있는 블록은 입력 list를 순서 미관측으로 표시하지 않기)과 Hamkua 코멘트 7795145553의 q1~q3(조인 안쪽·hash build 입력·자기 ORDER BY 블록·ORDER BY가 있는 UNION ALL의 피연산자가 읽는 정렬된 list를 병렬로)을 반영했다.
- **주요 이슈**: 없음
- **확인 필요 사항**: 없음

---

## Findings

없음

## 문제 판정

r1과 같다: **실제 문제**. 정렬된 인라인 뷰를 통과 블록이 읽는 INSERT의 AUTO_INCREMENT 순서가 develop에서 실행마다 바뀐다. 이번 실행에서도 develop `1143a6fc6c`는 P1의 probe 순서 서명이 두 번 실행에서 `497902603783`, `498222592887`로 서로 다르고 직렬 계산값 `500122097133`과도 다르다.

## JIRA -> Engine PR

r5까지의 판정(충족)은 그대로 두고, 이번 증분이 바꾼 항목만 적는다.

| 항목 | PR 상태 | 판정 |
|---|---|---|
| UNION ALL·CONNECT BY 뷰의 순서 보존 (soheejung-cs 4958204774) | `f38b193555`: `is_ordered_list_source ()`가 UNION ALL(피연산자 하나라도 정렬)과 plain CONNECT BY 블록을 순서를 지닌 list로 본다. TC Case 25~32 쌍둥이와 같음 | 충족 |
| 집계 인자·select list·WHERE의 `NEXT_VALUE`, 컬럼 참조 없는 WHERE의 세션 변수 (soheejung-cs 4958204784) | `6a35e7c6fe`: `ROW_ORDER_BOUND`, `if_pred`·`after_join_pred`·`during_join_pred`·GROUP BY 집계 인자 검사, 공유 뷰 제외. Case 33~37 쌍둥이와 같음. `ROW_ORDER_BOUND`는 `follows_row_order`에서만 읽혀 scan을 직렬로 만들지 않는다 | 충족 |
| Hamkua q1~q3 병렬 복원 | `3a98295600`, `f38b193555`: `scan_ptr` 체인, hash build 입력, `sorts_own_output`, ORDER BY 있는 UNION ALL 피연산자 표시. Case 38~42 trace `parallel workers` | 충족 |

## develop 대비 달라지는 것

r5 표에 더해 이번 증분이 바꾸는 것만 적는다.

| 형태 | develop | head | 문제 해결에 필요한가 |
|---|---|---|---|
| 정렬된 뷰를 묶은 UNION ALL, CONNECT BY 뷰를 순서대로 읽는 블록의 list scan | 병렬, 값 실행마다 다름 | 직렬, 쌍둥이와 같음 (Case 25~32) | 필요 (같은 부류의 오답) |
| `NEXT_VALUE`·세션 변수가 있는 블록 아래 통과 블록의 list scan, CONNECT BY 블록의 입력 list | 병렬 | 직렬 | 필요 (Case 33~37, 45~50) |
| DISTINCT·순서 무관 GROUP BY·MEDIAN 계열·자기 ORDER BY·hash build 입력·NL 안쪽 아래 통과 블록의 list scan | 병렬 | 병렬 (r5 head에서는 직렬) | develop과 같아짐 |
| 옵티마이저: DISTINCT 블록이 읽는 정렬된 list | 병렬 비용 | 병렬 비용 (r5 head에서는 직렬 비용) | 실행과 맞음 |

## TC PRs

| 시나리오 | 근거 | 판정 |
|---|---|---|
| UNION ALL·CONNECT BY 뷰, 이를 구동하는 hash join | Case 25~32 | 충족 |
| `NEXT_VALUE`·컬럼 참조 없는 WHERE 세션 변수·공유 뷰 | Case 33~37 | 충족 |
| hash build 입력·NL 안쪽·자기 ORDER BY·UNION ALL ORDER BY·DISTINCT/GROUP BY/MEDIAN 병렬 | Case 38~42 (trace) | 충족 |
| 첫 행 열을 읽는 GROUP BY, ROWNUM 있는 DISTINCT/GROUP BY 직렬 가드 | Case 43, 44 | 충족 |
| CONNECT BY 블록의 세션 변수 컷오프 | Case 45~50 | 충족 |

- `21128ca6d` answer의 Case 25~50 값 줄은 병렬 질의와 `NO_PARALLEL_SCAN`/직렬 쌍둥이가 모두 같다. TC 승인(`6363540473`)은 그대로 둔다(P52: TC는 재요청 때만 본다).

## TLA+ Verification

해당 없음: 이번 증분은 XASL 생성 때 도는 체커(`px_scan_checker.cpp`, 스레드 로컬 집합 `order_unobserved_set`)와 옵티마이저 비용(`qo_query_reads_list_in_order ()`)만 바꾸고, 스레드·트랜잭션이 공유하는 상태를 바꾸지 않는다.

## Runtime Verification

- 빌드(모두 gha-ci optdebug tarball): head `e84795842b` (`3a98295600` + develop `1143a6f`, run 50230388343, `libcubrid.so` sha256 `ae771c169ace`), 이전 head `db2f221148` (`f0f8b4cd25` + develop `e635818`, `ff329f43f6d3`, r5와 같은 빌드), develop `1143a6fc6c` (`e44e623f6694`).
- CI 재사용: run 50230388343 test_sql pass(18256건), `tc/pr-9212` `21128ca6d`에서 `cbrd_28710.sql` ok (shard 03, 24380 ms).
- 리뷰 전용 케이스 `_99_review_adhoc/pr9212r6` (`just ctp sql`, `--testcases-as-is`, CTP conf `parallelism=4`, 20000행 `px_ord`): 아래 "약속" 열은 SQL이 정하는 순서(정렬 키, 구동 list의 순서)로 결정되는 서명, "동순위" 열은 정렬 키가 같은 행 안의 순서나 조인 안쪽 순서처럼 SQL이 정하지 않는 서명이다.

| 프로브 | 이번 증분의 경로 | head 병렬 (약속 / 동순위) | head 직렬 쌍둥이 | 이전 head 병렬 | develop 병렬 |
|---|---|---|---|---|---|
| P3 DISTINCT 뷰의 INSERT | DISTINCT 블록이 통과 뷰를 표시 | `13333692393720` x2 | 같음 | 같음 | 같음 |
| P3b DISTINCT ... ORDER BY c 뷰의 INSERT | 같음 + 자기 ORDER BY | `1230045000` / `2067016655000` x2 | 같음 | 같음 | 같음 |
| P4/P4b/P4c GROUP BY (SUM·COUNT, MEDIAN, LIMIT) 뷰의 INSERT | `is_order_free_group_by ()` | `330`, `330`, `112` | 같음 | 같음 | 같음 |
| P5 ORDER BY c 뷰의 INSERT (c 동순위 2000행씩) | `sorts_own_output` 블록이 통과 뷰를 표시 | `1230045000` / `2000347765330`, `2000477879350` | `1230045000` / `1999721342930` | 약속 같음, 동순위 `2000131548160`, `1998928175280` | 약속 같음, 동순위 다름 |
| P6 UNION ALL ... ORDER BY 1, 3 뷰의 INSERT | ORDER BY 있는 UNION ALL 피연산자 표시 | `13467090522711` / `2010162656565` | 같음 | 같음 | 같음 |
| P7 MEDIAN·PERCENTILE·CUME_DIST·PERCENT_RANK | 순서 무관 목록 추가 | `50005.0`, `29997.4`, `69997`, `0.49997...`, `0.49995` | 같음 | 같음 | 같음 |
| P8 DISTINCT 위 ROWNUM | DISTINCT 블록 | `13333692393720` | 같음 | 같음 | - |
| P2 NL 안쪽 뷰, INSERT (순서를 보는 블록) | `scan_ptr` 표시가 일어나지 않아야 함 | `435730116` / `111783` x2 | 같음 | 같음 | 동순위 `111739`, `111735` |
| P1 정렬된 x(5000행)와 통과 뷰 y(20000행) hash join의 INSERT | 실행기가 x로 build, y가 probe | y 순서 `500122097133` x2 (계산값 "y를 z 순서로 probe"와 같음) | 같음 | 같음 | `497902603783`, `498222592887` (develop 결함) |
| Q1 정렬된 x(20000행)가 probe, 통과 뷰 y(5000행)가 build, INSERT | hash build 입력 표시 | x 순서 `13329123774471` x2 / 동순위 `500122813212`, `500122812656` | `13329123774471` / `500122812377` | x 순서 `13329123774471` x2 / 동순위 `500122812857` x2 (y는 직렬, build 자신의 scan은 r5부터 병렬이라 쌍둥이와 다름) | - |
| Q2 같은 조인 위 ROWNUM, Q3 세션 변수 | hash build 입력 표시 (바깥 블록과 무관) | `13329123774471` x3 | 같음 | `13329123774471` x3 | - |

- 약속 서명의 기준값: P3·P8 `13333692393720`은 TC Case 1과 같은 `row_number() over (order by a, id)` 값이다. P1·Q1은 데이터로 계산한 값이다(`r6-evidence/p1sig.py`, `r6-evidence/q1sig.py`; md5 순서로 정렬한 y와 (a, id) 순서의 x로 조인 출력을 만들어 합을 냄).
- 경로가 실제로 탔다는 trace 근거(head): P3b·P4·P5에서 통과 뷰 y가 z를 읽는 `SCAN (temp)`에 `parallel workers ... gather: mergeable list`가 있다. 이전 head에서는 같은 줄에 병렬 줄이 없다. Q1에서 hash build 입력 y가 z를 읽는 scan이 병렬이고, probe 쪽 x scan은 직렬이다.
- 달라지는 값은 모두 SQL이 정하지 않는 순서다. P5는 `ORDER BY c`의 동순위 행 순서이고, 이 값은 이전 head에서도 실행마다 달랐다(r5에서 받아들인 `sorts_own_output`). Q1~Q3은 probe 행 하나에 붙는 build 행들의 순서다. hash join은 spill이 나면 직렬이어도 probe 순서가 유지되지 않는 Dynamic Hybrid Hash(`query_hash_join.c`)라서, build 쪽 순서는 엔진도 원래 보장하지 않는다.
- release 빌드는 돌리지 않았다. 체커는 assert 없이 XASL 플래그만 정하므로 optdebug와 release의 계획이 같다고 보았다.
- 증거 사본: `.claude/review/PR-9212/r6-evidence/` (각 빌드의 `.result`, provenance, 프로브 템플릿 `probe.tmpl.sql`·`probe2.tmpl.sql`).
