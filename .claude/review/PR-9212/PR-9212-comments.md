# PR-9212 post-ready comments

## CUBRID/cubrid#9212 (head 58ab6799a90f5fac25529845278b67f03a18b4e6)

event: APPROVE

### top-level

정렬된 list를 순서에 기대는 블록이 읽을 때 그 scan을 직렬로 묶고, 키 없는 분석 정렬을 직렬로 돌리는 변경으로 읽었습니다. JIRA 재현 Q1~Q5를 develop(e0cedd82) debug 빌드와 이 PR debug 빌드(CS, 10만 행)에서 3번씩 돌렸는데, develop은 Q1~Q5가 모두 NOK, 이 PR은 모두 OK입니다. COUNT 아래 통과 뷰가 정렬된 뷰를 읽는 scan은 이 PR에서도 `parallel workers: 3 ... gather: buildvalue` 줄이 남습니다.

### inline src/query/parallel/px_scan/px_scan_checker.cpp:1472 (RIGHT)

정렬된 list를 순서에 기대는 블록이 읽으면 여기서 그 spec에 `ACCESS_SPEC_FLAG_NO_PARALLEL_SCAN`을 거는 것으로 이해하고 있습니다. 그런데 같은 블록이 hash join을 구동하면 아래에서 `XASL_HASH_PROBE_EXCHANGE_ELIGIBLE`이 그대로 걸리고, `hjoin_px_exchange_maybe_setup ()`은 probe stage spec의 플래그만 보기 때문에 직렬로 읽은 행을 probe 단계에서 워커에 나눠 줍니다.
```sql
insert into r (a, b) select /*+ ORDERED USE_HASH(t2) */ x.a, x.b from (select distinct a, id, b from t order by a, id) x, t2 where x.id = t2.id;
```
JIRA 재현 테이블 `t`(10만 행)와 같은 id를 가진 `t2`(10만 행)로 돌리면 이 PR debug 빌드에서 3번 모두 AUTO_INCREMENT 서명이 직렬 정답과 다르고, trace에는 `SCAN (hash_probe: #1) (parallel workers: 2, ... input: exchange queue)`가 찍힙니다. `PARALLEL(1)`이나 `USE_NL`이면 맞고, develop(e0cedd82)도 같은 질의가 틀립니다. 이 조건에서는 승격 플래그도 걸지 않을지, 별도 이슈로 넘길지 궁금합니다.

### existing threads (not re-posted)

- greptile 4909659882, 4909659900: 작성자가 각 스레드에서 답할 항목. 리뷰어 쪽 실행 결과(직접 형태 `sum(@s := @s + x.a)`는 이 PR 빌드 3/3 직렬 값과 같음, 한 번 참조한 CTE 통과 본문은 parallel 유지)는 보고서에만 둔다.

## CUBRID/cubrid-testcases#5040 (head 83cea9e9baecb1bdacca077f1d5b37fced9678b9)

event: APPROVE

### top-level

Case 1~7이 직렬 쌍둥이나 `row_number() over (order by a, id)`와 같은 서명(13333692393720)을 내고, Case 9·10 trace가 정렬된 list scan은 직렬, COUNT 아래 통과 뷰의 scan은 병렬로 남는 경계를 보여 줍니다. JIRA 재현 Q1~Q5의 형태가 모두 들어 있고, gha-ci 런 49213805873(엔진 58ab6799, `tc/pr-9212` 83cea9e9)에서 `cbrd_28710.sql`이 ok입니다.

## CUBRID/cubrid-testcases-private-ex#5790

리뷰 없음: draft, develop 대비 변경 파일 0개.

## r2 2026-12-14: reply on 4910638489 (event unchanged, APPROVE 6327628545 stands)

reply id 4911146451 (GitHub wraps it in COMMENTED review 6328253643), head 58ab6799a9 unchanged.

