# PR #9584 코드 리뷰 보고서 (3차, 증분)

**PR:** [CUBRID/cubrid#9584](https://github.com/CUBRID/cubrid/pull/9584) / **작성자:** beyondykk9
**HEAD SHA:** `b3f4c16362` (증분 `bc09e705cc..b3f4c16362`, merge-base `3915906459`)
**JIRA:** CBRD-29397 / **TC PR:** CUBRID/cubrid-testcases#5501 `1ab3f725d6`, private-ex#6285 (변경 없음)
**리뷰 일시:** 2026-12-29
**리뷰 결정:** 엔진 PR Approve / TC PR #5501 Approve

> **TL;DR** (Non-blocking): 2차에서 막은 두 가지가 모두 고쳐졌다. 원래 에러가 그대로 나오고, 최신 develop 에 합쳐도 컴파일된다. 새로 나온 문제는 없다.

## Summary

- **변경 요약**: 큐에 남은 job 을 `execute_job_internal ()` 로 돌리지 않고 `sub_running_jobs ()` 로 세기만 끝낸다.
- **주요 이슈**: 없음
- **확인 필요 사항**: 없음

## Findings

없음

## 문제 판정

실제 문제 (1차와 같다). 이슈의 질의가 develop `a9ef05ae13` 을 죽인다 (debug 5회 중 3회, release 5회 중 4회).

## JIRA -> Engine PR

| 항목 | PR 상태 | 판정 |
|---|---|---|
| Expected Result, 서버가 죽지 않음 | debug, release 각 5회 정상 | 충족 |

## develop 대비 달라지는 것

증분은 2차에서 시험한 한 줄과 같다. `f853940359` 는 손댄 곳이 없는 자동 머지다 (`git merge-tree` 결과와 tree 가 같다).

| 형태 | develop `a9ef05ae13` | head + develop | 필요한가 |
|---|---|---|---|
| r1 (케이스 10), q1 (케이스 12), q2, q3 에러 | 형변환 에러, 각 5/5 | 같다 | 같다 |
| r2 (케이스 11) 에러 | 죽음, debug 5/5, release 4/5 | 형변환 에러 5/5 | 좋아짐 |
| q4: r1 모양 둘을 UNION ALL | 죽음 5/5 | 형변환 에러 5/5 | 좋아짐 |
| `KILL QUERY`, c1 (r1 모양) 4회 | 약 1.1초, 다음 문장 정상 | 같다 | 같다 |
| `KILL QUERY`, c2 (r2 모양) 4회 | 죽음, debug 4/4, release 2/4 | 약 1.1초, 다음 문장 정상 | 좋아짐 |

따로 적지 않은 숫자는 debug 와 release 가 같다. q3 은 worker 의 job 이 형변환 에러를 내는 모양이다.

## TC PRs

| 시나리오 | 근거 | 판정 |
|---|---|---|
| 케이스 1-14 | head debug, release 통과 | 통과 |
| 케이스 12, 큐에 job 이 남은 채 에러 | 2차에서 `bc09e705cc` 가 같은 질의에 `Has been interrupted` 를 냄 | 통과 |

answer 와 헤더의 케이스 목록이 맞고, 헤더에 `;` 가 없다.

## TLA+ Verification

TLA+ 검증: 통과. `tla-check --final` 의 마지막 줄은 `RESULT: OK` (모형은 리뷰 뒤 지웠다).
- C1 실행 중인 서브쿼리를 정리하지 않음, C2 inline 블록의 메모리는 실행한 스레드가 해제, C3 기다린 뒤에도 원래 에러 유지, C5 기다릴 때 interrupt 가 서 있음, C6 취소를 에러로 바꾸지 않음: TLC, Apalache 귀납 검사 통과
- C4 클라이언트가 진짜 에러를 받음, C7 문장이 끝남: TLC 통과 (귀납 검사에는 넣지 않았다)
- mutant 8개 모두 검출. 이전 develop, 1차 head, 2차 head 의 동작이 각각 C2, C1, C3 과 C4 를 깬다.
- 경계: worker 1, 블록마다 job 2 (상태 387,683), 큰 경계는 job 3 (8,102,544). 한 문장의 worker 는 코드에서 1개다. Apalache 는 worker 2, job 2-3.
- trace validation: 수용 7건, 거부 3건. 계측 빌드는 `97158fa3af` debug, `libcubrid` 9dcc264b33f6.
- 반례: 없음. 기록 1건이 처음에 거부됐고, 계측이 job 0 의 이른 반환을 적지 않은 것이었다.
- 뺀 것: TLAPS (요청 없음), 중첩된 두 블록이 동시에 실패하는 경우 (q4 를 실행해서 확인), CTE 가 worker 를 먼저 띄우는 경우의 실행 기록 (모형에는 있다).

## Runtime Verification

- 빌드: head 를 develop `a9ef05ae13` 에 합친 `97158fa3af`. debug `libcubrid` 2765baa9ae2c, release 151db4f0f027. develop 은 같은 sha 의 CI tarball.
- 메모리 검사: debug 사본, `use_system_malloc=yes MALLOC_CHECK_=3 MALLOC_PERTURB_=165`. 질의 7개(이슈의 질의와 에러 모양 6개)와 취소 모양 2개, 각 2회 모두 정상.
- TC (`just ctp sql _36_guava/cbrd_29397`, testcase `1ab3f725d6`): debug, release PASSED, core 0.
- 하지 않은 것: 전체 suite, PR head 를 합치지 않은 빌드. 새 TC 를 이전 head 에서 돌리지 않았다 (케이스 12 는 2차의 csql 결과로 판단).
