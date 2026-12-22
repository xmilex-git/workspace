# PR #6038 코드 리뷰 보고서

**PR:** [CUBRID/cubrid-testcases-private-ex#6038](https://github.com/CUBRID/cubrid-testcases-private-ex/pull/6038)
**제목:** [CBRD-27604] Extend the shell testcase and add a shell_perf testcase for trace statistics counted only in the traced session and the counts of parallel workers (CBRD-27599)
**작성자:** ssihil
**HEAD SHA:** `c34f6c6903b6b4cdd603010da580f5607168fef8` (TC 전용 PR)
**JIRA:** CBRD-27604 (Improve, Test) / 연관: CBRD-27599 (Correct Error, Test, 같은 엔진 PR #8145로 수정)
**TC PR:** 이 PR 자신 (shell 확장 1개, shell_perf 신규 1개)
**리뷰 일시:** 2026-12-22
**리뷰 결정:** Approve (Non-blocking 코멘트 포함)

> **TL;DR** (Non-blocking): shell TC는 최신 develop debug, release에서 31 OK이고, 수정 전 11.5.0.2677에서는 PR 표와 같은 19개 케이스가 NOK입니다. Case 29의 상한 1.25가 실제 분포의 끝(1.245배)과 거의 붙어 있고, shell_perf 설명과 계산식이 다르며, PR 제목이 오늘 머지된 룰과 다릅니다. 셋 다 머지를 막지 않습니다.

## Summary

- **변경 요약**: `shell/_40_guava/cbrd_27604`의 판정을 9개에서 31개로 늘리고, 실행 시간을 보는 `shell_perf/_40_guava/cbrd_27604`(판정 12개)를 새로 만든다.
- **주요 이슈**: Case 29 상한의 여유 부족.
- **확인 필요 사항**: 없음

---

## Findings

### Non-blocking (should consider)

1. **Case 29의 상한 1.25가 실제 분포의 끝과 붙어 있다** (`shell/_40_guava/cbrd_27604/cases/cbrd_27604.sh:841`, 주석 `:817-819`)
   - ANALYTIC 줄의 `page`는 읽은 temp page와, 쓸 때 버퍼에 없던 temp page를 센다(`pgbuf_copy_temp_page_to_area_and_discard`, `pgbuf_claim_bcb_for_fix`). 앞 질의가 남긴 page가 버퍼에 있으면 쓰기를 세지 않으므로 직렬 값도 실행마다 6059~8288로 움직인다.
   - develop `b702ce4075` release에서 Case 29 블록을 그대로 70회(140쌍) 돌리면 0.70~1.22배, 같은 두 질의만 번갈아 돌린 39쌍에서는 0.74~1.245배(8855/7113)였다. debug 16쌍은 0.79~1.15배다. 주석의 "0.79 .. 1.14"보다 넓다.
   - 벗어난 쌍은 195쌍 중 0쌍이라 지금 NOK가 나는 것은 아니다. 두 쌍이 모두 들어야 OK이므로 상한에 닿으면 정상 빌드가 NOK가 된다.
   - 상한을 1.5로 넓혀도 수정 전 빌드는 계속 NOK다: 2677의 두 번째 쌍이 0.52, 0.47배(PR 본문 0.42~0.47배)로 하한 0.6에서 걸린다.
2. **shell_perf 설명과 계산식이 다르다** (`shell_perf/_40_guava/cbrd_27604/cases/cbrd_27604.sh:14`, `:154-159`)
   - 설명 블록은 "the TC compares the medians of the times"라고 하고 PR 본문도 "중앙값 비율"이라고 하는데, `ratio()`는 쌍마다 비율을 낸 뒤 그 비율의 중앙값을 낸다. 설명대로 손으로 다시 계산한 사람은 결과 줄과 다른 값을 얻는다. 판정에는 영향이 없다.
3. **PR 제목이 오늘 머지된 제목 룰과 다르다** (`shell/AGENTS.md` "The PR", #5842)
   - 룰은 커밋을 시작하는 단어(Add, Stabilize, Revise, Extend, Refactor, Fix)를 그 순서로 한 번씩 쓰고, TC가 둘 이상이면 `testcases`라고 쓰라고 한다. squash merge가 이 제목을 develop 커밋 제목으로 남긴다.
   - 첫 커밋은 룰북에 맞춘 정리라 엔진 변경 때문에 고치는 Revise가 아니라 Refactor에 해당한다. 맞는 제목은 `Add, extend and refactor testcases for ...`이다.

## 문제 판정

TC만 바꾸는 PR이라 엔진 PR #8145의 판정을 따른다: **실제 문제**. 수정 전 11.5.0.2677 release에서 두 이슈의 증상이 모두 나온다(아래 Runtime Verification).

## develop 대비 달라지는 것

없음 (엔진 코드 변경 없음). 기존 판정 9개는 조건이 그대로이고 8, 9번이 30, 31번으로 옮겨졌다.

## TC PRs

기준: 두 이슈의 Specification Changes, Acceptance Criteria, Expected Result와 두 `test.md`의 시나리오가 이 PR이나 기존 TC에서 확인되는가.

| 시나리오 | 근거 | 판정 |
|---|---|---|
| 27604 Spec: trace가 서버 전체 통계를 켜지 않음 (T4, T5, 대조 T6) | shell 4, 5, 6, 9 | 충족 |
| 27604 Spec: 실행 중 시작한 `statdump -i` 집계 | shell 20, 21 | 충족 |
| 27604 Spec: trace만으로 세션 통계가 켜지지 않음 | shell 10 (대조 포함) | 충족 |
| 27604 Spec: 연달아 trace한 HASHJOIN, UNION 줄 (T1~T3) | shell 1, 2, 3, 8 | 충족 |
| 27604 Spec: SP 콜백 fetch 제외 / trace할 질의 없는 SHOW TRACE | 기존 `cbrd_25619` / sql `cbrd_27200` | 충족 |
| 27604 Spec: TSC 시계, A/C 3 경과 시간 | shell_perf 8 | 충족 |
| 27604 A/C 1: trace 비용 (TPC-H 1.058) | shell_perf 2~5, TPC-H는 TPC-H 테스트로 뺀 이유가 본문에 있음 | 충족 |
| 27604 A/C 2: trace 없는 실행이 느려지지 않음 | shell_perf 9~12 (20% 초과만), 한계를 본문에 적음 | 충족 |
| 27604 A/C 3: fetch, ioread, rows, readrows | shell 7, 15~17, 24~26, 기존 `cbrd_28887`, `cbrd_27201` | 충족 |
| 엔진: 접속 종료 때 tran 통계 정리 | shell 11 | 충족 |
| 27599 재현 1~5 (T1~T5, T8) | shell 16, 17, 25, 22, 23, 26, 19 | 충족 |
| 27599: 정렬 워커 fetch, 분석 함수 page, 병렬 hash 집계 | shell 28, 29, 24 | 충족 |
| 27599 T6, T7, T9 | shell 27, 12~14, 30, 31 | 충족 |

- 배치: CBRD-27599는 Correct Error지만 같은 엔진 커밋과 데이터를 쓰는 기존 TC를 확장했고, JIRA 코멘트(12-22)도 CBRD-27604에서 함께 검증한다고 적혀 있다. 받아들인다.
- `test.md`(27604)는 `@collect_exec_stats` 없이 본 SHOW EXEC STATISTICS를 판정에 쓰지 말라고 한다. 앞 trace의 표시가 스레드에 남는다는 이유인데, 머지된 엔진은 질의 끝에서 표시를 지운다(`xqmgr_execute_query`의 `thread_trace_off`). Case 11은 이 우려에 걸리지 않고, 수정 뒤 모든 실행에서 0이었다.
- shell_perf 기준: 실행 시간은 shell_perf에 둔다는 문장(`test-perspectives.md`)과 맞는다. 기준값 방식은 기존 `cbrd_26722`와 같다.
- 판정: 충족.

## TLA+ Verification

해당 없음: diff가 TC 스크립트 두 개뿐이고 엔진 코드를 바꾸지 않는다.

## Runtime Verification

shell TC는 모두 `just ctp shell` 컨테이너에서 돌렸다. 그동안 호스트 load average는 62~267이었다.

| 빌드 | 대상 | 결과 |
|---|---|---|
| develop `b702ce4075` debug, release (gha-ci tarball) | PR head 그대로 | 각 31 OK (43초, 28초) |
| 같은 두 빌드 | 비교 값을 기록하는 사본 2회씩 | 각 31 OK |
| 11.5.0.2677-4b7108f release (수정 없음) | 옛 trace 형식에 맞춘 사본 2회 | 두 번 모두 19 NOK, 12 OK. NOK는 2~5, 8~11, 16~19, 22~26, 28, 29로 PR 표와 같다 |
| develop release | Case 29 블록 70회 | 70회 모두 OK, 0.70~1.22배 |

- 값의 여유: Case 12~14는 세션 통계와 statdump 증가가 develop에서 모두 같은 수(예: 4094/4094)였고, 9는 증가 0, 11은 0이었다.
- VM daily: 기존 TC는 최근 8회(12-16~12-19, 장비 8대) 모두 OK다. Case 1이 워커 2개 이상을 요구하므로 그 장비들에서 병렬로 돈다.

shell_perf TC는 PR head 그대로 이 호스트에서 한 빌드씩 차례로 돌렸다. 성능 서버 두 대는 13:20까지 접속되지 않았다. 호스트에 다른 작업이 있어(load average는 표에 적음) 시간 수치만으로 결론 내리지 않고, 판정이 끝까지 도는지와 한 빌드 안의 비율 방향만 본다.

| 빌드 | load average (전 -> 후) | 결과 |
|---|---|---|
| develop `b702ce4075` release | 65 -> 70 | Case 1~8 OK (Case 2~7 비율 1.06, 1.06, 0.92, 1.14, 1.08, 1.01), 9~12 NOK |
| 11.5.0.2677-4b7108f release | 70 -> 209 | Case 2, 3, 4, 6 NOK (1.60, 1.44, 1.27, 1.46), 5와 7은 OK (1.06, 1.13), 10~12 NOK |
| develop `b702ce4075` debug | 209 -> 185 | 2 OK (Case 1, trace 시간 판정) |

- 9~12의 NOK는 shell_perf 장비에서 잰 기준값을 다른 장비에서 비교한 결과라 결함이 아니다. 설명 블록도 장비가 바뀌면 다시 재라고 한다.
- 수정 전 빌드가 5와 7에서 OK일 수 있다는 것은 PR 본문에 적혀 있다. 같은 조건을 2와 6이 가른다.
- 기준값과 한도의 근거는 작성자가 shell_perf 장비에서 잰 값(PR 본문)이다. 그 장비에서는 다시 재지 않았다.
