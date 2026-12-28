# CBRD-27187: LIMIT 없는 조인 GROUP BY skip — 실측 보고 (2026-12-08)

질문: "병렬보다 group by skip이 빠른 경우(limit이 없을 때도)가 있지 않아? 그래서 옵티마이저가 group by skip을 고려해야 하는 경우가 없어?"

## 결론

1. **있다.** 아래 두 꼴은 PR이 힌트로 강제한 skip 계획이 develop이 고른 계획(병렬 heap scan 뒤 GROUP BY 정렬)보다 빠르다. 결과는 같다.
   - **o2**: 커버링 FK 인덱스로 GROUP BY하고 그룹당 15행인 꼴. warm 기준 p4에서 1.96초 대 4.46초(2.3배), p1에서 8.77초 대 15.53초(1.8배).
   - **l1**: 커버링 PK의 앞 열로 GROUP BY하고 그룹당 4행인 꼴. p4에서 16.21초 대 19.39초, p1에서 46.86초 대 58.68초.
   - 두 꼴 모두 바깥 skip 인덱스 스캔이 워커 4개로 병렬 실행됐다(trace의 `parallel workers: 4`).
   - 이 외에는 skip이 빨라도 차이가 작거나, 오히려 느리다.
     - 직렬(p1)에서는 q2와 o1(그룹당 1행)도 skip이 빠르다. q2는 1.43초 대 1.63초, o1은 15.36초 대 17.88초다.
     - p4에서는 같은 두 꼴의 skip이 직렬로 돌아(그룹당 행 수 3 미만 커버링 규칙) 더 느리다.
     - 커버링이 아닌 l2와 Q13의 skip은 느리다.
2. **PR은 그 꼴을 고르지 못한다.** 힌트가 없으면 PR의 계획은 develop과 같다. 위 네 꼴 모두 p4와 p1에서 같은 계획, 같은 시간이었다.
   - p4: skip 조인은 바깥이 인덱스 스캔이라 병렬 할인(÷2)을 받지 못한다.
     - `qo_scan_runs_parallel`(query_planner.c:7845)은 heap 순차 스캔만 병렬로 본다.
     - `qo_plan_drives_parallel`(7867)은 인덱스 스캔에 false를 돌려준다.
     - 그러나 실행기는 그 skip 스캔을 워커 4개로 돌렸다.
     - 반대로 정렬 계획은 비용이 ÷2되고, 아끼는 정렬 비용은 1,500만 행에 52,153(전체 비용의 2.4%)밖에 매겨지지 않는다.
   - p1: o2에서 PR 자신의 비용으로는 skip(3,975,002)이 정렬 계획(4,224,306)보다 싼데도 PR은 정렬 계획을 골랐다. 원인은 확인하지 않았다.
3. **PR은 병렬 skip 조인에서 결과가 틀린다.**
   - 조인 안쪽이 heap을 읽는 인덱스 조회이면(supplier pk 조회 뒤 s_nationkey나 s_acctbal 조건), 그룹 수가 적게 나오고 실행마다 달라진다.
   - SUM(cnt)는 맞으므로 행은 다 셌고 그룹 경계만 사라진 것이다.
   - 같은 쿼리를 직렬(NO_PARALLEL_SCAN)이나 LIMIT 형태로 돌리면 맞다.
   - PR은 옵티마이저만 바꾸지만(query_planner.c +71/−47), develop 실행기에 숨어 있던 경로를 열어 준다. 원인은 **후보**다(아래 4절).

## 조건

- **빌드**(release, 같은 컴파일러, `GCC: (GNU) 4.4.7` el6 sysroot):

  | 빌드 | 커밋 | libcubrid sha256 앞 16자 |
  |---|---|---|
  | develop | 328cd2326e | ef59168d368152d6 |
  | PR | e7f9621262 = develop 328cd2326e + PR head d10bb7d5b2 (로컬 merge, 측정 전용; 충돌은 query_planner.c 한 곳으로, develop의 CBRD-28111 블록을 남김) | 90ed1abd45caa078 |

- **시간 측정**: perf-node0, run `20261208-140836-248`. 성능 서버 표준 conf(data_buffer_size=12G, DWB on)에 `parallelism`만 4 또는 1로 바꿨다.
  - 쿼리마다 서버를 다시 띄워 cold 1회, warm 1회를 쟀다. develop과 PR을 번갈아 돌렸다.
  - 오케스트레이터 지시로 한 벌만 쟀다(2회째는 중단).
  - warm의 ioread는 아래 표에 `*`로 표시한 l2skip(PR)을 빼면 모두 0이다.
  - 측정 시간(15:04~15:55) 동안 다른 노드에는 예약이 없었다.
