# PR #5870 코드 리뷰 보고서

**PR:** [CUBRID/cubrid-testcases-private-ex#5870](https://github.com/CUBRID/cubrid-testcases-private-ex/pull/5870)
**제목:** [CBRD-27486] Extend testcase for lock waits after a parallel query and for the engine's temporary waits
**작성자:** ssihil
**HEAD SHA:** `789c7068a0461089ff5ae5347dc607f4d7041fec` (develop merge-base `f7577c8dc`)
**JIRA:** CBRD-27486 (Correct Error, Test) / 연관: CBRD-27183 (같은 원인의 -2 경로, #8034로 함께 해결)
**TC PR:** 엔진 PR CUBRID/cubrid#8034 (merged `9699a883c`, 2026-10-06)의 후속 TC PR. 이 PR 자체가 private-ex TC PR이다.
**리뷰 일시:** 2026-12-16
**리뷰 결정:** TC PR #5870 Request changes (리뷰 세션 판단, P41) -- 게시 review 6366816944 @ `789c7068a`

> **TL;DR** (Blocking): case 7-12는 stand-alone csql을 gdb 아래에서 돌려 내부 값을 읽는다. QA shell 규칙(#5842, swi0110 승인)과 우리 TC 규칙(cubrid-tc-author P20)은 ptrace 도구를 금지하고 내부 상태는 fault injection으로만 보게 한다. case 1-6은 develop 3508 optdebug, release에서 모두 OK다.

## Summary

- **변경 요약**: 기존 case 1-3에 이슈 시나리오(case 4), 실제 lock 대기(case 5, 대조 6), 엔진 임시 대기 구간 6곳의 gdb 판독(case 7-12)을 더하고 writing-rules 위반 줄을 고침.
- **주요 이슈**: case 7-12의 gdb 사용 (ptrace 금지 규칙).
- **확인 필요 사항**: 없음

---

## Findings

### Blocking (must fix)

1. `cbrd_27486.sh:111`, `:449-457`, `:337-471` -- case 7-12가 gdb로 csql을 띄워 `log_Gl.trantable.all_tdes[...].wait_msecs`와 `wait_msecs_override`를 breakpoint에서 읽는다. ptrace 금지 규칙(#5842 writing-rules "Use no tool that attaches to a process through `ptrace`, such as `gdb` ...", cubrid-tc-author P20)에 걸린다. gdb나 gdb python이 없는 머신에서는 case 7-12가 NOK로 떨어진다(449-456행).
   ```bash
   timeout ${csql_timeout} gdb -batch -nx -ex 'set breakpoint pending on' \
       ... -x window_probe.py -ex run --args $CUBRID/bin/csql -u dba -S --no-auto-commit -i window.sql ${dbname} \
   ```
   develop의 fault injection 코드(`fault_injection.h`)에는 이 구간의 트랜잭션 대기 시간을 드러내는 코드가 없다(가까운 것은 cbrd_27198이 쓰는 `FI_TEST_DISK_MANAGER_VOLHEADER_HOLD`뿐). 그래서 case 7-12와 gdb python 확인(111행), `window_probe.py` 생성부를 빼고 DESCRIPTION과 본문의 해당 행을 고쳐야 한다.

## develop 대비 달라지는 것

없음 -- TC 파일 하나만 바뀌고 엔진 diff가 없다.

## TC PRs

시나리오 기준: JIRA `test.md` T1-T3 + 본문 Repro / Actual Result의 lock 대기 + HOIL KWON 확장 요청 ①-④.

| 시나리오 | 근거 | 판정 |
|---|---|---|
| T1 병렬 확인 | case 1 (4개 질의 trace `parallel workers >= 2`) | 충족 |
| T2 buildvalue 스캔 뒤 `Wait_msecs` | case 2 | 충족 |
| T3 mergeable list 스캔 뒤 `Wait_msecs` | case 3 | 충족 |
| Repro: 행마다 INSERT하는 함수 + 병렬 스캔 | case 4 (`INSERT ... SELECT`로 감쌈, CBRD-27579 뒤로 SELECT 안 INSERT 금지) | 충족 |
| Actual Result: 병렬 질의 뒤 lock timeout 무시 | case 5, 대조 case 6 | 충족 |
| ① release에서 수정 전 실패 | case 7-11 (gdb) | 미충족 -- Finding 1 |
| ② -2 구간 단독 검출 | case 9, 10 (gdb) | 미충족 -- Finding 1 |
| ③ parallelism=0 lock timeout 뒤 -1 | 작성자가 09-29 코멘트에서 정정, case 5가 병렬 뒤 오류로 확인 | 충족 |
| ④ Java SP | 본문 "넣지 않은 것"에 이유 | 충족 |

- answer: shell TC라 별도 answer 없음. DESCRIPTION 블록은 2행에서 시작하고 abort 경로는 `exit 1`로 끝난다.
- 본문 검증 표(3478 release 11/11, debug 12/12, 2627 release case 7-11 NOK, debug case 2-5, 7-12 NOK)는 아래 실행과 맞는다(빌드만 3478 -> 3508).
- 판정: Request changes (Finding 1). gdb 케이스를 빼면 case 1-6만으로 T1-T3, Repro, Actual Result 행은 모두 충족이다.

## TLA+ Verification

해당 없음 -- TC 파일 하나만 바뀌고 엔진 diff가 없다 (P39).

## Runtime Verification

| 빌드 | 종류 | TC ref | 결과 | 시간 |
|---|---|---|---|---|
| develop `075eb7beb` (11.5.0.3508), libcubrid sha256 `3d336a08...` | optdebug (CI debug 슬롯) | `refs/pull/5870/head` `789c7068a046` | 12/12 OK, core 0 | 51s |
| develop `075eb7beb` (11.5.0.3508), libcubrid sha256 `1c65342e...` | release | `refs/pull/5870/head` `789c7068a046` | 11/11 OK, core 0 | 47s |

- `just ctp shell _06_issues/_26_2h/cbrd_27486`, 이미지 `cubridci@sha256:16034cb1`, `parallelism=4`. 결과: `/home/cubrid/ctp-run-out/workspace/shell-20261216T074550Z-850501` (debug), `...T074556Z-851111` (release).
- 로컬 podman 컨테이너에서는 gdb가 동작했다. 금지는 VM daily와 이미지 gdb 8.2에 근거한 규칙이라 이 OK가 Finding 1을 풀지 않는다.
- 수정 전 빌드(2627) 실행은 작성자 본문 표를 재사용했다 (`builds/develop/d4385858.../debug` tarball 없음).
- gha-ci: 이 TC PR에 check 없음.

## Existing Comments

작성자 자기 리뷰(별도 Claude 세션) 6건은 d6495398d, 789c7068a에서 모두 반영되고 답글이 달려 있다. 미해결 없음.