이 PR 에서 막는 쪽을 권하고 싶습니다. 순서를 섞는 것은 이 PR 의 list scan 이 아니라 CBRD-28345 에서 들어간 probe exchange 이고, exchange 승격 조건이 이 PR 이 정렬된 list 를 직렬로 묶는 조건을 모르기 때문입니다.
고칠 자리는 `hjoin_px_exchange_maybe_setup ()` 보다 `process_xasl_node_recursive ()` 에서 `XASL_HASH_PROBE_EXCHANGE_ELIGIBLE` 을 거는 조건 쪽입니다. 구동 spec 의 `ACCESS_SPEC_FLAG_NO_PARALLEL_SCAN` 은 `NO_PARALLEL_SCAN` 힌트(`plan_generation.c`)와 system class(`px_scan.cpp`)에서도 걸려서, setup 에서 그 플래그를 보면 순서와 상관없는 구동 scan 의 exchange 까지 꺼집니다. 승격은 spec 이 하나인 블록에서만 서니(`spec_list->next == nullptr`) 아래 조건 하나를 더하면 됩니다.
```cpp
	    && !(block_ordered_list && arg->spec_list->type == TARGET_LIST
		 && is_ordered_list_source (arg->spec_list->s.list_node.xasl_node))
```
고친 뒤에는 위 insert 를 세 번 돌려 AUTO_INCREMENT 서명이 `PARALLEL(1)` 직렬 정답과 같은지, trace 의 `SCAN (hash_probe: #1)` 줄에서 `input: exchange queue` 가 빠지는지 보면 되고, heap 이 구동하는 같은 hash join 에는 그 줄이 남아야 합니다. 이 insert 를 #5040 에 Case 로 더해 두는 것도 어떨까요? 어느 쪽으로 할지는 판단에 맡기겠습니다.

## r3 2026-12-15: CUBRID/cubrid#9212 (head 68d67c9b2f0a2a8f115827a180eeea1cb340c8d9) -- posted APPROVE 6345002091

event: APPROVE

### top-level

ec2cc94a4, 68d67c9b2 두 커밋을 다시 읽고 이 PR debug 빌드(68d67c9b2, CS, 10만 행)에서 세 번씩 돌렸습니다. 정렬된 뷰가 구동하는 hash join INSERT, 같은 조인 위 `rownum`과 `row_number() over ()`가 모두 `row_number() over (order by a, id)`와 같은 서명(333340552025067)을 내고, INSERT trace의 `SCAN (hash_probe: #1)` 줄에는 병렬 줄이 없습니다.
같은 INSERT 끝에 `order by x.a, x.id`를 붙이면 probe 줄이 `parallel workers: 2 ... input: exchange queue`로 남고 서명도 같아서, 자기 ORDER BY로 출력을 정하는 블록에 exchange를 남기는 것도 확인했습니다. COUNT, SUM이 같은 조인을 읽으면 정렬된 list scan은 `parallel workers: 4 ... gather: buildvalue`로 병렬 그대로입니다.
두 번 참조한 CTE 본문을 직렬로 두는 판단도 공유 결과를 순서에 기대는 다른 독자가 읽을 수 있으니 맞다고 봅니다.

## r3 2026-12-15: CUBRID/cubrid-testcases#5040 (head 1b6057d05bd69d04f3595ce8665f6ad6ea9c07f2) -- posted APPROVE 6345002286

event: APPROVE

### top-level

추가된 Case 11~15를 읽었습니다. Case 11, 12는 `PARALLEL(1)` 쌍둥이, Case 13은 `NO_PARALLEL_SCAN` 쌍둥이와 같은 값을 내고, Case 14, 15 trace가 probe 줄의 exchange 부재와 `skip order by: true`를 답안에 고정합니다. gha-ci 런 49441563253(엔진 68d67c9b2, `tc/pr-9212` 1b6057d0)에서 `cbrd_28710.sql`이 ok입니다.

## CUBRID/cubrid-testcases-private-ex#5790 (r3)

리뷰 없음: draft, develop 대비 변경 파일 0개.


## r4 2026-12-15: CUBRID/cubrid#9212 (head c5fb24ff65f2e53c809aaf12d3777ba6d07ae882) -- posted REQUEST_CHANGES 6345361301

event: REQUEST_CHANGES

### top-level

추가 검토하면서 두 가지를 더 확인했습니다.

