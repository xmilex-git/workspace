# PR #9212 코드 리뷰 보고서 (r4)

**PR:** [CUBRID/cubrid#9212](https://github.com/CUBRID/cubrid/pull/9212)
**제목:** [CBRD-28710] Scan an ordered list serially when its row order is observed
**작성자:** HyunukLee
**HEAD SHA:** `c5fb24ff65f2e53c809aaf12d3777ba6d07ae882` (develop 머지, 패치 본문은 측정한 `68d67c9b2f`와 동일; merge-base `3ba0ee2234`)
**JIRA:** CBRD-28710 (Correct Error, Confirmed, assignee hulee) / 연관: CBRD-26722, CBRD-28446, CBRD-28345
**TC PR:** CUBRID/cubrid-testcases#5040 (`tc/pr-9212` `12c1103485`, `cbrd_28710.sql`은 r3 `1b6057d05b`와 동일) / CUBRID/cubrid-testcases-private-ex#5790 (draft, 변경 없음)
**리뷰 일시:** 2026-12-15 (r1~r3: 엔진 APPROVE 6345002091, TC APPROVE 6345002286)
**리뷰 결정:** 엔진 PR Request changes `6345361301` (`c5fb24ff65`, review session judgment P41), TC #5040 리뷰 없음 (수정 후 재검토)

> **TL;DR** (Blocking): `GROUP BY a ORDER BY a` 뷰는 `qo_reduce_order_by ()`가 `order_by`를 지워 `is_ordered_list_source ()`가 놓치고, PR head optdebug CS(10만 행)에서 3/3 병렬 list scan으로 순서가 섞입니다. `QFILE_LIST_ID.sort_list` 단독 게이트는 통과 뷰·직렬 `topnsort`를 놓치고 `DISTINCT`·`GROUP BY`·`UNION`·`COUNT(*)`를 불필요하게 직렬화하므로 XASL 추론을 대체하지 못하지만, PR의 직렬 전환 비용이 `perf-node1` 50만 행에서 +5.6%..+71.9%에 달해 순서 보존 gather(워커별 연속 sector 구간 분할) 대안을 함께 제시합니다.

## Summary

- **변경 요약**: `px_scan_checker.cpp`에서 XASL 트리로 정렬된 list 생산자와 순서 관측 소비자를 추론해 list scan과 hash probe exchange를 직렬로 묶고, `qexec_execute_analytic ()`에서 정렬 키 없는 `over ()` 분석 정렬을 직렬화한다.
- **주요 이슈**: (1) Blocking: `GROUP BY a ORDER BY a` (및 `LIMIT` 포함) 뷰의 `order_by`가 리라이터에서 제거되어 `is_ordered_list_source ()`가 false를 반환하고 결과가 섞인다. (2) Non-blocking: `sorts_own_output` 예외가 `XASL_HASH_PROBE_EXCHANGE_ELIGIBLE`에만 적용되어 자기 `ORDER BY` 블록의 `TARGET_LIST` scan은 여전히 직렬이다. (3) P57 검토: `QFILE_LIST_ID.sort_list` 대조 프로브와 `perf-node1` 50만 행 wall time 측정(+5.6%..+71.9%), 순서 보존 gather 가능성·비용 분석을 보고한다.
- **확인 필요 사항**: `GROUP BY ... ORDER BY ...` 누락 수정과 함께, 순서 보존 병렬 gather를 후속 이슈로 분리할지 여부.

---

## Findings

### Blocking (must fix)

1. `src/query/parallel/px_scan/px_scan_checker.cpp:325` — `is_ordered_list_source ()`가 `GROUP BY a ORDER BY a` 뷰를 비정렬 소스로 판정해 병렬 list scan이 행 순서를 섞는다. `qo_reduce_order_by ()` (`src/optimizer/rewriter/query_rewrite_select.c:1737-1748`)가 `GROUP BY`로 커버되는 `ORDER BY`를 지우고(`LIMIT`는 `HAVING groupby_num()`으로 이동), `is_scan_order_result ()`는 `groupby_list != nullptr`에서 false를 반환한다. PR head `68d67c9b2f` optdebug CS(10만 행)에서 `INSERT INTO r (a, b) SELECT x.a, x.b FROM (SELECT /*+ NO_MERGE */ a, MAX(b) AS b, MIN(pad) AS p FROM t GROUP BY a ORDER BY a) x`가 직렬 정답(`333333333300000`) 대신 3/3 다른 오답(`270533872352358`, `268128380246400`, `270872635759206`, `parallel workers: 4`)을, `LIMIT 50000`도 `34739336080750`(정답 `41666666650000`, `parallel workers: 3`)을 낸다.
```cpp
	if (src->orderby_list != nullptr || is_scan_order_result (src))
	  {
	    return true;
	  }
```

### Non-blocking (should consider)

2. `src/query/parallel/px_scan/px_scan_checker.cpp:1488` — `sorts_own_output`(자기 `ORDER BY`로 출력 순서를 정하는 `BUILDLIST_PROC`) 예외가 `XASL_HASH_PROBE_EXCHANGE_ELIGIBLE`(line 1536)에만 걸려 있고 `TARGET_LIST` scan(line 1488)에는 빠져 있어, `SELECT x.a, x.b FROM (SELECT /*+ NO_MERGE */ a, b, pad FROM t ORDER BY a, id) x ORDER BY x.b`의 `x` scan이 불필요하게 직렬로 돈다(head optdebug CS trace에서 `SCAN (temp time: 23, fetch: 7132)` 직렬 확인).
```cpp
	    if (specp->type == TARGET_LIST
		&& (block_list_spec || (block_ordered_list && is_ordered_list_source (specp->s.list_node.xasl_node))))
```

3. P57 구조·성능 검토 (`QFILE_LIST_ID.sort_list` 대조 및 순서 보존 병렬 gather) — `QFILE_LIST_ID.sort_list`(임시 리스트 파일의 정렬 키 메타데이터)는 `scan_open_parallel_list_scan ()` 시점에 단독 게이트로 쓰기에는 누락(통과 블록, 직렬 `topnsort`(상위 N개 이진 힙 정렬))과 과잉 차단(`DISTINCT`·`GROUP BY`·해시 병합 `GROUP BY`·`UNION`·`COUNT(*)`)이 모두 있다(아래 Runtime Verification 대조표). 한편 직렬 전환 비용이 `perf-node1` 50만 행 release에서 최대 +71.9%(CPU 연산 포함 통과 뷰) / +50.1%(정렬 리스트 구동 hash join)에 이른다. 코드 확인 결과 임시 파일의 `part_ftab`(임시 파일의 유일한 섹터 테이블, `file_temp_alloc ()`이 순차 할당)과 `file_partsect_alloc ()`(하위 비트 0..63 순차 할당) 및 `qfile_connect_list ()`(`dependent_list_id` 꼬리 연결) 순서는 페이지 체인 순서와 일치한다. 따라서 `px_scan`의 `SCAN_TYPE::LIST`에서 `px_merge_join.cpp:189-275`처럼 워커 `W`개에 연속 sector 구간(`[w*S/W, (w+1)*S/W)`, 워커 0은 `membuf` 포함)을 정적 배정하고 `m_.writer_results[0..W-1]`을 `qfile_connect_list ()`로 이으면 추가 임시 파일 0개·`O(W)` 페이지 fix 비용으로 병렬성을 유지할 수 있으며, spill 없는 hash join probe도 `hjoin_px_exchange` 없이 `px_scan` 워커 안에서 병렬 실행된다(키 구간 편향 완화 시 `2W..4W` 청크 분할 가능; 섹터당 별도 리스트는 50만 행 기준 ~118개 임시 파일을 만들어 부적합). 이 PR에서는 Finding 1을 막고, 순서 보존 gather는 별도 후속 이슈로 검토하는 방향을 권한다.

## JIRA -> Engine PR

기준은 r1~r3와 같다(JIRA 첨부 없음, 본문 "3. 수정"을 설계로 읽음). r3 이후 r4에서 추가 검증한 항목만 덧붙인다.

| 항목 | PR 상태 | 판정 |
|---|---|---|
| r1~r3 Q1~Q5, hash probe exchange, 집계 인자 세션 변수 | r3 판정 유지 (`c5fb24ff65`는 develop 머지뿐) | 충족 |
| `GROUP BY a ORDER BY a` (및 `LIMIT`) 뷰 순서 보존 | `qo_reduce_order_by ()`가 `order_by`를 지워 `is_ordered_list_source ()`가 누락 (Finding 1, 3/3 오답) | 미충족 |

## TC PRs

| 시나리오 | 근거 | 판정 |
|---|---|---|
| r1~r3 Case 1~15 | `12c1103485`는 develop 머지만 추가, `cbrd_28710.sql`·`.answer` 불변 | 충족 |
| `GROUP BY a ORDER BY a` (및 `LIMIT`) 뷰 | 미포함 (Finding 1 수정 시 추가 필요) | 미충족 |

## TLA+ Verification

해당 없음: r4 시점 head `c5fb24ff65`의 PR 변경분은 r3와 동일하게 클라이언트 XASL 생성 단계의 `px_scan_checker.cpp`(스레드 로컬 집합)와 `qexec_execute_analytic ()` 분기뿐이다.

## Runtime Verification

### 1. `QFILE_LIST_ID.sort_list` 대조 프로브 (계측 optdebug CS `68d67c9b2f`, 10만 행, `sort_buffer_size=32M`)

계측 빌드(`libcubrid.so.11.5` sha256 `6cf092d78e16`)에서 `scan_open_parallel_list_scan ()` 진입 시 `list_id->sort_list` 유무와 PR 모드 vs `sort_list != NULL` 런타임 게이트를 15개 형태로 대조했다.

| 형태 | `sort_list` | PR 판정 (`spec_no_px`) | `sort_list` 게이트 결과 | 비고 |
|---|---|---|---|---|
| C1 `ORDER BY` 정렬 (`qfile_sort_list_with_func`) | 있음(2) | 직렬(1) | 직렬, 정답 `333333333300000` | 일치 |
| C2 직렬 `ORDER BY ... LIMIT 6000` (`topnsort: true`) | **없음(0)** | 직렬(1) | **누락 위험** (`qexec_topn_tuples_to_list_id` 미설정) | `pages=112`, 임계 초과 시 오답 |
| C3 `DISTINCT` (ORDER BY 없음) | **있음(4)** | 병렬(0, 4w) | **과잉 직렬** (`QFILE_FLAG_DISTINCT`) | SQL 순서 무관 |
| C4 Index로 `ORDER BY` 생략 (`after_iscan_list`) | 있음(1) | 직렬(1) | 직렬, 정답 `333333333300000` | 일치 |
| C5 Index scan (ORDER BY 없음, `USING INDEX(+)`) | 없음(0) | 병렬(0, 4w) | 병렬(4w) | 병렬 bitmap lookup으로 `merge_list_ids`가 NULL |
| C6a `GROUP BY` (ORDER BY 없음, sort) | **있음(1)** | 병렬(0, 4w) | **과잉 직렬** (`after_groupby_list`) | SQL 순서 무관 |
| C6b `GROUP BY` (hash merge `sorted parts: 0`) | **있음(1)** | 병렬(0, 3w) | **과잉 직렬** (실제 행도 해시 순서) | `qexec_groupby`가 무조건 설정 |
| **C7 `GROUP BY a ORDER BY a` (`qo_reduce_order_by`)** | **있음(1)** | **병렬(0, 4w) -> 오답** | **직렬, 정답 `333333333300000`** | **PR 누락 (Finding 1)** |
| C8 Analytic 출력 (`qexec_execute_analytic`) | 없음(0) | 병렬(0, 4w) | 병렬(4w) | 일치 |
| C9a `UNION` (distinct, ORDER BY 없음) | **있음(3)** | 병렬(0, 4w) | **과잉 직렬** (`QFILE_FLAG_DISTINCT`) | SQL 순서 무관 |
| C9b `UNION ALL` (ORDER BY 없음) | 없음(0) | 병렬(0, 4w) | 병렬(4w) | 일치 |
| C10 병렬 heap scan 워커 병합 (`merge_list_ids`) | 없음(0) | 병렬(0, 4w) | 병렬(4w) | 일치 |
| **C11 통과 뷰 (`y` -> 정렬된 `x`)** | **없음(0)** | 직렬(1), 정답 | **병렬(4w) -> 오답 `264484964317728`** | **`sort_list` 게이트 누락** |
| C12a/b 비재귀 CTE (`ORDER BY` / `LIMIT`) | 있음(2) | 직렬(1), 정답 | 직렬, 정답 (`qexec_execute_cte` 복사) | 단 CTE 본문이 통과 뷰·직렬 topn이면 NULL |
| **C13 `COUNT(*)` over 정렬된 뷰** | **있음(2)** | 병렬(0, 4w) | **과잉 직렬** (소비자 정보 없음) | XASL 소비자 검사 여전히 필요 |

- 비계측 PR head CI tarball (`68d67c9b2f` debug, `libcubrid.so` sha256 `c5502654fadb`)에서도 Finding 1(`GROUP BY a ORDER BY a` 3/3 오답, `LIMIT 50000` 오답)과 Finding 2(`sorts_own_output` list scan 직렬)를 동일하게 재현했다.

### 2. `perf-node1` 50만 행 wall time 측정 (`RUN=20261215-144722-249`, `CLEANUP OK`)

- 환경: `perf-node1` (`192.168.1.249`, 8 cores NUMA 1, 16 GiB), 표준 conf(`data_buffer_size=12G`, `parallelism=32`, `max_parallel_workers=100`, DWB on). 본 측정 구간(14:50~14:54) 중 `perf-node0` 유휴(예약 14:49 종료), 모든 측정 회차 `sda_r_mb=0`, `srv_r_mb=0`, trace `ioread: 0`.
- 빌드(동일 CI GCC 8.3.1): base `3ba0ee2234` release (`libcubrid.so` `8d8a534a1d7a`), head `68d67c9b2f` release (`e02477d8b990`), A/B 3회 번갈아 측정.
- 테이블: `t (id, a, b, pad VARCHAR(256))` 50만 행(비압축 MD5×6), `t2` 50만 행, `r (k AUTO_INCREMENT, a, b)`.

| 형태 | base 중앙값 (3회, ms) | head 중앙값 (3회, ms) | 변화 | trace 변화 (base -> head) |
|---|---:|---:|---:|---|
| `q1_ins_view`: 정렬 뷰 -> `INSERT` | 2051 (2051, 2051, 2099) | 2261 (2282, 2261, 2250) | **+10.2%** (+210 ms) | `SCAN (temp)` 6w(23 ms) -> 직렬(69 ms) |
| `q2b_ins_cte_mat`: `DISTINCT+ORDER BY` CTE -> `INSERT` | 2171 (2120, 2699, 2171) | 2293 (2299, 2293, 2266) | **+5.6%** (+122 ms) | `SCAN (temp)` 6w(25 ms) -> 직렬(69 ms) |
| `q3_rownum_over`: 정렬 뷰 위 `row_number() over ()` | 684 (709, 682, 684) | 802 (797, 802, 812) | **+17.3%** (+118 ms) | `SCAN (temp)` 6w -> 직렬 + `ANALYTIC` sort 2w -> 직렬 |
| `q4a_rownum_pt`: 통과 뷰(`x.b >= 0`) 위 `ROWNUM` | 519 (512, 519, 524) | 663 (663, 679, 662) | **+27.7%** (+144 ms) | 통과 `SCAN (temp)` 6w(32 ms) -> 직렬(69 ms) |
| `q4b_rownum_pt_cpu`: 통과 뷰(`LENGTH(MD5(x.pad)) > 0`) 위 `ROWNUM` | 638 (638, 639, 630) | 1097 (1100, 1097, 1089) | **+71.9%** (+459 ms) | 통과 `SCAN (temp)`+MD5 6w(103 ms) -> 직렬 |
| `q5a_hjoin_ins`: 정렬 뷰 구동 hash join -> `INSERT` | 1949 (1949, 1946, 2011) | 2380 (2422, 2380, 2377) | **+22.1%** (+431 ms) | 구동 `SCAN (temp)` 6w + probe spill 5w -> 전부 직렬 |
| `q5b_hjoin_sel`: 정렬 뷰 구동 hash join -> 바깥 `ROWNUM` `SELECT` | 703 (692, 704, 703) | 1055 (1030, 1055, 1057) | **+50.1%** (+352 ms) | 구동 `SCAN (temp)` 6w + probe spill 5w -> 전부 직렬 |

## Existing Comments

r3 시점 기존 코멘트는 모두 작성자가 답변 완료했고 미해결 스레드가 없다.