- **공용 SF10 DB**: 두 노드의 기존 DB(7ccb5bc가 적재)는 328cd23이 열지 못했다("System metadata is incompatible"). 그래서 skill P17에 따라 두 노드 모두 328cd23(ef59168d3681)으로 다시 적재했다(14:56). 행 수는 SF10과 같다.
- **직렬 instructions:u**: 이 호스트에서 `perf stat -e instructions:u -p <cub_server>`로 쟀다. DB는 11-27 unload에서 다시 적재한 사본이다.
  - 호스트 load가 52~250이라 이 호스트의 wall time은 근거로 쓰지 않는다.

## 1. 쿼리

모든 꼴은 `SELECT COUNT(*), SUM(cnt) FROM (SELECT k, COUNT(*) cnt ... GROUP BY k) t` 형태다. 작성자의 `SELECT COUNT(*) FROM (...)` 형태는 rewrite가 집계를 지운다(`select 1 ... group by`).

`*skip` 변형은 `/*+ ORDERED USE_NL */`를 붙이고 첫 테이블에 `FORCE INDEX (<인덱스>)`를 단다. develop에서 이 변형은 기본 계획과 같은 계획(sscan + sort)이 된다. develop은 LIMIT 없는 조인 skip을 만들지 않는다.

| 꼴 | SQL(skip 변형 기준) | 그룹 / 행 |
|---|---|---|
| q2 (작성자) | `SELECT COUNT(*) FROM (SELECT /*+ ORDERED USE_NL */ c.c_custkey, COUNT(*) FROM customer c FORCE INDEX (pk_customer), nation n WHERE n.n_nationkey = 0 GROUP BY c.c_custkey) t` | 1.5M / 1.5M |
| Q13 (작성자) | TPC-H Q13. 안쪽 블록에 `/*+ ORDERED USE_NL */`와 `customer FORCE INDEX (pk_customer) left outer join orders`를 쓴다. q13nlnp는 작성자의 `/*+ USE_NL NO_PARALLEL_SCAN */` | 1.5M / 15M |
| o1 | `orders o FORCE INDEX (pk_orders), nation n WHERE n.n_nationkey = 0 GROUP BY o.o_orderkey` | 15M / 15M (그룹당 1행) |
| o2 | `orders o FORCE INDEX (fk_orders_customer), nation n WHERE n.n_nationkey = 0 GROUP BY o.o_custkey` | 1M / 15M (그룹당 15행) |
| l1 | `lineitem l FORCE INDEX (pk_lineitem), nation n WHERE n.n_nationkey = 0 GROUP BY l.l_orderkey` | 15M / 60M (그룹당 4행) |
| l2 | l1과 같고 `SUM(l.l_extendedprice)`를 쓴다(커버링 아님) | 15M / 60M |
| ps1 | `partsupp ps FORCE INDEX (pk_partsupp), supplier s WHERE ps.ps_suppkey = s.s_suppkey AND s.s_nationkey = 3 GROUP BY ps.ps_partkey` | 305,247 / 324,320 |
| lp1 | `lineitem l FORCE INDEX (fk_lineitem_partsupp), supplier s WHERE l.l_suppkey = s.s_suppkey AND s.s_nationkey = 3 GROUP BY l.l_partkey` | 305,085 / 2,431,421 |
| dheap | `partsupp ps FORCE INDEX (pk_partsupp), supplier s WHERE ps.ps_suppkey = s.s_suppkey AND s.s_acctbal > -100000 GROUP BY ps.ps_partkey` | 2,000,000 / 8,000,000 |

## 2. 시간 (perf-node0, 초, cold / warm)

develop의 `*skip` 변형은 develop 기본 계획과 같은 계획이다. warm 시간도 기본과 ±2% 안이라 표에서 뺐다.

### parallelism=4

