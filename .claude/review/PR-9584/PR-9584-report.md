# PR #9584 코드 리뷰 보고서

**PR:** [CUBRID/cubrid#9584](https://github.com/CUBRID/cubrid/pull/9584)
**제목:** [CBRD-29397] Clear a subquery with a px_executor on the thread that ran it when it was not a parallel job
**작성자:** beyondykk9
**HEAD SHA:** `befc8402a9` (develop merge-base `2c4acd1ba2`)
**JIRA:** CBRD-29397 (Correct Error, Develop) / 연관: CBRD-29246
**TC PR:** CUBRID/cubrid-testcases#5501 (`tc/pr-9584` `732015241e`) / CUBRID/cubrid-testcases-private-ex#6285 (빈 draft)
**리뷰 일시:** 2026-12-28
**리뷰 결정:** 엔진 PR Request changes / TC PR #5501 Comment

> **TL;DR** (Blocking): 이슈의 서버 중단은 고쳐진다. 그런데 job 을 넘긴 블록이 `run_jobs ()` 전에 실패하거나 취소되면, worker 가 실행 중인 서브쿼리를 다른 스레드가 정리해 서버가 죽는다. develop 은 같은 질의에서 에러만 낸다.

## Summary

- **변경 요약**: `px_executor` 가 있어도 job 으로 넘기지 않은 aptr 는 실행한 스레드가 정리한다 (`is_px_job`).
- **주요 이슈**: 에러·취소 경로에서 job 이 끝나기를 기다리지 않은 채 정리한다.
- **확인 필요 사항**: 없음

---

## Findings

### Blocking (must fix)

1. `src/query/query_executor.c:3505` (`qexec_clear_xasl_for_parallel_aptr`): 실행 중인 job 을 다른 스레드가 정리한다.
   ```c
   else if (aptr->px_executor == NULL || !aptr->is_px_job)
   ```
   - `query_executor::run_jobs ()` (넘긴 job 을 모두 기다리는 함수) 전에 실패하면 `exit_on_error` 는 기다리지 않고 나간다.
   - develop 은 `px_executor` 가 있는 블록에 들어가지 않는다. 이 PR 은 inline 으로 돈 블록에 들어가 그 아래 job 까지 정리한다. 그 job 은 `px_executor` 가 없어 `is_px_job` 을 보지도 않는다.
   - 사용자가 보는 결과: develop 에서 에러만 나던 질의와 취소가 서버를 죽인다 (debug, release).
   - 고치는 자리: `exit_on_error` 에서 `px_executor` 의 남은 job 을 멈추고 끝날 때까지 기다린다. 시험 빌드에서 확인했다 (Runtime Verification).

## 문제 판정

실제 문제. 이슈의 질의가 develop `be1d60119c` 의 CI 빌드에서 서버를 죽인다 (debug 1회 중 1회, release 3회 중 1회).

## JIRA -> Engine PR

| 항목 | PR 상태 | 판정 |
|---|---|---|
| Expected Result `1, 1, 2, 2`, 서버가 죽지 않음 | debug, release 각 3회, TC Case 1-4 | 충족 |

`design.md` 는 없다. CBRD-29246 은 이 결함을 찾은 계기일 뿐 다른 결함이다.

## develop 대비 달라지는 것

| 형태 | develop `be1d60119c` | head + `be1d60119c` | 문제 해결에 필요한가 |
|---|---|---|---|
| 이슈의 질의 | 서버 중단 | `1 1 2 2` | 예 |
| inline 블록이 job 을 넘긴 뒤 에러 (r1) | 에러만, 5회 | 서버 중단 3/3 | 아니오 (Blocking 1) |
| 같은 모양, release (e1) | 에러만, 5회 | 서버 중단 3/3 | 아니오 (Blocking 1) |
| 같은 모양에서 취소 (e4) | 서버 중단 0/12 | 서버 중단 5/12 (debug 3/6, release 2/6) | 아니오 (Blocking 1) |
| 그 블록이 job 자체일 때 에러 (e2, r2) | 서버 중단 (release 3/3, debug 2/2) | 서버 중단 (debug, release 각 3/3) | develop 에도 있는 결함, 원인이 같다 |

## TC PRs

| 시나리오 | 근거 | 판정 |
|---|---|---|
| UNION / UNION ALL, 뷰, DIFFERENCE / INTERSECT, 테이블, plan cache | #5501 Case 1-9 | 통과 |
| job 이 도는 동안 에러 | 없음 | 추가 요청 |

- 수정 전 실패, 수정 후 통과를 debug 와 release 에서 확인했다. answer 는 결과와 같고, 헤더에 `;` 가 없다.
- Case 9 의 trace 는 Case 8 의 힌트가 든 계획을 찍는다. 캐시에서 온 계획이라 develop 의 `SHOW TRACE` 가 원래 그렇게 한다. 지적하지 않는다.

## TLA+ Verification

TLA+ 검증: 실패 (head 의 결함 H1) — `tla/px-clear` (게시 뒤 삭제)
- 속성: C1 자기 heap 에서 해제 (JIRA), C2 실행 중인 블록을 정리하지 않음 (PR 주석), C3 질의가 끝남. 고친 변형은 C1-C3 TLC 통과, IndInv 는 Apalache 통과. TLAPS 요청 없음.
- 결함: H1. head cfg 가 C2 를 어긴다. 런타임에서 재현했다. 고친 변형은 통과한다.
- mutant: 4개 모두 검출 (develop 동작 둘, `add_job ()` 결과를 안 보는 flag, 세지 않은 job).
- 경계: 블록 하나, job 둘, inline 서브쿼리 하나, helper 하나. scale 은 블록이 job 인 모양까지.
- trace validation: 수용 3건 (정상, 중단, 고친 빌드), 거부 2건.
- 최종: `RESULT: FAILED (1)`. 실패한 것은 H1 의 cfg 하나다.

## Runtime Verification

- 질의: r1 은 `PR-9584-comments.md` 의 SQL, r2 는 r1 에서 바깥 `select * from (...) a` 를 뺀 것. e1, e2 는 r1, r2 와 모양이 같고 p 와 둘째 피연산자가 1행 테이블을 읽는다. e4 는 e1 의 r 을 에러 없는 큰 join 으로 바꾼 것이고, 1.2초 뒤 csql 에 SIGINT 를 보낸다.
- 리뷰: 엔진 6529203519 (Request changes), TC 6529203761 (Comment).
- 빌드: develop `be1d60119c` 의 CI tarball (debug, release). PR 은 CI 빌드가 없어 head 를 `be1d60119c` 에 합쳐 직접 빌드했다 (optdebug, release).
- PR 빌드의 e1 core: worker 가 `hjoin_probe_step` 에서 죽었다. 취소 core: `execute_job_internal -> qexec_clear_xasl_for_parallel_aptr (4단) -> scan_batch_keep_free`, 다른 스레드의 heap 을 해제하는 assert.
- 이벤트 기록: worker 가 q 시작 -> inline 서브쿼리 에러 -> main 이 q 정리 -> worker 가 q 종료.
- 시험 수정 (optdebug, `exit_on_error` 에서 interrupt 를 세우고 대기): e1 5회, e2 5회 에러만. 취소 6회 서버 유지. 이슈의 질의 3회 정상.
- 결과 비교: 집계, merge join, hash join, CTE, 상관 서브쿼리 5문장. PR 빌드 10회와 직렬 develop 의 출력 71줄, 다른 줄 0.
- TC (`just ctp sql _36_guava/cbrd_29397`, `732015241e`): PR 빌드 debug, release PASSED. develop debug, release FAILED (core).
- PR 9574 (`be1d60119c`): 텍스트 충돌 없음 (`git merge-tree` rc=0). 9574 는 interrupt 를 지우는 자리만 바꾸고 정리와 job 대기는 건드리지 않는다. 의미 충돌 없음.
- PR 9330 (`eb2e743e12`): worker heap 을 job 끝에 비운다. debug 의 이슈 질의는 이제 `pop_resource_tracks` 의 assert 로 죽는다. 이 PR 이 worker 에서 먼저 해제하므로 맞물린다.
