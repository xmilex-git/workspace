# PR-7799 post-ready comments (r3)

## CUBRID/cubrid#7799 (engine)

- event: REQUEST_CHANGES
- commit_id: d10bb7d5b249fc89ef18fc6c0c1da9c4164a37b1
- inline: 2 (`src/optimizer/query_planner.c` 13345 RIGHT; 5366-5368 RIGHT)

### top-level body

11-02 에 Approve 를 남겼는데, 이 head 를 지금 develop 과 합쳐 다시 돌려 보니 틀린 결과가 나와서 이번에는 변경 요청으로 남깁니다.

`d10bb7d5b2` 를 develop `328cd2326e` 에 merge 해서 release 로 빌드했습니다. `qo_search_planner` 의 `groupby_skip_join` 블록이 develop 의 CBRD-28111 블록과 충돌해서, develop 블록은 그대로 두고 이 PR 의 블록만 앞으로 옮겨 풀었습니다. TPC-H SF10 을 성능 서버(8코어, `data_buffer_size=12G`)에 올렸습니다. 쿼리마다 서버를 다시 띄워 cold 다음 warm 을 쟀고, 아래 시간은 warm 입니다.

LIMIT 이 없어도 skip 이 develop 계획보다 빠른 꼴은 있습니다. skip 열은 아래 SQL 에 `/*+ ORDERED USE_NL */` 와 표의 `FORCE INDEX` 를 붙여 강제한 계획이고, 결과는 develop 과 같습니다.

| SQL | 강제 인덱스 | parallelism=4, develop → skip | parallelism=1, develop → skip |
|---|---|---|---|
| (1) | `orders o FORCE INDEX (fk_orders_customer)` | 4.46 → 1.96초 | 15.53 → 8.77초 |
| (2) | `lineitem l FORCE INDEX (pk_lineitem)` | 19.39 → 16.21초 | 58.68 → 46.86초 |
| (3) | `customer c FORCE INDEX (pk_customer)` | 0.83 → 1.30초 | 1.63 → 1.43초 |

```sql
-- (1) 999,982 그룹, 그룹당 15행
SELECT COUNT(*), SUM(cnt) FROM (SELECT o.o_custkey, COUNT(*) cnt FROM orders o, nation n WHERE n.n_nationkey = 0 GROUP BY o.o_custkey) t;
-- (2) 15,000,000 그룹, 그룹당 4행
SELECT COUNT(*), SUM(cnt) FROM (SELECT l.l_orderkey, COUNT(*) cnt FROM lineitem l, nation n WHERE n.n_nationkey = 0 GROUP BY l.l_orderkey) t;
-- (3) 1,500,000 그룹, 그룹당 1행 (JIRA 의 q2)
SELECT COUNT(*) FROM (SELECT c.c_custkey, COUNT(*) FROM customer c, nation n WHERE n.n_nationkey = 0 GROUP BY c.c_custkey) t;
```

(1), (2) 는 outer skip 인덱스 스캔을 워커 4개가 나눠 읽습니다. (3) 은 그룹당 3행 미만인 covered skip 이라 `QO_PARALLEL_GROUPBY_SKIP_MIN_ROWS_PER_GROUP` 에 걸려 직렬로 돌고, 그래서 parallelism=4 에서는 느립니다. 그런데 힌트가 없으면 이 PR 도 세 SQL 모두 parallelism 4, 1 에서 develop 과 같은 계획을 고릅니다. Q13 은 말씀하신 대로 `/*+ USE_NL NO_PARALLEL_SCAN */` 에서만 skip 을 고릅니다(28.0초, develop 같은 힌트 32.2초). 다만 기본 계획(6.0초)보다는 느립니다.

이 PR 에서 같이 고쳤으면 하는 것이 세 가지입니다. 1, 2 는 인라인에 자세히 적었습니다.

