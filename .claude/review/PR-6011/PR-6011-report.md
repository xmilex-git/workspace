# PR #6011 코드 리뷰 보고서

**PR:** [CUBRID/cubrid-testcases-private-ex#6011](https://github.com/CUBRID/cubrid-testcases-private-ex/pull/6011)
**제목:** [CBRD-27593] Revise testcase for row locks of SELECT ... FOR UPDATE under parallel scans
**작성자:** ssihil
**HEAD SHA:** `e0e88dcf530eff2d36c387a07a3093c69c929445` (develop merge-base `9233e79b5a`, 커밋 1개, `shell/_06_issues/_26_2h/cbrd_27593/cases/cbrd_27593.sh` +16 -18)
**JIRA:** CBRD-27593 (Correct Error, Resolved, Fix Version guava) / 연관: CBRD-26722 (회귀 원인), CBRD-27687, CBRD-28070
**TC PR:** 이 PR 자체가 TC 단독 PR. 엔진 PR CUBRID/cubrid#8134 (develop `df95b2f29a`), 기존 TC PR CUBRID/cubrid-testcases-private-ex#4371, CUBRID/cubrid-testcases#3694 (둘 다 2026-10-21 머지)
**리뷰 일시:** 2026-12-21
**리뷰 결정:** `#6011` Approve 게시 (review `6436642859` @ `e0e88dcf5`, 본문에 NIT 1, 제안 1, inline 없음). 리뷰 세션 판단 (P41)

> **TL;DR** (Non-blocking): 질의, 데이터, 판정 11개는 그대로이고 대기, 오류 확인, 종료 코드, DB 크기만 shell 룰북에 맞춘다. develop `a06e9f5af5` debug와 release에서 11/11 OK이고, 세션 1 질의를 일부러 깨뜨린 사본에서는 새 대기가 1초 만에 끝나 case 2만 NOK다. 셋업의 `deletedb`에 `< /dev/null`이 빠진 NIT와, PR 본문의 "120초" 서술(실제 약 10초) 정정만 남는다.

## Summary

- **변경 요약**: `hold_and_update`의 `sleep 1` 루프 -> `wait_until 120 eval`, 세션 1 오류를 stdout `ERROR`가 아니라 stderr(`.err`)의 `^ERROR: `로 확인, 배경 PID 저장과 `wait ${s1_pid}`, `[ ]` 안 명령 치환 제거, abort 경로 `exit 1`, DB 20M/20M, 1행 뒤 빈 줄 삭제.
- **주요 이슈**: 없음.
- **확인 필요 사항**: 없음.

---

## Findings

### Non-blocking (should consider)

- `cbrd_27593.sh:162` 셋업의 `cubrid deletedb ${dbname} > /dev/null 2>&1`에 `< /dev/null`이 없다. PR은 같은 룰("Give `/dev/null` as stdin to each command that can ask for confirmation, such as `backupdb` and `deletedb`")을 `do_cleanup`(50행)에만 적용했다. `deletedb`는 입력을 읽지 않아(`util_sa.c` `deletedb ()`) 실행 결과는 같고, 룰북 정합성만 남는다. (NIT, diff hunk 밖이라 본문 코멘트)
- PR 본문 "예전 확인은 세션 1의 질의가 실패해도 오류를 보지 못하고 120초를 다 기다렸습니다"의 120초는 약 10초다. csql은 표준 입력으로 받은 문장에서 오류가 나도 다음 문장을 실행한다(`csql.c` 편집기 입력 루프). 음성 대조 사본에서 세션 1 stdout은 오류 뒤 `show trace`와 `select sleep(10)`의 `1 row selected.` 두 줄을 찍었고, 예전 조건 `grep -c "selected\." -ge 2`는 `sleep(10)`이 끝날 때 참이 된다. "오류를 보지 못한다"는 앞부분은 맞다(stdout `ERROR` 0줄, stderr에 `ERROR: In line 2, column 36 ...`).

## 문제 판정

- **실제 문제** (엔진 PR #8134의 판정을 따름; TC 단독 PR). 수정 전 develop `f6cac31231` (엔진 PR 머지 `df95b2f29a`의 부모) optdebug에서 head TC의 case 2-9가 "session 2 did not wait for session 1: 1 row affected."로 NOK다: 다른 트랜잭션의 UPDATE가 FOR UPDATE가 읽은 행을 기다리지 않는다.

## develop 대비 달라지는 것

TC 동작을 develop의 TC(`9233e79b5a`)와 head TC(`e0e88dcf5`)로 같은 빌드에서 비교했다.

| 형태 | develop TC | head TC | 필요한가 |
|---|---|---|---|
| 세션 1 질의 오류 시 세션 2까지의 대기 | stdout에서 `ERROR`를 찾지 못하고 `sleep(10)` 뒤 약 10초 (코드 + 음성 대조 stdout으로 판단) | stderr `^ERROR: `를 보고 1초 (`neg_waits.out` `idx waited=1`) | 필요: 룰북 "Check a refused operation by its expected error code or message, not by the word ERROR", 오류를 실제로 본다 |
| 정상 대기 | `sleep 1` 루프 120회 | `wait_until 120`, 1초 간격. 9개 check 모두 1-2초 | 룰북 "Wait for a state with `wait_until`" |
| DB 볼륨 | 256M / 128M | 20M / 20M. debug 실행 시간 112 s 대 112 s | 룰북 "Create the database at the smallest size" |
| abort 경로 종료 코드 | `exit 0` | `exit 1` (CTP는 종료 코드를 읽지 않음) | 룰북 "End an abort path ... exit 1" |
| 판정 | 11개 | 11개, 라벨 문자열 동일 (diff에 `write_ok`/`write_nok` 라벨 변경 0줄) | - |

## TC PRs

판정 기준: `test.md` T1-T10과 엔진 PR 검증 시나리오가 TC에 남아 있고, 바뀐 스크립트가 같은 판정을 내릴 것.

| 시나리오 | 근거 | 판정 |
|---|---|---|
| T4 병렬 유지 (case 1, case 2-10의 쌍둥이) | 질의 변경 0줄. develop debug/release case 1 OK, 쌍둥이 워커 판정 `"${w:-0}" -lt 2`로 같은 의미 | 충족 |
| T1, T2, 커버링 인덱스 (case 2-4) | develop debug/release OK, 수정 전 optdebug NOK | 충족 |
| NL 안쪽, temp list, 파티션 (case 5-9) | develop debug/release OK, 수정 전 optdebug NOK | 충족 |
| 상관 파생 테이블 (case 10) | develop debug/release OK (수정 전에도 OK인 지킴 케이스, PR 본문과 #4371 설명과 같음) | 충족 |
| core 없음 (case 11) | 세 실행 모두 OK, 컨테이너 cores 0 | 충족 |
| T3 직렬 대조, T5 잠긴 행 수 | `test.md`에 있고, PR 본문 "넣지 않은 것"이 이유를 적음 (#4371에서 정한 범위, 이 PR이 바꾸지 않음) | 충족 |
| T6-T10 겹치는 범위 | sql TC `sql/_13_issues/_26_2h/cases/cbrd_27593.sql` (이 PR이 바꾸지 않음) | 충족 |

- TC 파일 점검: `bash -n` 통과, DESCRIPTION 37줄 2행 시작, 따옴표 없는 heredoc 3곳은 본문이 `${query}`/`${update}`를 펼쳐야 해서 룰북 예외에 해당, 새 주석에 파일:라인 참조 없음, 셸 `sleep` 0개.
- **TC 판정**: 승인.

## TLA+ Verification

- **판정**: 해당 없음. 바뀐 파일은 셸 TC 스크립트 하나이고 엔진 diff가 없다.
- **RESULT:** N/A (TC-only PR)

## Runtime Verification

- **CI 재사용**: 최근 gha-ci 60개 run의 `shell/collect/failed.list`에 `cbrd_27593` 0건 (develop TC가 CI에서 안정적). 이 PR은 TC 단독이라 gha-ci를 돌리지 않음(P2).
- **새 실행** (모두 `just ctp shell _06_issues/_26_2h/cbrd_27593`, image `cubridci@sha256:16034cb1`, ctp `01c8d8f`):

| 빌드 | testcases | 결과 | 시간 | run |
|---|---|---|---|---|
| develop `a06e9f5af5` debug (optdebug, libcubrid `ce4843e7`) | `pull/6011/head` `e0e88dcf530e` | 11/11 OK | 112 s | `shell-20261221T073945Z-47149` |
| develop `a06e9f5af5` release (libcubrid `ed893121`) | `pull/6011/head` `e0e88dcf530e` | 11/11 OK | 103 s | `shell-20261221T073947Z-47448` |
| develop `a06e9f5af5` debug | develop `9233e79b5a3d` | 11/11 OK | 112 s | `shell-20261221T073954Z-47822` |
| develop `a06e9f5af5` debug | 음성 대조 `6b65f7f04673` (head + case 2 `for updat` 문법 오류, 대기 시간 기록, 미푸시) | case 2 NOK "the FOR UPDATE trace has no ...", 나머지 10개 OK. 대기 9회 1, 1, 1, 1, 1, 2, 1, 1, 1 s | 111 s | `shell-20261221T073955Z-48038` |
| 수정 전 `f6cac31231` optdebug (로컬 빌드 11.5.0.2710-f6cac31, libcubrid `42ed5d2e`, campaign conf, CTP가 parallelism=4 등 고정) | `pull/6011/head` `e0e88dcf530e` | case 2-9 NOK ("session 2 did not wait for session 1: 1 row affected."), case 1, 10, 11 OK | 122 s | `shell-20261221T075638Z-84123` |

- 증거 사본: `.claude/review/PR-6011/evidence/` (`*.result` 5개, `neg_waits.out`, `neg_idx_s1_log.out`, `neg_idx_s1_err.out`, 음성 대조 스크립트 `neg-control-cbrd_27593.sh`, `ctp-provenance.txt`). 음성 대조 커밋 `6b65f7f04`는 푸시하지 않았고 runner worktree를 지웠다.
