# PR #9471 코드 리뷰 보고서 (2차, 새 커밋만)

**PR:** [CUBRID/cubrid#9471](https://github.com/CUBRID/cubrid/pull/9471)
**제목:** [CBRD-29073] Do not change the plan when an execution gives up answering an aggregate without its rows
**작성자:** soheejung-cs
**HEAD SHA:** `92deffd8fe` (지난 리뷰 `6efac17a61`)
**JIRA:** CBRD-29073 (Correct Error, Confirmed) / 연관: CBRD-27361 (회귀 원인)
**TC PR:** CUBRID/cubrid-testcases#5375 (`tc/pr-9471` `53ba0ff8c9`) / CUBRID/cubrid-testcases-private-ex#6136 (바뀐 파일 없음)
**리뷰 일시:** 2026-12-24
**리뷰 결정:** 엔진 PR Approve / TC PR #5375 Approve

> **TL;DR** (Non-blocking): 지난 리뷰에서 지적한 `COUNT(*)` 두 배가 고쳐졌습니다. 병렬로 넘어간 포기에서 이전 head 는 모두 틀리고, 새 head 는 모두 맞습니다. 새로 지적할 것은 없습니다.

## Summary

- **변경 요약**: 행을 읽기로 정해지면, 먼저 통계로 답한 `COUNT(*)` 를 되돌리고 다시 센다 (`qexec_intprt_fnc`, 11줄)
- **주요 이슈**: 없음
- **확인 필요 사항**: 없음

---

## Findings

없음

## 문제 판정

**실제 문제.** 1차 보고서의 판정과 같다. 병렬 스캔에서 `COUNT(*)` 가 두 배가 되는 것은 develop `531e34d0c7` 에서도 재현했다.

## JIRA -> Engine PR

| 항목 | PR 상태 | 판정 |
|---|---|---|
| 병렬 스캔에서 `COUNT(*)` 가 맞음 | 새 head release 포기 3,167번, debug 29번 모두 맞음 | 충족 |
| NOT NULL 열의 `COUNT(b)` 가 맞음 | 위 횟수에 들어 있음 | 충족 |
| 파티션 테이블에서 함께 쓴 집계의 값이 맞음 | 직렬과 병렬 모두 맞음 | 충족 |
| 나머지 항목 | 1차에서 충족, 새 커밋이 건드리지 않음 | 충족 |

JIRA 본문에 '병렬 스캔' 절이 더해져 1차에서 부탁한 내용이 들어갔다.

## develop 대비 달라지는 것

| 형태 | develop | head | 문제 해결에 필요한가 |
|---|---|---|---|
| `max (a), count (*)` 가 포기하고 병렬 스캔 | 플랜마다 첫 번은 두 배 | 맞는 값 | 필요 |
| 같은 질의가 포기하고 직렬 스캔 | 통계 값을 씀 | 행을 다시 셈 | 필요 (병렬과 같은 자리) |

나머지 행은 1차 보고서와 같다.

## TC PRs

| 시나리오 | 근거 | 판정 |
|---|---|---|
| 병렬 스캔으로 넘어간 `COUNT(*)`, `COUNT(b)` | #5375 Case 9 | 통과 |
| Case 1~8 | 1차에서 확인, 바뀌지 않음 | 통과 |

Case 9 는 이전 head 에서 실패한다. 답안과 다른 것은 Case 9 의 네 질의뿐이고(diff 8줄), 모두 120000 이다. 헤더 주석에 `;` 가 없다.

## TLA+ Verification

해당 없음. `is_answered` 와 `curr_cnt` 는 실행 하나가 가진 XASL 클론의 필드다. 이 diff 는 latch, lock, 스레드 사이의 순서를 바꾸지 않는다.

## Runtime Verification

빌드는 모두 CI tarball 이다. 새 head 는 develop `746253cf29` 와의 머지 `6402fcc918`(release `0ac6f39f`, debug `93405eb6`), 이전 head 는 머지 `a41bf92cf7`(release `0c89ae12`, debug `bb4f9b07`)다.

- 저장된 플랜을 되풀이: 100,000행, 테이블마다 넣고 롤백하는 세션 넷, 읽는 세션마다 40초, `parallelism=4`. 포기는 trace 로 셌고 모두 병렬이었다.

| 질의 | 이전 head release: 포기 / 틀림 | 새 head release: 포기 / 틀림 |
|---|---|---|
| `max(a), count(*)`, 파티션 없음 | 962 / 962 | 917 / 0 |
| `max(a), count(b)`, 파티션 없음 | 949 / 949 | 923 / 0 |
| `max(a), count(*)`, 파티션 3개 | 621 / 621 | 657 / 0 |
| `max(a), count(b)`, 파티션 3개 | 633 / 633 | 670 / 0 |

- 새 head debug, 쓰기 세션 둘: 질의 6개를 80번씩. 포기 44번(병렬 29번) 모두 맞고 assert 와 오류가 없다.
- 새 테이블(60,000행)에서 질의 4개를 같은 플랜으로 세 번씩: 새 head release·debug 는 72개 모두 맞다. 이전 head debug 는 36개 중 6개가 틀린다. 이전 head release 의 36개는 이번에는 모두 맞았다.
- CTP `cbrd_29073.sql`: 새 head release PASSED. 이전 head release·debug FAILED (Case 9). 새 head debug 는 csql 로 돌렸고, 오류 없이 끝났으며 Case 7~9 의 값이 답안과 같다.
- 확인하지 않은 것: 새 head debug 의 CTP, 최적화 도중의 인터럽트와 질의 시간 초과.
