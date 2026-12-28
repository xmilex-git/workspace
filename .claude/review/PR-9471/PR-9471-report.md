# PR #9471 코드 리뷰 보고서

**PR:** [CUBRID/cubrid#9471](https://github.com/CUBRID/cubrid/pull/9471)
**제목:** [CBRD-29073] Do not change the plan when an execution gives up answering an aggregate without its rows
**작성자:** soheejung-cs
**HEAD SHA:** `6efac17a61` (develop merge-base `9c63c1786c`)
**JIRA:** CBRD-29073 (Correct Error, Open) / 연관: CBRD-27361 (회귀 원인), CBRD-29078 (같은 비교에서 걸린 다른 결함)
**TC PR:** CUBRID/cubrid-testcases#5375 (`tc/pr-9471` `f2f4627d06`) / CUBRID/cubrid-testcases-private-ex#6136 (빈 draft)
**리뷰 일시:** 2026-12-24
**리뷰 결정:** 엔진 PR Request changes / TC PR #5375 Comment

> **TL;DR** (Blocking): `MAX` 가 포기하고 병렬 스캔으로 넘어가면 함께 쓴 `COUNT(*)` 가 두 배로 나옵니다. develop 은 플랜마다 첫 번만 틀리는데, 이 PR 은 포기할 때마다 틀립니다. 이 한 곳을 고치면 나머지는 맞습니다.

## Summary

- **변경 요약**: 플랜의 선택(`agg_optimized`)과 이번 실행에서 한 일(`is_answered`)을 나눠 적는다
- **주요 이슈**: 통계로 답한 `COUNT(*)` 에 병렬 워커가 센 값이 더해진다
- **확인 필요 사항**: 없음

---

## Findings

### Blocking (must fix)
- `src/query/query_executor.c:19677` (`qexec_intprt_fnc`) - 행을 읽기로 바뀌어도, 먼저 통계로 답한 `COUNT(*)` 의 값과 `is_answered` 가 남는다. 직렬 스캔은 그 집계를 건너뛰어 맞다. 병렬 워커는 자기 클론에서 행을 세고, 리더의 값에 더한다. 그래서 100,000행 테이블의 `COUNT(*)` 가 200,000 이 된다.
  ```c
  /* px_scan_result_handler.cpp, finalize_node */
  orig_agg_p->accumulator.curr_cnt += cur_agg_p->accumulator.curr_cnt;
  ```
  - 조건: 집계 목록에서 `COUNT(*)` 가 `MAX` 보다 먼저 처리되고(`max (a), count (*)` 순서로 쓴 질의), 테이블이 병렬 스캔을 탈 만큼 크다. 힌트는 필요 없다. 파티션이 없는 테이블도 같다. NOT NULL 열의 `count (b)` 도 `COUNT(*)` 처럼 통계로 답해서 똑같이 틀린다.
  - 빈도(아래 Runtime Verification): develop release 는 포기 227번 중 2번, 이 PR release 는 13번 중 13번, debug 는 12번 중 12번 틀린다. develop 은 첫 포기에서 플랜의 표시를 지우므로 그 뒤로는 `COUNT(*)` 도 함께 포기한다. 이 PR 은 표시를 지우지 않아 매번 다시 틀린다.

## 문제 판정

**실제 문제.** develop `531e34d0c7` 에서 티켓의 세 증상을 모두 재현했다.
- debug: 티켓의 첫 SQL 에서 `expr_agg_prog_settle` assert 로 죽었다. 파티션 테이블의 병렬 스캔에서는 `scan_open_parallel_heap_scan` assert 로 죽었다.
- release: TC Case 6 이 행을 읽고, Case 8 의 `count (b)` 가 0, `min (b)` 가 NULL 이다.

## JIRA -> Engine PR

| 항목 | PR 상태 | 판정 |
|---|---|---|
| debug 서버가 죽지 않고 `MAX` 가 NULL | head debug 에서 TC Case 1~3, 7 정상 | 충족 |
| 파티션 테이블에서 함께 쓴 `COUNT`·`MIN` 의 값이 맞음 | 직렬은 맞음, 병렬은 `COUNT(*)` 가 두 배 | 부분 (Blocking) |
| REPEATABLE READ 뒤에도 READ COMMITTED 가 통계로 답함 | head release·debug 에서 `noscan` | 충족 |
| 다른 세션이 쓰는 동안 `MAX` 를 되풀이해도 맞음 | `MAX` 는 맞음, 함께 쓴 `COUNT(*)` 가 틀림 | 부분 (Blocking) |

design.md 첨부는 없다. CBRD-29078 은 원인이 다르고 이미 develop 에 들어갔다.

## develop 대비 달라지는 것

| 형태 | develop | head | 문제 해결에 필요한가 |
|---|---|---|---|
| 포기한 뒤 같은 플랜의 다음 실행 | 계속 행을 읽음 | 다시 인덱스·통계로 답함 | 필요 |
| `max (a), count (*)` + 병렬 스캔에서 포기 | 플랜마다 첫 번만 두 배 | 포기할 때마다 두 배 | 아니다 (Blocking) |
| 모든 행이 NULL 인 열의 `MAX` 반복 | 한 번 포기하면 행을 읽음 | 매번 인덱스를 끝까지 읽음 | 작성자가 수치와 함께 범위 밖으로 밝힘 |
| 최적화 중 받은 인터럽트 | 지워진 채 행을 읽음 | 질의를 끝냄 | 필요 (남은 오류를 지우는 처리와 짝) |

## TC PRs

| 시나리오 | 근거 | 판정 |
|---|---|---|
| NULL 만 있는 열의 `MAX`·`MIN` | #5375 Case 1~3 | 통과 |
| `COUNT(*)` 가 다시 `noscan` | #5375 Case 4~6 | 통과 (develop release 에서 Case 6 이 다름) |
| 파티션 테이블의 다른 집계 | #5375 Case 7·8 | 통과 (develop release 에서 Case 8 의 세 질의가 틀림) |
| 병렬 스캔으로 넘어간 `COUNT(*)` | 없음 | 미충족 |

답안은 케이스와 맞고, 헤더 주석에 `;` 가 없다. 20,000행은 직렬로 읽혀 Blocking 의 결함을 만나지 못한다. #6136 은 바뀐 파일이 없다.

## TLA+ Verification

해당 없음. `is_answered` 는 실행 하나나 워커 하나가 가진 XASL 클론의 필드다. 이 diff 는 latch, lock, 스레드 사이의 순서를 바꾸지 않는다.

## Runtime Verification

- CI: run 51478967355 (head 와 develop `531e34d` 의 머지 `a41bf92cf7`, `tc/pr-9471`)의 네 suite 통과. `cbrd_29073.sql` ok.
- 빌드: 같은 run 의 head tarball(debug `bb4f9b07`, release `0c89ae12`)과 develop `531e34d0c7` tarball(debug `abaf7d12`, release `b5886d0a`).
- 병렬 `COUNT(*)`: 100,000행, 인덱스 `(a, b)`, `parallelism=4`. 두 세션이 끝에 600행을 넣고 롤백하는 동안 `select max (a), count (*)` 를 한 라운드에 150번 돌렸다. 포기는 trace 의 heap 스캔으로 셌고, 모두 `parallel workers: 4` 였다.

| 빌드 | 파티션 없음: 포기 / 틀림 | 파티션 3개: 포기 / 틀림 |
|---|---|---|
| develop release, 2 라운드 | 227 / 2 | 91 / 1 |
| 이 PR release, 2 라운드 | 13 / 13 | 7 / 7 |
| 이 PR debug, 1 라운드 | 12 / 12 | 1 / 1 |

- 쓰기 세션 없는 재현: 새 파티션 테이블(60,000행)에서 `/*+ PARALLEL (4) */ max (a), count (*)` 를 세 번씩. 첫 질의가 120,000 인 테이블은 develop release 6/6, 이 PR release 5/5, debug 3/4 이다.
- 다른 집계(이 PR release, 병렬 스캔으로 넘어간 실행): `MIN`, 포기하지 않은 `MAX`, NULL 을 허용하는 `count (c)` 는 맞다. 직렬로 읽은 실행은 파티션 유무와 상관없이 모두 맞다.
- 수정안: 행을 읽기로 정해지면 `COUNT(*)` 의 `is_answered` 와 `curr_cnt` 를 지운다. head 에 이것만 더한 release 빌드(`696d1dbe`)에서 병렬로 넘어간 포기 250번이 모두 맞았고, 새 테이블 질의 18개도 맞았다. TC 의 값과 스캔 방식은 head 와 같다. debug 로는 빌드하지 않았다.
- TC 파일은 csql 로 직접 돌렸다. 제안한 케이스는 CTP 로 돌리지 않았다.
- 확인하지 않은 것: 최적화 도중의 인터럽트와 질의 시간 초과(코드로만 읽음).
