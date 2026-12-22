# PR #5870 코드 리뷰 보고서 (r3, 증분)

**PR:** [CUBRID/cubrid-testcases-private-ex#5870](https://github.com/CUBRID/cubrid-testcases-private-ex/pull/5870)
**제목:** [CBRD-27486] Extend testcase for lock waits after a parallel query and for the engine's temporary waits
**작성자:** ssihil
**HEAD SHA:** `336c1d013fb7` (r2와 같음, 새 커밋 없음)
**JIRA:** CBRD-27486 / 연관: CBRD-27183
**계기:** ssihil 재요청(2026-12-22 02:05Z)과 :450 스레드 답글 5010664084
**리뷰 일시:** 2026-12-22
**리뷰 결정:** APPROVE 6451936103, :450 스레드 답글 5010750150. r1의 Request changes 철회. 리뷰 세션 판단(P41)

> **TL;DR** (Non-blocking): 사용자가 12-21에 gdb 전면 금지를 풀었고 #5842도 12-22 머지됐다. case 7-12는 새 규칙(fault injection 우선, gdb 안에서 함수 호출 없음, gdb 실패 시 NOK)에 맞는다. develop `8852ab245`에서 optdebug 12/12, release 11/11 OK다.

## Summary

- **변경 요약**: r2 이후 코드 변경 없음. 판정 규칙만 바뀌었다.
- **주요 이슈**: 없음. r1 Finding 1 철회.
- **확인 필요 사항**: 없음

---

## Findings

없음

case 7-12 재판정 (develop `8852ab245` 소스):

| case | 구간 | fault injection이 닿는가 | gdb 판정 |
|---|---|---|---|
| 7 | `log_rollback` | debug에서 닿는다. undo의 `file_destroy` 안 `FI_TEST_FILE_MANAGER_DESTROY_HOLD`(200001)로 멈춘다 (실행 확인) | 허용 |
| 8 | `heap_does_exist` | 구간 안에 코드 없음 | 허용 |
| 9 | `L1_fix` | 없음. `pgbuf_ordered_fix` 한 번이고 no-wait라 막혀 서지도 않는다 | 허용 |
| 10 | `btree_set_error` | 없음. `heap_get_class_name` 한 번, no-wait | 허용 |
| 11 | `disk_stab_cursor_fix` | 없음. `FI_TEST_DISK_MANAGER_VOLHEADER_HOLD`(100002)는 이 구간 앞, 볼륨 헤더에서 멈춘다 | 허용 |
| 12 | `disk_is_page_sector_reserved_uncached` (debug 전용) | 코드로는 닿을 수 있다. 다른 세션이 100002로 임시 볼륨 헤더를 쥐면 구간 안 `disk_get_volheader`가 기다린다 (돌리지 않음) | 허용 |

- case 7, 12를 gdb로 두는 이유: 이 케이스는 트랜잭션의 `wait_msecs`와 스레드의 `wait_msecs_override`를 함께 비교한다. fault injection으로 멈추고 `SHOW TRANSACTION TABLES`를 보면 앞의 값만 나온다. 함수가 임시 대기를 걸지 않게 되는 회귀는 놓친다. case 7은 release에서도 수정 전후를 갈라야 하는데 release에는 fault injection이 없다. 그래서 fault injection은 #5842 74행의 "same state"를 만들지 못한다.
- r1에서 "이 구간을 드러내는 fault injection 코드가 없다"고 쓴 것은 case 7에서 틀렸다. 답글에서 정정했다.
- 함수 호출 없음: gdb 명령은 breakpoint, `run`, `parse_and_eval` 2건, `read_var` 1건이다. 읽는 값은 `LOG_TDES **`, `int`, `entry *`로 따라가는 메모리라 호출이 없다. 실행으로도 확인했다(아래 nocall, callctl).

## develop 대비 달라지는 것

없음 -- TC 파일 하나만 바뀌고 엔진 diff가 없다.

## TC PRs

| 시나리오 | 근거 | 판정 |
|---|---|---|
| T1-T3, Repro, Actual Result, (3), (4) | case 1-6 | 충족 (r1과 같음) |
| (1) release 수정 전 실패, (2) -2 구간 단독 검출 | case 7-11 (gdb), 수정 전 2627 결과는 작성자 표 재사용 | 충족 |

- 판정: Approve

## TLA+ Verification

해당 없음 -- TC 셸 스크립트 하나이고 엔진 diff가 없다 (P39).

## Runtime Verification

develop `8852ab245` CI tarball. libcubrid sha256: optdebug `dbea6bb3c302`, release `deeafb99c69f`. 이미지 `cubridci@sha256:16034cb1`, `parallelism=4`.

| 실행 | 빌드 | 결과 |
|---|---|---|
| PR head (`pull/5870/head` `336c1d013fb7`) | optdebug | 12/12 OK, core 0, 50s |
| PR head | release | 11/11 OK, core 0, 45s |
| nocall: `gdb.events.inferior_call` 감지 추가 | optdebug, release | 12/12, 11/11 OK (호출 0) |
| callctl: 위에 `getpid ()` 호출 추가 (대조) | release | case 7-11 NOK (감지됨) |
| nogdb: gdb 확인 실패 | release | case 7-11 NOK, 정리까지 끝남 |
| nohit: 없는 함수에 breakpoint | release | case 7-11 NOK |
| fiserial: 200001, `create table` 뒤 ROLLBACK | optdebug | 다른 세션에서 `Wait_msecs` 10000, `UNACTIVE_ABORTED` |

- fiserial의 첫 시도(700010, `alter serial` ROLLBACK)는 멈추지 않아 200001로 바꿨다.
- 결과 사본: `r3-evidence/` (CTP 실행 디렉터리는 정리함).
- 돌리지 않은 것: 수정 전 빌드 2627(작성자 표 재사용), gha-ci 파드, VM daily.

## Existing Comments

| 코멘트 | 상태 |
|---|---|
| xmilex-git 4942401754 (:450, r1 gdb) | 답글 5010750150으로 요청 철회 |
| soheejung-cs 4942539906 (:202) | `336c1d013`에서 반영됨. 재리뷰 대기 |