1. 병렬 skip 조인에서 inner 가 heap 을 읽으면 그룹 수가 틀립니다.
2. skip 조인 비용에 병렬 스캔과 GROUP BY 정렬이 반영되지 않아 (1), (2) 를 고르지 못합니다.
3. parallelism=1 에서는 이 PR 의 비용으로도 skip 이 더 싼데 정렬 계획을 고릅니다. `;plan detail` 의 정렬 계획과 강제한 skip 계획 비용은 이렇습니다.
   - (1): 4,224,306 과 3,975,002
   - (2): 16,969,499 와 15,896,306
   - (3): 428,313 과 397,502

   힌트가 없으면 skip 조인이 비교에 올라오지 못하는 것 같은데, 어디서 빠지는지 확인해 주실 수 있을까요?

### inline 1 — src/optimizer/query_planner.c:13345 (RIGHT)

여기서 LIMIT 없는 조인의 driving 인덱스에 `groupby_skip` 이 켜지면, executor 는 그 인덱스 스캔을 워커로 나눠 읽으면서 바로 집계합니다(`is_groupby_skip_parallel`). 그런데 inner 가 heap 을 읽는 조인에서는 그룹 수가 적게 나오고, 돌릴 때마다 값이 달라집니다.

```sql
SELECT COUNT(*), SUM(cnt) FROM (SELECT /*+ ORDERED USE_NL */ ps.ps_partkey, COUNT(*) cnt
  FROM partsupp ps FORCE INDEX (pk_partsupp), supplier s
  WHERE ps.ps_suppkey = s.s_suppkey AND s.s_acctbal > -100000 GROUP BY ps.ps_partkey) t;
-- parallelism=4: 1999804 / 1999840 / 1999840, SUM 8000000
-- NO_PARALLEL_SCAN 이나 LIMIT 3000000 을 붙이면 2000000, develop 도 2000000
```

`s.s_nationkey = 3` 으로 바꿔도 305,242~305,245 가 나옵니다(정답 305,247). inner 가 covered 인 위의 (1), (2) 는 맞습니다.

develop 의 `qexec_nl_batch_arm` 은 첫 스캔이 group by skip 이면 다음 스캔의 배치 조인을 끕니다. 그런데 워커가 부르는 `qexec_nl_batch_arm_worker` 는 `outer_is_root=false` 로 들어가서 이 예외를 거치지 않습니다. 배치가 heap 조회 행을 쥐고 있는 사이에 walker 가 켠 `key_start` 가 다른 행에서 소비되는 것으로 보입니다(계측으로 확인하지는 않았습니다).

이 배치 조인은 11-26 에 develop 에 들어온 CBRD-28032 코드라서 이 head 에는 없고, develop 과 sync 하면 만나게 됩니다. 워커 쪽에도 같은 예외를 두는 것은 어떨까요?

### inline 2 — src/optimizer/query_planner.c:5366-5368 (RIGHT)

LIMIT 이 없으면 skip 조인이 "saves the GROUP BY sort the other plans pay" 로 값이 매겨진다고 되어 있는데, 실제로는 그 차이가 거의 나지 않습니다. 위 (1) 의 parallelism=4 정렬 계획은 2,138,231 이고, 그중 GROUP BY 정렬은 15,000,000행에 52,153 입니다(CBRD-27728).

또 정렬 계획의 nl-join 은 outer 가 heap 순차 스캔이라 `qo_parallel_cost_divisor` 로 반이 됩니다. 반면 skip 조인은 outer 가 인덱스 스캔이라 `qo_scan_runs_parallel` 이 false 를 돌려주고, 비용이 3,975,002 그대로 남습니다. 그런데 실제로는 그 인덱스 스캔을 워커 4개가 돌려 1.96초에 끝납니다(정렬 계획 4.46초).

skip 인덱스 스캔이 병렬로 돌 때(`qo_apply_parallel_index_scan_threshold` 가 직렬로 돌리지 않을 때)는 같은 할인을 주고, 아끼는 정렬도 행 수에 맞게 매기면 (1), (2) 를 고를 수 있을 것 같습니다.