| 꼴 | develop 기본 | PR 기본(= develop 계획) | PR 강제 skip | skip 스캔 | 결과 |
|---|---|---|---|---|---|
| q2 | 0.890 / 0.833 | 0.904 / 0.863 | 1.332 / 1.304 | 직렬 | 같음 |
| o1 | 9.048 / 8.531 | 9.054 / 8.687 | 13.897 / 13.913 | 직렬 | 같음 |
| **o2** | 5.093 / 4.459 | 5.019 / 4.491 | **1.974 / 1.959** | 워커 4 | 같음 |
| **l1** | 23.799 / 19.390 | 23.548 / 19.333 | **16.925 / 16.206** | 워커 4 | 같음 |
| l2 | 26.952 / 22.512 | 27.123 / 22.589 | 34.913 / 37.060* | 워커 4 | 같음 |
| Q13 | 6.851 / 5.955 | 6.619 / 6.060 | 32.719 / 27.963 (q13skip) | 직렬 | 같음 |
| Q13 작성자 힌트(q13nlnp) | 37.604 / 32.200 | 32.790 / 28.024 (skip) | — | 직렬 | 같음 |

### parallelism=1 (병렬 스캔을 쓸 수 없을 때)

| 꼴 | develop 기본 | PR 기본(= develop 계획) | PR 강제 skip | 결과 |
|---|---|---|---|---|
| q2 | 1.998 / 1.631 | 1.912 / 1.636 | **1.472 / 1.434** | 같음 |
| o1 | 19.658 / 17.880 | 19.698 / 17.889 | **15.500 / 15.360** | 같음 |
| **o2** | 17.197 / 15.526 | 17.196 / 15.518 | **8.879 / 8.774** | 같음 |
| **l1** | 75.427 / 58.683 | 74.529 / 59.349 | **47.954 / 46.857** | 같음 |
| l2 | 85.529 / 69.235 | 83.740 / 69.296 | 188.522 / 79.348* | 같음 |
| Q13 | 20.146 / 17.658 | 19.703 / 17.762 | 33.048 / 28.311 (q13skip) | 같음 |
| q13nlnp | 37.956 / 32.549 | 33.055 / 28.342 (skip) | — | 같음 |

`*`: warm에서도 ioread가 남았다(p4 780,022, p1 25,103). 커버링이 아닌 skip은 lineitem heap을 키 순서로 읽어 12G 버퍼를 넘는다.

### 직렬 instructions:u (이 호스트, parallelism=1, cub_server 전체)

| 꼴 | develop 기본 | PR 강제 skip(직렬) | 차이 |
|---|---|---|---|
| q2 | 9.77G | 7.85G | −20% |
| o1 | 107.51G | 84.88G | −21% |
| o2 | 86.97G | 46.10G | −47% |
| l1 | 295.07G | 257.88G | −13% |
| l2 | 350.16G | 387.85G | +11% |
| ps1 | 91.77G (강제 변형, sscan + sort) | 102.76G | +12% |
| lp1 | 685.98G (강제 변형) | 726.82G | +6% |
| Q13 | 105.62G (기본, hash) | 105.21G (q13skip) | 0% |

## 3. 비용 모델 (PR의 `;plan detail`, 같은 통계)

| 꼴 | p4 정렬 계획 | p4 skip 계획 | p1 정렬 계획 | p1 skip 계획 | 실측 p4 / p1 (warm, 정렬 → skip) |
|---|---|---|---|---|---|
| q2 | 216,767 | 397,502 | 428,313 | 397,502 | 0.83 → 1.30 / 1.63 → 1.43 |
| o2 | 2,138,231 | 3,975,002 | 4,224,306 | 3,975,002 | 4.46 → 1.96 / 15.53 → 8.77 |
| l1 | 8,589,026 | 15,896,306 | 16,969,499 | 15,896,306 | 19.39 → 16.21 / 58.68 → 46.86 |

- **병렬 할인 비대칭**: 정렬 계획의 nl-join은 바깥이 heap sscan이라 `parallel nl-join`으로 ÷2된다. skip 계획은 p4와 p1에서 비용이 같다. 할인이 없다는 뜻이다.
  - 실행기(CBRD-27664)는 o2와 l1의 skip 인덱스 스캔을 워커 4개로 돌렸다.
  - 그룹당 행이 3 미만인 커버링 skip은 `QO_PARALLEL_GROUPBY_SKIP_MIN_ROWS_PER_GROUP`(plan_generation.c:3704)에 따라 직렬로 돈다. q2와 o1이 이에 해당하며, 이 경우는 할인이 없는 편이 맞다.
