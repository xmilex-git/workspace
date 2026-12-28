# PR #9408 코드 리뷰 보고서

**PR:** [CUBRID/cubrid#9408](https://github.com/CUBRID/cubrid/pull/9408)
**제목:** [CBRD-29195] Compute a scan filter operand that is fixed for the execution once, and give it to the page batch as a constant
**작성자:** soheejung-cs
**HEAD SHA:** `b959a7bb90` (develop merge-base `b702ce4075`)
**JIRA:** CBRD-29195 (Improve Function/Performance, Open) / 연관: CBRD-28753, CBRD-29196
**TC PR:** CUBRID/cubrid-testcases#5293 (`tc/pr-9408` `717f73720c`) / CUBRID/cubrid-testcases-private-ex#6055 (draft, `59fcea1d5e`, 답안 두 줄)
**리뷰 일시:** 2026-12-23
**리뷰 결정:** 엔진 PR Request changes (6474254762) / TC PR #5293 Approve (6474255244) / private-ex #6055 게시 없음(리뷰 요청 없음, 확인만)

> **TL;DR** (Blocking): 40자리 NUMERIC 상수가 나오는 식(`n > ? * (10.0 / 110)`)은 배치가 상수를 싣지 못해 스캔 전체가 행 경로로 넘어가고, develop 보다 행당 명령이 1.6~1.9배 든다. 결과와 오류는 모든 모양에서 develop 과 같다. 38자리를 넘는 상수만 받아 주면 나눗셈까지 함께 풀린다.

## Summary

- **변경 요약**: 실행 중 값이 고정이지만 실패할 수 있는 비교 한쪽 식을 실행당 한 번 계산하고, 페이지 배치(한 페이지의 행을 배열로 한꺼번에 거르는 경로)가 상수로 받는다.
- **주요 이슈**: 39~40자리 NUMERIC 상수의 전체 fallback(회귀), `INDEX_CARDINALITY` 조건이 배치로 들어가며 필요 없는 class lock 을 잡음
- **확인 필요 사항**: 없음

---

## Findings

### Blocking (must fix)

1. `src/query/expr_compile.c:4505-4514`, `src/query/expr_batch.c:4775` — `expr_scan_side_once_info ()` 는 `div_numeric_float` 스텝만 빼는데, 40자리 값은 곱셈·덧셈·뺄셈에서도 나온다. `10.0 / 110`, `1.0 / 3` 은 행을 읽기 전에 40자리 값으로 계산되므로 `? * (10.0 / 110)` 의 행 스텝에는 나눗셈이 없다.
   - 이 항은 상수 leaf 가 되고, `eb_num_leaf_constant ()` 가 128비트를 넘는 값을 거절한다. `consts_why` 가 남아 모든 페이지가 행 경로로 돌아간다(trace: `batch pages: 0 (row path: 5, last: unsupported NUMERIC filter constant)`).
   - develop 은 이 항만 행마다 계산하고, 앞 항이 행을 다 떨군 페이지는 배치로 끝낸다. 그래서 앞 항이 많이 거르는 필터가 느려진다. 이 PR 이 `6697d393c` 에서 BIGINT 에 대해 고친 회귀와 같은 종류다.
   - 160만 행, release, 직렬, 행당 `instructions:u`:

   | 조건 | develop | head | 시험 수정 |
   |---|---|---|---|
   | `id > 1500000 AND n > ? * (10.0 / 110)` | 776 | 1226 | 234 |
   | `k < 9 AND n > ? * (1.0 / 3)` | 670 | 1283 | 229 |
   | `k < 9 AND n > ? - 1.0 / 3` | 669 | 1279 | - |
   | `k < 9 AND n > ? / 3.0` | 669 | 578 | 233 |
   | `k < 9 AND n > ? * 1.5` (대조) | 377 | 267 | 276 |

   - 시험 수정: `eb_num_leaf_constant ()` 에서 39~40자리 계수를 100으로 나누고, 나머지가 0 인지만 기억해 이미 있는 "열의 scale 아래 자리" 분기로 보낸다. 그러면 나눗셈 예외도 필요 없다. 39~40자리 경계 값 720회 실행의 결과가 develop 과 같다(차이 0줄).

### Non-blocking (should consider)

2. PR 본문 "배치 상수로 쓰지 않는 두 경우 … 그 조건만 행마다 평가합니다" 는 `n > ? / 3.0` 에서 성립하지 않는다. 이 항의 값도 공유 노드라 `eb_share_snapshot ()` 이 40자리 값을 벡터에 담지 못하고 chunk 를 돌려보낸다(trace: `batch pages: 3 (row path: 2, last: shared NUMERIC too wide)`, 20만 행 표에서는 `gave up`). develop 도 같은 fallback 을 하므로 회귀는 아니다. 1번을 고치면 함께 없어진다.
3. `src/query/expr_compile.c:4669, 4680` — develop 은 `INDEX_CARDINALITY` 가 든 항이 있으면 배치를 쓰지 않는다(`expr_scan_pred_kid_runs_linked_query ()`: 행 경로가 닿지 않을 행 때문에 class lock 을 잡지 않기 위해서). 이 검사는 leaf 가 아닌 항에만 걸리는데, 이제 이 항이 leaf 가 되어 검사를 지나친다.
   - `k = 1000 AND i > INDEX_CARDINALITY ('u', 'u_i', ?)` (`k = 1000` 인 행 없음): develop 은 `u` 에 lock 을 잡지 않고, head 는 SCH_S 를 잡는다(`cubrid lockdb`). 다른 세션이 `ALTER TABLE u` 를 커밋하지 않은 동안 develop 은 바로 0 을 돌려주고 head 는 그 세션이 끝날 때까지 기다린다(debug 빌드).

## 문제 판정

**실제 문제.** develop `2de4ff14a9` release 에서 `b > ?` 는 행당 257 명령, `b > CAST (? AS BIGINT) + 1` 은 1600 명령이다(160만 행, 직렬). 결과는 같고 실행 비용만 6배다. 호스트 변수 산술과 CAST 는 응용이 흔히 쓰는 모양이다.

## JIRA -> Engine PR

기준: Acceptance Criteria 세 항목과 Implementation 의 변경.

| 항목 | PR 상태 | 판정 |
|---|---|---|
| `a > ? + 1`, `? * 2`, `CAST (? …)` 가 `a > ?` 와 같은 수준 | `b > ?` 260, `CAST (?) + 1` 253, `CAST (?) * 2` 256 명령/행 (develop 1600, 1591) | 충족 |
| 결과·오류가 develop 과 같다 | 대조 2,938줄 + 6,004줄 차이 0 (아래 Runtime) | 충족 |
| CTP 에 새 실패가 없다 | run 51249035891 의 실패 중 이 PR 것은 `cbrd_27215_expr_program` 하나, 답안을 private-ex#6055 가 고침 | 충족 |
| 판정·행 평가·배치·값 공유·BIGINT 제한 제거 | 구현됨 | 충족 |
| NUMERIC 상수는 배치가 싣는 범위만 상수로 받는다 | 나눗셈만 제외, 40자리 곱셈·뺄셈은 전체 fallback | 부분 (Blocking 1) |

첨부(design.md, test.md)는 없다. CBRD-28753 의 D-8·D-9 를 이 이슈가 처리한다.

## develop 대비 달라지는 것

| 형태 | develop | head | 문제 해결에 필요한가 |
|---|---|---|---|
| 정수·날짜·DOUBLE·NUMERIC 열과 고정 식 | 행마다 계산, 배치 안 행별 항 | 한 번 계산, 배치 상수 | 예 |
| 40자리 NUMERIC 상수가 나오는 식 | 앞 항이 거른 페이지는 배치 | 스캔 전체가 행 경로 | 아니오 (Blocking 1) |
| `INDEX_CARDINALITY` 가 든 항 | 배치 거절, 필요한 행에서만 lock | 배치 사용, 첫 chunk 에서 lock | 아니오 (Non-blocking 3) |
| 상수 계산이 실패하고 필요한 행이 없을 때 | 배치 | 오류를 버리고 행 경로 | 예 (오류 시점 보존) |
| `EXPR_COMPILE` trace 의 `raw / row` 수 | `raw 0 / row 1` | `raw 1 / row 0` | 예 (답안 갱신됨) |

## TC PRs

기준: PR 본문의 확인 항목이 TC 에 있고, 모든 case 에 답안이 있다.

| 시나리오 | 근거 | 판정 |
|---|---|---|
| 열 타입별 결과, 재실행, 타입이 다른 값 | #5293 Case 1, 2, 10 | 통과 |
| 왼쪽 식, OR, NOT, 출력 목록에 같은 식 | Case 3 | 통과 |
| 오류가 나는/나지 않는 조건, 순서, 실패 뒤 재실행 | Case 4~9 | 통과 |
| 병렬 워커 4개 | Case 11 | 통과 |
| NL 조인 안쪽, 상관 부질의, key filter | Case 12 | 통과 |
| NUMERIC 열과 BIGINT 범위 끝 | Case 13 | 통과 |
| 배치가 상수로 받는지 | private-ex#6055 `coverage.answer` 두 줄 | 통과 |

- 헤더 주석에 `;` 없음, 답안과 case 짝이 맞음. 리터럴 쌍둥이 질의가 있어 답안의 옳고 그름을 파일 안에서 볼 수 있다.
- 결과를 지키는 TC 라 develop 에서도 통과하는 것이 맞고, 본문도 그렇게 적었다. 40자리 NUMERIC 상수 값은 없다(제안).

## TLA+ Verification

**해당 없음.** diff 는 `EXPR_PROG`(필터 프로그램)의 스텝 표시와 배치 계획만 바꾼다. 둘 다 XASL clone 하나, 스레드 하나가 갖고, 병렬 워커는 각자의 clone 을 쓴다. 스레드가 나눠 쓰는 상태나 순서는 바뀌지 않는다.

## Runtime Verification

- 빌드: gha-ci run 51249035891 의 tarball. head = PR `b959a7bb90` + develop `2de4ff14a9` (`07680025b9`, debug `9c19a40de8`, release `99eaf4ca31`), develop = `2de4ff14a9` (debug `712d0bd39f`, release `3328e2dc01`). 괄호 안은 `libcubrid.so.11.5` sha256 앞자리.
- 결과 대조(CS, debug): 비교 연산자 4개 x 식 16종, 상관 부질의, NL·left join, CONNECT BY, GROUP BY, 분할 표, key filter, UPDATE/DELETE, PL/CSQL 재귀. 2,938줄 중 차이 0.
- 같은 파일을 head debug 에서 `use_system_malloc=yes`, `MALLOC_CHECK_=3 MALLOC_PERTURB_=165` 로 돌려도 차이 0, assert·core 없음.
- lock: 두 세션, debug 빌드. develop 2.3초(대기 없음) / head 6.3초(상대 rollback 까지).
- 명령 수: SA `csql -S`, `perf stat -e instructions:u`, 160만 행, 빈 세션을 뺀 값. 두 번 반복해 1% 안쪽.
- 벽시계: 근거로 쓰지 않는다. 호스트 부하가 높고(load 500) 성능 서버 두 대는 연결되지 않았다.
- 작성자용 재현 SQL(5만 행, `k = 7 AND n > ? * (10.0 / 110)`, release, CS): develop `batch pages 139..192 (row path 0..7)`, head `batch pages 0 (row path 139..192)`, 결과는 둘 다 599.
- 시험 수정: 두 파일만 다시 컴파일해 head release 앞에 얹었다. 고치지 않은 두 파일로 같은 방법을 쓴 대조는 1222 / 1256 / 563 / 244 로 CI 빌드 값과 같은 수준이다. 병렬·CS 모드에서는 돌리지 않았다.
- TC: #5293 은 run 51249035891 에서 sql(shard 09)과 sql_by_cci(shard 09)에서 ok(엔진 `07680025b9`, debug). head debug 에서 `just ctp sql` 1/1 통과. develop debug 에서는 돌리지 않았다(판정과 무관, 작성자가 develop 통과를 본문에 적음). private-ex#6055 는 `just ctp shell` head debug 1/1 통과.
- CI 의 나머지 실패(`cbrd_28247`, `cbrd_29127`, `cbrd_28403`, `cbrd_27594`, `cbrd_25817`)는 다른 run 에서도 실패한다.
