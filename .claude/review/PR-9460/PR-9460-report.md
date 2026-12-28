# PR #9460 코드 리뷰 보고서

**PR:** [CUBRID/cubrid#9460](https://github.com/CUBRID/cubrid/pull/9460)
**제목:** [CBRD-29299] Do not lose a commit's wakeup while the log flush daemon falls asleep
**작성자:** soheejung-cs
**HEAD SHA:** `f258bd4a35` (develop merge-base `f197186658`)
**JIRA:** CBRD-29299 (Sub-task, Open) / 연관: CBRD-29298 (상위)
**TC PR:** CUBRID/cubrid-testcases#5364 (`tc/pr-9460` `9a4a68cf99`) / CUBRID/cubrid-testcases-private-ex#6124 (`845efd0834`), 둘 다 변경 없음
**리뷰 일시:** 2026-12-24
**리뷰 결정:** 엔진 PR Approve / TC PR 두 건은 변경이 없어 리뷰하지 않음

> **TL;DR** (Non-blocking): 고칠 점을 찾지 못했습니다. develop 에서 커밋이 약 1초 멈추는 문제를 재현했고, 이 PR 에서는 나오지 않습니다. 커밋 속도와 다른 데몬의 CPU 사용은 그대로입니다.

## Summary

- **변경 요약**: 데몬이 SLEEPING 으로 바꾼 뒤 자기 직전에 요청과 정지를 다시 읽고, `waiter::m_status` 를 원자 변수로 바꿉니다.
- **주요 이슈**: 없음
- **확인 필요 사항**: 없음

---

## Findings

없음

## 문제 판정

**실제 문제.** develop `d3d26599d0` release 빌드에서 재현했습니다. 로그 플러시 데몬이 주기를 정하고 잠들기까지의 틈을 300us 로 넓히고 두 세션이 함께 커밋하게 했습니다. 12초 동안 한 세션만 약 1초 걸린 바퀴가 11번 나왔습니다. 틈을 넓히지 않은 부하에서도 20초에 1번(1,000.4ms) 나왔습니다. 결과는 맞고 시간만 걸립니다.

## JIRA -> Engine PR

| 항목 | PR 상태 | 판정 |
|---|---|---|
| 재현 부하에서 한 세션만 약 1초 걸리는 바퀴가 0 | 틈 300us: develop 11, PR 0. 작성자 10분 측정: 16 -> 0 | 충족 |
| 커밋 지연의 중앙값과 처리량이 나빠지지 않음 | 아래 Runtime Verification 표: 차이가 회마다의 흔들림 안 | 충족 |
| `wait_for`, `wait_inf` 가 자기 직전에 할 일을 다시 확인 | `goto_sleep ()` 뒤, `m_mutex` 를 쥔 채 확인 | 충족 |
| `m_status` 를 원자 변수로 | seq_cst 저장과 읽기. 빼면 깨움을 잃음(단위 시험 1,000ms) | 충족 |
| 요청 표시를 넘기는 곳은 로그 플러시 데몬 하나 | `log_flush_daemon_init ()` 만 `has_work` 를 넘김 | 충족 |
| 모든 데몬이 자기 직전에 정지 표시를 확인 | `looper::put_to_sleep ()` 의 람다. 빼면 정지가 끝나지 않음 | 충족 |

`design.md` 는 첨부되지 않았습니다. 판정: 충족.

## develop 대비 달라지는 것

| 형태 | develop | head | 문제 해결에 필요한가 |
|---|---|---|---|
| 잠드는 순간에 온 플러시 요청 | 최대 1초 뒤 처리 | 바로 처리 | 필요 |
| 잠드는 순간에 온 정지 | 한 주기 뒤, 시한이 없으면 끝나지 않음 | 바로 끝남 | 같은 틈, JIRA 에 적힌 범위 |
| 다른 데몬의 자는 시간 | - | 같음. `has_work` 를 넘기지 않아 정지 표시만 더 읽음. 쉬는 서버 15초: CPU 14틱 -> 15틱, 문맥 전환 18,270 -> 18,041 | - |
| 페이지 플러시 데몬의 `was_woken_up ()` | 깨움이면 한 번 더 씀 | 같음. 정지일 때만 새로 true 가 되고, 그때는 루프가 끝남 | - |

## TC PRs

| 시나리오 | 근거 | 판정 |
|---|---|---|
| 잠들기 직전의 요청, 정지, 요청 20만 번 | `unit_tests/thread/test_sleep.cpp`: develop 코드 3,000ms, head 통과 | 통과 |
| 서버에서 커밋 지연 | 두 사건의 시각이 겹쳐야 나와 TC 로 고정할 수 없음(PR Remarks) | 해당 없음 |

두 TC PR 에 변경이 없습니다. 판정: 검토할 파일 없음.

## TLA+ Verification

```
TLA+ 검증: 통과 - .claude/review/PR-9460/tla/flush-wakeup
- C1 잠드는 순간의 플러시 요청이 시한 없이 처리됨 (JIRA, PR 설명): safety TLC 통과, IndInv 귀납성 Apalache 통과, liveness TLC 통과
- C2 정지를 잃지 않음 (PR 설명): safety TLC, IndInv Apalache, liveness TLC 통과
- C3 waiter 의 assert 가 유지됨 (코드): safety TLC, IndInv Apalache 통과
- C4 요청이나 정지가 있을 때만 자기를 건너뜀 (JIRA, PR 설명): safety TLC, IndInv Apalache 통과
- 결함: 없음
- mutant: 9개 cfg 모두 위반 검출 / 살아남은 mutant: 없음
- 경계: 커밋 2명 x 2번, 다른 요청자 1명, 시한 만료 1번. scale 은 커밋 3명. Apalache 는 횟수 전 범위. liveness 는 TLC 경계 안에서만
- trace validation: 수용 7건(head 6, 예전 동작 1), 거부 5건
- 반례: 없음. 기록 하나가 모델에 없던 길(한 바퀴가 주기보다 길면 자지 않음)을 보여 모델에 넣었고, 다시 통과
- 모델 밖: commit_batch 의 대기, group commit 간격이 0 이 아닌 설정. TLAPS 요청 없음
```

`RESULT: OK` (`tla-check --final`, 28개 cfg 통과, 실행 `flush-wakeup-20261224-180059-2522005`)

## Runtime Verification

- **서버 비교**: gha-ci release 설치본. develop `d3d26599d0` 과 이 PR 을 거기에 합친 `d0218f977d` 입니다. 공용 디스크의 흔들림을 빼려고 두 쪽 모두 fsync 를 건너뛰었습니다.

  | 부하 | develop | head |
  |---|---|---|
  | 틈 300us, 1세션 12초: 900ms 넘은 커밋 | 2,228 중 8 | 6,460 중 0 |
  | 틈 300us, 2세션 12초: 한 세션만 약 1초 | 11 | 0 |
  | 그대로, 1세션 중앙값 (4초씩 5회의 중앙값) | 0.315ms | 0.307ms |
  | 그대로, 2세션 중앙값 (같음) | 0.359ms | 0.360ms |
  | 그대로, 16세션 초당 커밋 (같음) | 11,841 | 11,929 |

- **단위 시험**: `test_sleep.cpp` 를 엔진 빌드 없이 네 가지 `thread_waiter`/`thread_looper` 와 컴파일했습니다. develop 코드는 3,000ms 를 다 자고, `m_status` 만 원자 변수가 아닌 변형은 요청 하나가 1,000ms 걸리고, 정지 확인을 뺀 변형은 5초 뒤에도 잡니다. head 는 통과합니다.
- **optdebug 서버**: head 에 기록용 코드를 넣어 8번 돌렸습니다. assert 와 core 는 없었습니다. 틈을 3ms 로 넓힌 2세션에서 900ms 넘은 커밋은 예전 동작이 48 중 8, head 가 156 중 0 입니다. 정지가 틈에 온 실행에서는 데몬이 잠들지 않고 끝났습니다.
- **돌리지 않은 것**: 엔진 빌드에 들어간 `ctest` 등록, TSan(이 호스트에 라이브러리가 없음).
- **CI** 51302651653: build, medium, sql, sql_by_cci 통과. shell 은 3건 실패했습니다. `check_option`, `_06_partition_extend`, `cbrd_28270` 은 다른 실행에서도 105, 95, 37번 실패한 케이스라 이 PR 의 실패가 아닙니다.