먼저 `QFILE_LIST_ID.sort_list`를 `scan_open_parallel_list_scan ()`에서 직접 읽어 게이트로 삼을 수 있는지 계측 빌드(`68d67c9b2f`, debug CS, 10만 행, `sort_buffer_size=32M`)로 15개 형태를 대조했습니다. `sort_list`만으로는 통과 뷰(`qexec_start_mainblock_iterations ()`가 `after_iscan_list`만 실어 `sort_list`가 NULL -> 4워커 병렬로 서명 `264484964317728` 오답)와 직렬 `topnsort`(`qexec_topn_tuples_to_list_id ()`가 `sort_list`를 채우지 않아 NULL)를 놓치고, 반대로 `DISTINCT`·`GROUP BY`(해시 병합으로 `sorted parts: 0`인 경우도 포함)·`UNION`·`COUNT(*)`처럼 순서를 쓰지 않거나 정렬되지 않은 경우도 `sort_list`가 남아 불필요하게 직렬이 됩니다. 그래서 XASL 추론을 `sort_list` 단독 게이트로 바꿀 수는 없으나, 대조 과정에서 인라인으로 남긴 `GROUP BY a ORDER BY a` 누락을 찾았습니다.

직렬 전환에 따른 성능 비용도 `perf-node1`(8코어, 16 GiB, `data_buffer_size=12G`, release CI 빌드 base `3ba0ee2234` vs head `68d67c9b2f`, 50만 행 `t`/`t2`, warm `ioread: 0`, 3회 번갈아 측정 중앙값)에서 쟀습니다.

| 측정 SQL (`t`, `t2` 각 50만 행, `pad` MD5x6) | base (ms) | head (ms) | 변화 |
|---|---:|---:|---:|
| `insert into r (a, b) select x.a, x.b from (select /*+ NO_MERGE */ a, id, b, pad from t order by a, id) x` | 2051 | 2261 | +10.2% |
| `insert into r (a, b) with c as (select distinct a, id, b, pad from t order by a, id) select c.a, c.b from c` | 2171 | 2293 | +5.6% |
| `select count(*), sum(cast(rn as bigint) * a) from (select x.a, row_number() over () as rn from (select /*+ NO_MERGE */ a, id, b, pad from t order by a, id) x) y` | 684 | 802 | +17.3% |
| `select count(*), sum(cast(rn as bigint) * a) from (select y.a, rownum as rn from (select /*+ NO_MERGE */ x.a, x.b, x.pad from (select /*+ NO_MERGE */ a, id, b, pad from t order by a, id) x where x.b >= 0) y) z` | 519 | 663 | +27.7% |
| `select count(*), sum(cast(rn as bigint) * a) from (select y.a, rownum as rn from (select /*+ NO_MERGE */ x.a, length(md5(x.pad)) as len from (select /*+ NO_MERGE */ a, id, b, pad from t order by a, id) x where length(md5(x.pad)) > 0) y) z` | 638 | 1097 | +71.9% |
| `insert into r (a, b) select /*+ ORDERED USE_HASH(t2) */ x.a, t2.b from (select /*+ NO_MERGE */ a, id, b, pad from t order by a, id) x, t2 where x.id = t2.id` | 1949 | 2380 | +22.1% |
| `select count(*), sum(cast(rn as bigint) * a) from (select y.a, rownum as rn from (select /*+ NO_MERGE ORDERED USE_HASH(t2) */ x.a, t2.b from (select /*+ NO_MERGE */ a, id, b, pad from t order by a, id) x, t2 where x.id = t2.id) y) z` | 703 | 1055 | +50.1% |

임시 파일은 `file_temp_alloc ()`이 `part_ftab`에 섹터를 순차 추가하고 `file_partsect_alloc ()`이 비트 0..63을 순서대로 할당하며 `qfile_connect_list ()`도 `dependent_list_id` 꼬리에 잇기 때문에, `qfile_collect_list_sector_info ()`의 섹터 순서가 페이지 체인 순서와 같습니다. `px_scan`의 `SCAN_TYPE::LIST`에서 `px_merge_join.cpp`처럼 워커 `W`개에 연속 섹터 구간(워커 0은 `membuf` 포함)을 배정하고 `m_.writer_results[0..W-1]`을 구간 순서대로 `qfile_connect_list ()`로 이으면, 추가 임시 파일 없이 `O(W)` 페이지 연결만으로 통과 뷰와 비-spill hash join probe 병렬성을 함께 살릴 수 있습니다(섹터당 별도 리스트는 50만 행 기준 118개 임시 파일이 생겨 부적합). 이 PR에서는 `GROUP BY ... ORDER BY ...` 누락을 먼저 고치고, 순서 보존 gather는 별도 후속 이슈로 다루는 방향이 어떨까요?

### inline src/query/parallel/px_scan/px_scan_checker.cpp:325 (RIGHT)