- **정렬 비용**: o2의 GROUP BY 정렬은 15M 행에 2,138,231 − 2,086,078 = 52,153이다. l1은 60M 행에 208,551이다. QO_UNORDERED SORT_GROUPBY는 `qo_sort_io_cost`를 받지 않아 n log n도 spill도 매겨지지 않는다(develop Note의 CBRD-27728).
- **p1에서도 고르지 않음**: p1의 o2, o1, l1, q2에서 PR 자신의 skip 비용이 정렬 계획보다 낮다. 그런데도 힌트가 없는 PR은 정렬 계획을 골랐다. 원인은 확인하지 않았다(후보 생성이나 비교 단계 중 하나).

## 4. 틀린 결과 (PR, parallelism=4)

| 쿼리 | PR 병렬 skip (워커 4) | 같은 쿼리, 직렬 또는 LIMIT | develop |
|---|---|---|---|
| ps1skip | 305,244 / 305,242 / 305,244 (노드), 305,242 / 305,245 (로컬) | NO_PARALLEL_SCAN 305,247 ×2, `LIMIT 1000000` 305,247 | 305,247 |
| lp1skip | 305,084 / 305,085 (노드), 305,083 (로컬) | NO_PARALLEL_SCAN 305,085 | 305,085 |
| dheap | 1,999,804 / 1,999,840 / 1,999,840 | NO_PARALLEL_SCAN 2,000,000, LIMIT 2,000,000 | 2,000,000 (hash 계획) |
| ps1 + `ORDER BY ps_partkey LIMIT 1000000` | 305,241 | — | 305,247 (develop은 skip을 고르지 않는다) |
| o2skip, l1skip (안쪽이 커버링 pk_nation) | 999,982 / 15,000,000, 맞음 | — | 같음 |

SUM(cnt)는 모든 행에서 맞다(324,320 / 2,431,421 / 8,000,000).

- **원인 후보**(계측 빌드로 확정하지 않음):
  - develop의 `qexec_nl_batch_arm`(query_executor.c:13926)은 첫 스캔이 GROUP BY skip이면 다음 스캔의 배치 조인을 끈다. 주석은 "group by skip: the first scan marks the row that starts a key, for the join row that follows it"이다.
  - 병렬 워커의 `qexec_nl_batch_arm_worker`(13975)는 `outer_is_root=false`로 부르므로 이 예외를 거치지 않는다.
  - 워커의 키 시작 표시는 bool 하나다. 인덱스 walker의 `begin_key_record`(px_scan_index_leaf_slot_walker.hpp:126)가 켜고 `qexec_gby_skip_worker_row`(query_executor.c:33911)가 소비한다.
  - 안쪽이 heap 조회면 배치가 바깥 행을 붙잡아 두었다가 나중에 조인한다. 커버링 조회는 그대로 통과시킨다(`batch->pass`, 13961). 그 사이에 새 키가 시작됐다는 표시가 사라져 다음 키의 행이 앞 그룹에 합쳐진다.
- **판별**: 안쪽이 커버링인 병렬 skip 조인(o2skip, l1skip)은 맞고, heap 조회인 병렬 skip 조인(ps1skip, lp1skip, dheap)만 틀린다. 같은 쿼리를 직렬로 돌리면 맞다. 결과 패턴은 후보와 맞는다.
  - 커버링 대조용으로 만든 dcov(supplier 조건을 뺀 ps1)는 FK 조인 제거로 단일 테이블 skip이 되어 판별에 쓰지 못했다.
- **develop에 닿지 않는 이유**: develop의 조인 skip은 LIMIT이 있을 때만 만들어진다. LIMIT은 `g_grbynum_pred`로 그룹 수를 멈추므로 `is_groupby_skip_parallel`(px_scan_checker.cpp:208)이 false가 되어 직렬로 돈다. ORDER BY LIMIT 형태에서는 develop이 hash 계획을 골랐다.
- **평가**: 이 결함은 PR이 드러내는 결함이다. PR을 살리려면 같은 티켓에서 고쳐야 한다(develop에 머지된 실행기 코드의 결함이 PR로 보이게 되는 경우).

## 5. 한계

- 성능 서버 시간은 한 벌(쿼리마다 cold 1 + warm 1)이다. 2회째는 오케스트레이터 지시로 중단했다.
- spill이 커지는 꼴(정렬 버퍼보다 훨씬 큰 그룹 수)은 15M~60M 행 정도에서만 봤다. 그보다 큰 꼴은 재지 않았다.
- p1에서 PR이 더 싼 skip을 고르지 않는 이유와 틀린 결과의 원인은 코드 읽기와 판별 실험까지만 했다. gdb나 계측 빌드로 확인하지 않았다.

