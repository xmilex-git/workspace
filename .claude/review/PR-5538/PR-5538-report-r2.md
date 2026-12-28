# PR #5538 코드 리뷰 보고서 (2라운드)

**PR:** [CUBRID/cubrid-testcases-private-ex#5538](https://github.com/CUBRID/cubrid-testcases-private-ex/pull/5538)
**제목:** [CBRD-27299] Extend shell testcase for PARALLEL_ENABLE functions: killtran, two sessions, crash shapes and client-server unload
**작성자:** ssihil
**HEAD SHA:** `9108cd2f76` (1라운드 `6f54ee91b2`; 증분은 cancel.sh +73 -9, func_stats.sh +16 -24)
**JIRA:** CBRD-27299 / 엔진 PR CUBRID/cubrid#7788 (머지됨, `3339858ec`)
**TC PR:** 이 PR (shell) / CUBRID/cubrid-testcases#4803 (sql, head `bbd832a555` 1라운드 그대로, 내 Approve 6218557787 유지)
**리뷰 일시:** 2026-12-08
**리뷰 결정:** #5538 Approve (6233014362, 2026-12-08, 오케스트레이터 확인), #4803 새 게시 없음

> **TL;DR** (Non-blocking): 1라운드의 세 지적(func_stats `min` 판정, cancel Case 8 이 kill 뒤 호출을 보지 않음, test.md T13 취소 누락)이 모두 반영됐다. 최신 develop 14f848cdf4 optdebug 에서 4개 TC 의 38개 판정이 모두 OK, core 0 이고 새 지적은 없다.

## Summary

- **변경 요약**: func_stats `verdict()` 의 `min` 모드 삭제와 Case 2/5 정확값(536, 66073). cancel 은 Case 7 에 60초 안 종료 판정, Case 8 에 kill 시점 B 결과 수 < 10 판정, 새 Case 10(T13 꼴 파생 테이블 질의의 killtran 과 뒤 호출)을 더함
- **주요 이슈**: 없음
- **확인 필요 사항**: 없음

---

## Findings

없음

## JIRA -> Engine PR

TC 전용 PR. 엔진 PR #7788 은 머지됐고 이 라운드의 판정 대상이 아니다.

## TC PRs

시나리오는 test.md 의 T 행과 1라운드 지적이다. 이번 증분이 건드린 행만 다시 판정하고, 나머지는 1라운드 판정(전부 통과)을 그대로 둔다.

| 시나리오 | 근거 | 판정 |
|---|---|---|
| func_stats 호출 수 정확값 (1라운드 Blocking 4823196916) | Case 2 `verdict ... 536`, Case 5 `verdict ... 66073`, `min` 모드와 "one call more" 문장 삭제 | 통과 |
| T7 killtran 후 A 종료 | cancel Case 7: tranlist 확인 후 kill, 60초 안 종료(`a_ended`), abort 메시지, 결과 행 0 | 통과 |
| T8 2세션 격리, kill 뒤 B 호출 (1라운드 Non-blocking 4823196927) | cancel Case 8: `b_sums_at_kill < 10` 추가. B 는 csql 10회를 따로 띄우므로 프로세스 종료 때 출력이 비워져 센 수가 실제 완료 수와 같다 | 통과 |
| T13 취소 후 서버 생존, 후속 SP 정상 (1라운드 본문) | cancel Case 10 (C kill, `pf_slow_nd(5)` 5, `pf_pure(41)` 42, 병렬 합계) + Case 11 (pid 불변, core 0) | 통과 |
| T13 질의 모양 (SP 보유 블록 inline, 형제 병렬) | #4803 `cbrd_27299_subquery.sql` (1라운드 확인), Case 10 양성 대조(`gather: row by row` 1줄, 형제 workers >= 2 1줄) | 통과 |
| T6, unload `-C`, java_limits | 증분 diff 가 건드리지 않음, 1라운드 판정 | 통과 |

- shell TC 라 답지 파일과 헤더 `;` 규칙은 해당 없음. abort 경로(`abort_test`)는 `exit 1`, 새 `c_pid` 는 `do_cleanup` 에서 정리된다.
- PR 본문의 검사 수(38), Case 10 행, 3266 release/debug 38/38 주장은 아래 실행과 맞는다.
- #4803 은 head 가 그대로라 새 게시가 없다. 그 PR 의 내 Non-blocking 4823197302(PROBE 문구)와 bagus-kim 의 4823630334 는 답이 없지만 승인을 막지 않는다.
- 판정: #5538 Approve.

## TLA+ Verification

해당 없음: TC 전용 PR 이라 엔진 diff 가 없다(바뀐 파일은 `shell/_40_guava/cbrd_27299` 의 .sh 4개).

## Runtime Verification

- 빌드: develop `14f848cdf4` optdebug CI tarball (gha-ci run 47954425811, `11.5.0.3272-14f848c`), `libcubrid.so` sha256 `f3117c15...a9e5020c`.
- 테스트케이스: `refs/pull/5538/head` = `9108cd2f7611`.
- `just ctp shell _40_guava/cbrd_27299` (run `shell-20261208T015230Z-1933809`): 4/4 TC, 38/38 판정 OK (cancel 11, func_stats 8, java_limits 12, unload 7), core 0. TC 시간 87/26/23/17 s.
  - func_stats `r=` (병렬 calls, 직렬 calls, workers): Case 2 `536 536 4`, Case 3 `65536 65536 4`, Case 4 `50000 50000 4`, Case 5 `66073 66073 4`, Case 6 `131072 131072 4`.
  - cancel: `b_sums_at_kill=2` (10개 중), `a_ended=yes`, `t13_row_by_row=1`, `t13_sibling=1`, `c_ended=yes`, `c_rows=0`, `after_c=3`.
- 리뷰용 사본 `_99_review_adhoc/t13kill` (run `shell-20261208T015409Z-1940405`, 같은 빌드): Case 10 의 C 시작 -> kill 을 5회 기록했다. kill 은 시작 74~438 ms 뒤, 그때 tranlist 의 C 행은 Query time 0.00(2회) / 0.20(3회), SQL Text `*** empty ***` 였다. C 는 5회 모두 killtran 뒤 3305~4757 ms 동안 더 돌다가 abort 메시지로 끝났다. kill 뒤에도 몇 초 돈 것은 kill 이 문장 실행 중에 닿았다는 간접 근거다. Case 10 의 판정 자체는 csql 생존만 보지만, kill 이 문장 시작 전에 닿은 실행은 없어 지적하지 않는다(P15).
- 작성자 근거: `11.5.0.3266-d4aef36` release/debug 38/38 (PR 본문), soheejung-cs 의 develop `7b1239e7b` debug cancel 11/11, func_stats 8/8 (리뷰 본문).