`is_ordered_list_source ()`가 `orderby_list`와 `is_scan_order_result ()`로 정렬된 list 생산자를 가리는 것으로 읽었습니다. 그런데 `GROUP BY a ORDER BY a` 뷰는 `qo_reduce_order_by ()`(`query_rewrite_select.c`)가 `GROUP BY`로 커버되는 `order_by`를 지워 버리기 때문에 `orderby_list`가 NULL이고, `is_scan_order_result ()`도 `groupby_list != nullptr`에서 false를 돌려줍니다.
```sql
insert into r (a, b) select x.a, x.b from (select /*+ NO_MERGE */ a, max(b) as b, min(pad) as p from t group by a order by a) x;
```
10만 행 테이블에서 이 PR debug 빌드(`68d67c9b2f`, CS)로 3번 돌리면 `SCAN (temp)`이 `parallel workers: 4`로 돌면서 AUTO_INCREMENT 서명이 직렬 정답(`333333333300000`)과 매번 다릅니다(`270533872352358`, `268128380246400`, `270872635759206`). `limit 50000`을 붙여도 `qo_reduce_order_by_for ()`가 `having groupby_num()<=50000`으로 옮기고 `order_by`를 지워 같은 현상이 납니다(`34739336080750` vs `41666666650000`). `qo_reduce_order_by ()`가 지운 경우를 표시하거나 `after_groupby_list` 경로까지 포함해서 막아야 하는 것으로 보입니다.

### inline src/query/parallel/px_scan/px_scan_checker.cpp:1488 (RIGHT)

아래 `XASL_HASH_PROBE_EXCHANGE_ELIGIBLE` 조건에는 `!sorts_own_output`을 넣어 자기 `ORDER BY`가 있는 블록의 exchange를 살렸는데, 여기 `TARGET_LIST` scan 조건에는 빠져 있습니다. `select x.a, x.b from (select /*+ NO_MERGE */ a, b, pad from t order by a, id) x order by x.b`를 이 PR debug 빌드에서 돌리면 바깥 `x` scan이 직렬로 돕니다. 여기도 `!sorts_own_output`을 같이 적용하는 것은 어떨까요?

## r5 2026-12-16: CUBRID/cubrid#9212 (head f0f8b4cd251b080a36685f2c0c5dc5a28e273a4e) -- posted APPROVE 6363540379

event: APPROVE

### top-level

f3daac37d1, bb6a08f146, 866186427b, f0f8b4cd25 네 커밋을 읽고 #5040의 `cbrd_28710.sql`을 이 PR debug 빌드(f0f8b4cd25에 develop e635818을 머지한 CI 빌드)와 develop(e635818) debug 빌드에서 돌렸습니다. 이 PR 빌드는 Case 1~24가 모두 answer와 같고, develop은 Case 16~18 서명이 `11301959742262`, `4116145637682`, `10534796574518`로 직렬 쌍둥이(`13333692393720`, `5625164372440`, `13333692393720`)와 다르며 Case 23 계획이 `parallel idx-join`입니다.
`XASL_G_ORDER_ASKED`는 `qexec_gby_order_reaches_result ()`가 읽지 않는 비트라 실행기 동작은 그대로이고, 집합 연산은 `qfile_combine_two_list ()`에서 UNION ALL이 아니면 두 입력을 다시 정렬하므로 피연산자를 순서 미관측으로 두는 것도 맞다고 봅니다. 자기 ORDER BY 블록의 출력식과 `SUM` 인자에 serial `next_value`를 넣어 봤는데, 이 경우는 블록의 list scan이 원래 직렬이라 세 번 모두 직렬 쌍둥이와 같은 값이었습니다.

## r5 2026-12-16: CUBRID/cubrid-testcases#5040 (head 342902e6049c709093bcc2ba287559a72de8d5ef) -- posted APPROVE 6363540473

event: APPROVE

### top-level

추가된 Case 16~24를 읽고 CUBRID/cubrid#9212 debug 빌드와 develop(e635818) debug 빌드에서 돌렸습니다. #9212 빌드는 통과하고, develop은 Case 16~18 서명이 쌍둥이와 다르고 Case 19 첫 trace에 그룹 list scan의 `parallel workers` 줄이 남으며 Case 23 계획이 `parallel idx-join`이라, 본문의 빌드별 결과와 같습니다.

## CUBRID/cubrid-testcases-private-ex#5790 (r5)

리뷰 없음: draft, develop 대비 변경 파일 0개.
