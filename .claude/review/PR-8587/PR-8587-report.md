# PR #8587 코드 리뷰 보고서

**PR:** [CUBRID/cubrid#8587](https://github.com/CUBRID/cubrid/pull/8587)
**제목:** [CBRD-28163] Clear waiter_exists when a page latch waiter that gave up leaves no blocked reader or writer
**작성자:** soheejung-cs
**HEAD SHA:** `76a68499e` (develop merge-base `cf9ef2888`)
**JIRA:** CBRD-28163 (Correct Error, Open) / 연관: CBRD-27084, CBRD-27739, CBRD-27591 (같은 함수의 다른 경로, 이 PR 이 닫는 결함 아님)
**TC PR:** CUBRID/cubrid-testcases#4276 (draft, 변경 없음) / cubrid-testcases-private-ex#4966 (`tc/pr-8587` `9aa3eede2`)
**리뷰 일시:** 2026-11-19
**리뷰 결정:** 엔진 PR #8587 Approve / TC private-ex #4966 Request changes (세션 C 를 `sum (v)` 로, suggestion) / #4276 리뷰 없음(빈 draft) — 게시 2026-11-19 review 5970898185, 5970898375

> **TL;DR** (Non-blocking): 엔진 변경에서 결함을 찾지 못했다. 대기를 포기한 스레드가 BCB mutex 아래에서 `waiter_exists` 를 맞추고, 타임아웃 갈래가 엔트리 락을 다시 잡는다. TC #4966 은 세션 C 의 `select count (*)` 가 지금 develop 에서 그 힙 페이지를 읽지 않아, merge-base release 에서도 OK 가 난다.

## Summary

- **변경 요약**: `pgbuf_timed_sleep_error_handling ()` 이 이른 return 셋을 `end:` 로 모아 막힌 reader·writer 가 없으면 `waiter_exists` 를 지우고, `pgbuf_timed_sleep ()` 의 타임아웃 갈래가 `thread_lock_entry ()` 로 엔트리 락을 다시 잡은 뒤 확인·포기한다.
- **주요 이슈**: 엔진 없음. TC 의 세션 C 가 결함을 가려내지 못함(TC PRs 절).
- **확인 필요 사항**: 없음

---

## Findings

없음

## JIRA -> Engine PR

기준: JIRA Acceptance Criteria 2개가 재현 조건에서 성립하고, PR 본문이 말하는 둘째 수정(타임아웃 갈래의 엔트리 락)이 구현되었는가. `design.md`·`test.md` 첨부는 없다.

| 항목 | PR 상태 | 판정 |
|---|---|---|
| AC1: B 를 돌린 뒤 세션 C 가 바로 끝남 | 리뷰 재현(CS, latch timeout 5 s): merge-base 는 `sum(v)`·`id = 21` 이 7.3초 뒤 `timed out waiting on READ`, head 는 0.05초에 결과 | 충족 |
| AC2: 타임아웃으로 빠진 뒤 대기열이 비면 `waiter_exists` false | trace r1·r2·r4 의 EH 이벤트 `wex=0`; TLA+ C1 | 충족 |
| PR 본문: 타임아웃 갈래의 엔트리 락 이중 해제와 grant 유실 | head 에서 TC 종료 때 core 0, merge-base debug 는 종료 때 core 1개; TLA+ C3·C4 | 충족 |

판정: 전 항목 충족. JIRA 본문 Implementation 은 TBD 이고 둘째 수정이 적혀 있지 않다(게시하지 않는 기록용).

## TC PRs

기준: JIRA 재현과 PR 본문 검증 목록의 시나리오가 TC 에 있고, 그 TC 가 merge-base 에서 NOK, head 에서 OK 인가.

| 시나리오 | 근거 | 판정 |
|---|---|---|
| A 가 READ 로 쥔 페이지에서 B 의 WRITE 대기 타임아웃 | #4966 세션 B (`grep -q ERROR`) | 충족 |
| 그 뒤 순수 읽기 C 가 막히지 않음 | #4966 세션 C `select count (*)`: merge-base(`cf9ef2888`) release OK, debug 도 판정은 OK(종료 때 core 로만 NOK) | 미충족 |
| 타임아웃 갈래의 종료 때 assert (debug) | merge-base debug 에서 core 1개, head 0개 | 충족(부수) |

파일 검토: `.sh` 1개, 답안 파일 없음(shell TC). 세션 C 의 `count (*)` 는 merge-base 에서 0.07초에 40 을 돌려준다. 힙 페이지를 읽는 `select sum (v) from t28163` 는 merge-base 에서 7.3초 뒤 `timed out waiting on READ`, head 에서 0.05초이므로 C 를 이 질의로 바꾸면 판정이 갈린다. PR 본문과 TC PR 본문의 "develop NOK(C 가 timed out waiting on READ)" 는 `bb71348d6` 기준이고 지금 base 에서는 맞지 않는다.
판정: TC 보강 필요(세션 C 질의 교체). #4276 은 변경 없음.

## TLA+ Verification

TLA+ 검증: 통과 — `.claude/review/PR-8587/tla/latch-waiter/`
- 속성: C1 safety(포기 처리 중인 스레드가 없으면 `waiter_exists` ⇔ 막힌 reader·writer, JIRA AC2) TLC 통과 / C2 safety(READ 로 잡힌 페이지의 READ 요청은 막힌 대기자 뒤에서만 기다림, JIRA AC1) TLC 통과 / C3 safety(넘겨받은 래치를 쥔 스레드가 타임아웃 오류로 돌아가지 않음, PR 본문) TLC 통과 / C4 safety(엔트리 락 해제·대기는 쥔 스레드만, PR 본문) TLC 통과. IndInv 귀납성: Apalache. TLAPS 요청 없음.
- 결함: PR 이 만든 것 없음. 선재 H0: 대기열 `[포기한 머리, flush 대기자, READ]` 또는 `[flush 대기자, 포기한 WRITE, READ]` 에서 READ 대기자가 holder 가 놓을 때까지 남는다. merge-base 에도 같고(`mutant-flush-stranded-merge-base`), PR 본문이 범위 밖으로 적었다.
- mutant: 8개 모두 위반 검출(merge-base 포기 처리 2, merge-base 타임아웃 갈래 2, 무조건 지움, 머리만 봄, 이른 return, H0 의 merge-base 재현). 살아남은 mutant 없음.
- 경계: 스레드 4(READ holder, WRITE 포기·재시도, READ 포기, flush 대기자), 요청 2회, 대기표 4; scale 은 포기하지 않는 READ 스레드 하나를 더해 깨우기 유실을 deadlock 으로 잡음(3,658,738 상태, deadlock 없음). 조건부 래치 거절과 promotion 은 모델 밖.
- trace validation: 수용 4건(타임아웃 뒤 무잠금 읽기, case 3 넘김, 해제 시 writer 넘김, killtran 인터럽트; 9~13 이벤트), 거부 3건. `76a68499e` + TLATRACE, optdebug, CS 모드. `try_again` 갈래는 run 으로 닿지 못함.
- 반례: 모델 오류 2건(포기 처리 도중의 일시 블록, 스레드별 고정 모드)을 고침. H0 는 선재.
- `RESULT: OK` (19 cfg, 2026-11-19)

## Runtime Verification

- CI (run 44261801115, head `76a68499e`, `tc/pr-8587` shell `9aa3eede2` / sql·medium `3b8234c53`): build debug·release, sql, medium, shell, sql_by_cci 통과. `cbrd_28163` 은 shard 43 debug 에서 46.6초 OK.
- TC #4966 (`just ctp shell _06_issues/_26_2h/cbrd_28163`, `PR=8587`): head optdebug(`libcubrid.so` `aa9bf965`) PASSED; merge-base optdebug(`41acec64`) 판정 OK 이지만 종료 때 core 1개로 FAILED; merge-base release(CI 타볼, `1c1bdf97`) PASSED.
- 리뷰 재현(CS, `page_latch_timeout_in_msecs=5000`, 40행 한 페이지, A `sleep (1)`): merge-base optdebug 는 B 래치 타임아웃 뒤 C `count(*)` 0.07초, `sum(v)` 7.32초 오류, `id = 21` 7.31초 오류. head optdebug 는 0.05초, 0.05초, 0.06초 모두 결과.
- trace 기록 run: 위 TLA+ 항목의 계측 빌드(`libcubrid.so` `d61973b7`).