## 6. CBRD-27187 답글 초안 (게시하지 않음)

```
YoungKwon Ham님, 의견 주신 TPC-H SF10 결과를 바탕으로 LIMIT 없는 조인 GROUP BY skip이 develop 계획보다 빠른 꼴이 있는지 추가로 측정했습니다.
(성능 서버 perf-node0, develop 328cd2326e와 develop + PR d10bb7d5b 로컬 merge, release, data_buffer_size=12G, 쿼리마다 서버 재시작 후 cold/warm)

h4. 1. skip이 더 빠른 꼴은 있습니다
||꼴||parallelism=4 (develop → 강제 skip, warm)||parallelism=1||
|orders FK(o_custkey) 커버링 GROUP BY, 그룹당 15행, nation 1행 cross join|4.46 → 1.96초|15.53 → 8.77초|
|lineitem PK 앞 열(l_orderkey) 커버링 GROUP BY, 그룹당 4행|19.39 → 16.21초|58.68 → 46.86초|
|q2 (customer pk, 그룹당 1행)|0.83 → 1.30초 (skip 직렬)|1.63 → 1.43초|
|Q13 (customer pk + orders FK 조회)|5.96 → 27.96초|17.66 → 28.31초|
결과는 모두 같았습니다. 앞의 두 꼴은 바깥 skip 인덱스 스캔이 워커 4개로 병렬 실행됐습니다(CBRD-27664).

h4. 2. 그러나 현재 PR은 그 꼴을 고르지 않습니다
* 힌트가 없으면 위 꼴 모두 develop과 같은 계획을 고릅니다(parallelism 4, 1 모두).
* parallelism=4: skip 조인은 바깥이 인덱스 스캔이라 병렬 할인을 받지 못합니다(qo_scan_runs_parallel()은 heap 순차 스캔만 병렬로 봅니다). 정렬 계획만 ÷2됩니다. 아끼는 GROUP BY 정렬은 1,500만 행에 52,153(전체의 2.4%)으로 매겨집니다(CBRD-27728).
* parallelism=1: o2에서 PR 자신의 비용으로도 skip(3,975,002)이 정렬 계획(4,224,306)보다 싼데 정렬 계획을 골랐습니다. 원인은 아직 보지 않았습니다.

h4. 3. 병렬 skip 조인에서 결과가 틀립니다
안쪽이 heap을 읽는 인덱스 조회인 조인을 skip으로 돌리면 그룹 수가 적게 나오고 실행마다 달라집니다. SUM은 맞습니다.
{code:sql}
SELECT COUNT(*), SUM(cnt) FROM (SELECT /*+ ORDERED USE_NL */ ps.ps_partkey, COUNT(*) cnt
  FROM partsupp ps FORCE INDEX (pk_partsupp), supplier s
  WHERE ps.ps_suppkey = s.s_suppkey AND s.s_nationkey = 3 GROUP BY ps.ps_partkey) t;
-- PR, 워커 4: 305244 / 305242 / 305244 (정답 305247, NO_PARALLEL_SCAN이나 LIMIT을 붙이면 305247)
{code}
안쪽이 커버링 조회인 꼴(위 1의 두 꼴)은 맞습니다. 원인 후보는 병렬 워커의 배치 조인입니다. qexec_nl_batch_arm_worker()는 첫 스캔이 GROUP BY skip일 때 배치를 끄는 qexec_nl_batch_arm()의 예외를 거치지 않아서, 붙잡아 둔 행 사이에서 키 시작 표시가 사라지는 것으로 보입니다(확정 전). develop은 조인 skip이 LIMIT 때만 생기고 그때는 직렬이라 이 경로에 닿지 않습니다. 이 PR이 그 경로를 엽니다.

h4. 4. 이 PR은
LIMIT 없는 조인 skip이 이득인 꼴은 있지만, 지금 PR은 (1) 그 꼴을 비용으로 고르지 못하고 (2) 병렬 실행에서 결과가 틀립니다. 그래서 이 PR을 이대로 머지하지 않는 데 동의합니다.
다시 다룬다면 병렬 skip 조인의 실행기 결함을 먼저 고치고, skip 인덱스 스캔의 병렬 할인과 GROUP BY 정렬 비용(CBRD-27728)을 함께 매겨야 할 것 같습니다.
```
