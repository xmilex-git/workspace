# PR #9584 코드 리뷰 보고서 (2차, 증분)

**PR:** [CUBRID/cubrid#9584](https://github.com/CUBRID/cubrid/pull/9584) / **작성자:** beyondykk9
**HEAD SHA:** `bc09e705cc` (증분 `befc8402a9..bc09e705cc`, merge-base `2c4acd1ba2`)
**JIRA:** CBRD-29397 / **TC PR:** CUBRID/cubrid-testcases#5501 `32796428f`, private-ex#6285 (변경 없음)
**리뷰 일시:** 2026-12-29
**리뷰 결정:** 엔진 PR Request changes / TC PR #5501 Comment

> **TL;DR** (Blocking): 1차에서 지적한 서버 중단은 고쳐졌다. 그런데 기다리는 동안 원래 에러가 `Has been interrupted` 로 바뀌는 질의가 있고, 지금 develop 에 합치면 컴파일되지 않는다. 한 줄을 바꾸면 둘 다 없어진다.

## Summary

- **변경 요약**: `exit_on_error` 가 `query_executor::end_jobs_on_error ()` 로 남은 job 을 멈추고 기다린다.
- **주요 이슈**: 큐에 남은 job 을 꺼내는 한 줄이 에러를 덮고, develop 의 새 함수 모양과 맞지 않는다.
- **확인 필요 사항**: 없음

## Findings

### Blocking (must fix)

1. `src/query/parallel/px_query_execute/px_query_executor.cpp:198`: 큐에서 꺼낸 job 이 이 스레드의 원래 에러를 덮는다.
   ```c
   (void) execute_job_internal (thread_p, m_root_thread_p, j.m_xasl, j.m_xasl_state, m_error_messages_p,
   ```
   - interrupt 가 서 있으면 이 함수는 첫머리에서 `er_set (..., ER_INTERRUPTED, 0)` 을 하고 돌아온다.
   - 사용자는 형변환 에러 대신 `Has been interrupted.` 를 받는다. develop 은 원래 에러를 낸다.
2. 같은 줄: develop 의 PR 9330 이 `rtmem_account` 인자를 더했다. 텍스트 충돌은 없지만 합치면 debug, release 모두 컴파일 에러가 난다 (`cannot convert 'xasl_node*' to 'rtmem_query_account_t*'`).
   - 고치는 자리: 둘 다 이 호출을 `j.m_join_context->sub_running_jobs ();` 로 바꾸면 된다. 시험 빌드에서 확인했다.

## 문제 판정

실제 문제 (1차와 같다). 이슈의 질의가 develop `ae0b53d0a8` debug 를 죽인다.

## JIRA -> Engine PR

| 항목 | PR 상태 | 판정 |
|---|---|---|
| Expected Result, 서버가 죽지 않음 | debug, release 각 5회 | 충족 |

## develop 대비 달라지는 것

| 형태 | develop `ae0b53d0a8` | head + develop | 필요한가 |
|---|---|---|---|
| r1 (케이스 10 모양) 에러 | 형변환 에러 5/5 | 형변환 에러 5/5 | 같다 |
| r2 (케이스 11 모양) 에러 | 중단 (debug 5/5, release 3/5) | 형변환 에러 5/5 | 좋아짐 |
| q1: 큐에 job 이 남음, worker 없음 | 형변환 에러 5/5 | `Has been interrupted` 5/5 | 아니오 (Blocking 1) |
| q2: r1 에 job 하나 더 | 형변환 에러 5/5 | `Has been interrupted` 5/5 | 아니오 (Blocking 1) |
| `KILL QUERY`, 두 모양 각 4회 | 약 1초, 다음 문장 정상 | 같다 | 같다 |

head 의 숫자는 debug 와 release 가 같다.

## TC PRs

| 시나리오 | 근거 | 판정 |
|---|---|---|
| 케이스 10-12 | `befc8402a9` 는 케이스 10 에서 -21019, 새 head 는 통과 | 통과 |
| 큐에 job 이 남은 채 에러 | 없음 | 추가 요청 |

케이스 10-12 의 결과는 새 head 에서 타이밍을 타지 않는다. 케이스 11 은 이전 head 가 케이스 10 에서 이미 죽어 따로 확인되지 않는다. csql 로는 develop 에서 죽는 것을 보았다.

## TLA+ Verification

TLA+ 검증: 미완 (TLC 만 돌렸다. Apalache, scale, trace validation 은 하지 않았다). 다음 head 에서 승인하려면 다시 해야 한다.
- 모형: 블록 하나에 job 셋, 그중 하나가 자기 executor 와 job 둘을 가짐, 스레드 둘, 취소 하나. 상태 515,063개.
- 통과: 교착 없음, 실행 중인 job 을 정리하지 않음, 끝남.
- 깨짐: 첫 에러가 남는다. 위 Blocking 1 이고 런타임에서 재현했다. 에러를 지키는 변형은 통과한다.
- mutant 3개(대기 없음, 잡아 둔 job 을 세지 않음, 큐를 비우지 않음)를 모두 검출했다.

## Runtime Verification

- 빌드: head 를 develop `ae0b53d0a8` 에 합치고 인자만 맞춘 것 (debug, release), 이전 head 를 합친 것 (debug), 시험 수정 (debug, release). develop 은 같은 sha 의 CI tarball.
- 질의 q1 은 `PR-9584-comments-r2.md` 의 SQL. q2 는 r1 의 q 뒤에 `(select count(*) c from big) t` 를 넣은 것.
- csql SIGINT: develop, head, 시험 수정 모두 8회 서버 유지. csql 이 바로 끝나므로 접속이 끊기는 경우를 본 것이다.
- 시험 수정: 이슈, r1, r2, q1, q2 가 debug, release 각 5회 정상. TC 통과 (debug).
- TC (`just ctp sql _36_guava/cbrd_29397`): 이전 head debug FAILED, 새 head debug, release PASSED.
- 하지 않은 것: PR head 를 합치지 않은 채로 빌드, 메모리 검사(`MALLOC_PERTURB_`), 전체 suite.
