# PR #5262 코드 리뷰 보고서

**PR:** [CUBRID/cubrid-testcases#5262](https://github.com/CUBRID/cubrid-testcases/pull/5262)
**제목:** [CBRD-27674] Extend testcase for aggregates over a LEFT OUTER JOIN, in a subquery and over a temp list outer with a JSON_TABLE or collection inner under parallel scan
**작성자:** ssihil
**HEAD SHA:** `0cf47bb1b6fa4ddb30191eebdcac86afd9b9d4b3` (base testcases develop `2b41428ea`, 그 사이 develop 커밋 0개)
**JIRA:** CBRD-27674 (Correct Error, Resolved, 담당 Il Han Song) / 연관: CBRD-26522, CBRD-27759 (ON 절에서만 읽는 형태의 컴파일 중단, `7e81221d3`, 2026-10-27)
**TC PR:** 이 PR 자체가 TC PR (엔진 PR CUBRID/cubrid#8252 는 2026-10-27 `d6ca98121` 로 머지, 기존 TC 는 cubrid-testcases#3855) / private-ex 변경 없음
**리뷰 일시:** 2026-12-21
**리뷰 결정:** testcases#5262 Approve 6437019224 at `0cf47bb1b` (Non-blocking 인라인 1건, 본문 NIT 1건)

> **TL;DR** (Non-blocking): 새 Case 9~11 은 develop `a06e9f5af5` 의 debug/release sql, debug sql_by_cci, release ha_repl 에서 통과한다. 수정 한 줄을 뺀 develop 빌드에서는 새 병렬 질의 10개가 모두 -588 이다. 막는 항목은 없다. Case 11 의 임시 리스트가 병렬 문턱을 넘는 여유가 2배가 안 되는 점 하나를 제안으로 남긴다.

## Summary

- **변경 요약**: `cbrd_27674.sql` 에 Case 9 (LEFT OUTER JOIN), Case 10 (파생 테이블, WHERE 서브쿼리, INSERT ... SELECT), Case 11 (임시 리스트 바깥) 을 더하고, 헤더의 `?` 를 빼고, ha_repl diff 파일에 hunk 5개를 더한다.
- **주요 이슈**: Case 11 임시 리스트 크기의 여유 (Non-blocking)
- **확인 필요 사항**: 없음

---

## Findings

### Non-blocking (should consider)

1. `sql/_13_issues/_26_2h/cases/cbrd_27674.sql:157-158` - Case 11 의 리스트 스캔은 임시 리스트가 test_mode 문턱(`parallel_scan_page_threshold` 32페이지)을 넘어야 병렬로 간다. 그런데 20000행 리스트의 여유가 2배가 안 된다. develop `a06e9f5af5` debug 에서 같은 파생 테이블에 `id > 10000` 을 걸어 행을 절반으로 줄이면, `(id, j)` 와 `(id, st)` 리스트 모두 힙 안쪽인데도 parallel workers 줄이 사라진다 (adhoc M2, M5). 주석에는 페이지 수가 없다. writing rule 은 문턱을 넘겨야 하는 데이터에 행 수, 페이지 수, 문턱을 적으라고 한다. 또 SET 질의가 읽는 `(id, st)` 리스트는 답지에 대조가 없다 (힙 대조는 `(id, j)` 를 읽는다). 그래서 리스트 형식이 바뀌어 문턱 아래로 내려가면 두 가지가 생긴다. 힙 대조는 이 이슈와 무관하게 NOK 가 된다. SET 질의는 수정이 빠져도 직렬로 통과한다. 제안: 세 질의가 모두 `select /*+ no_merge */ id, j, st, pad from t_outer where id > 0 order by id` 를 읽게 한다. develop debug/release 에서 JSON_TABLE, SET 안쪽은 직렬로 짝과 같은 값(40001, 666733335)을 낸다. 힙 안쪽은 1/3 행(`id > 13333`)에서도 `gather: buildvalue` 다. 수정 한 줄을 뺀 mutant 에서는 JSON_TABLE, SET 질의가 -588 이다 (adhoc F1~F4).
2. 커밋 `0cf47bb1b` - 메시지가 `Extend testcase for` 로 시작한다. `sql/AGENTS.md` "The PR" 는 기존 TC 를 바꾸는 커밋을 `Revise testcase for` 로 시작하도록 정한다. NIT.

## develop 대비 달라지는 것

없음. 엔진 코드를 바꾸지 않는다. 기존 답지 줄은 그대로다 (`git diff --numstat` 348 추가, 0 삭제; 위쪽 `0` 한 줄은 `create table t_sink` 결과).

## TC PRs

기준: JIRA 에 test.md 와 첨부가 없어, 시나리오는 JIRA Repro/Additional Information 과 PR #3855 가 "넣지 않은 것"으로 남긴 형태 중 이 PR 이 채운 것에서 가져온다. 작성자가 이번에도 넣지 않은 형태(인덱스 스캔 바깥 등 5항목)는 판정 대상이 아니다 (P56).

| 시나리오 | 근거 | 판정 |
|---|---|---|
| JIRA Repro: JSON_TABLE, SET 안쪽 COUNT(*) | 기존 Case 1, 2 (dev PASS, mutant -588) | 충족 (기존) |
| LEFT OUTER JOIN 안쪽: select 목록, ON 범위, ON 등호 (CBRD-27759 형태) | Case 9 질의 5개. dev PASS, mutant 5개 모두 -588 / `gather: buildvalue` | 충족 |
| 서브쿼리 블록과 DML 의 같은 집계 | Case 10 질의 3개. dev PASS, mutant 3개 -588, `t_sink` 에 serial 행만 남음 | 충족 |
| 임시 리스트 바깥: JSON_TABLE, SET 안쪽 직렬, 힙 안쪽 buildvalue | Case 11. dev PASS, mutant JSON/SET -588, 힙 대조는 양쪽 buildvalue | 충족 (Finding 1 은 여유 문제) |
| ha_repl diff 파일 | dev release ha_repl `[OK]`, `.diff_1.temp` hunk 15개, 머리 줄을 지운 내용 차이 0줄 | 충족 |

TC 파일 검토:
- 헤더 블록에 `;` 로 끝나는 줄, `'`, `?`, `--` 가 없다 (commit 1 이 `?` 를 뺐다). Case 1~11 번호가 이어지고 Coverage 행 수와 같다. `set trace on/off` 가 2/2 이고 마지막은 off, `t_sink` 는 앞뒤 drop 에 들어 있다. 파일은 ASCII, LF.
- Case 9 등호 질의 2개는 수정 전 시점에서 CBRD-27759 로 컴파일이 죽어 판별이 안 되지만, mutant 에서 -588 이라 이 분기를 지난다.
- PR 본문의 제외 사유(record info 힌트는 FROM 이 하나일 때만, method 는 `CANNOT_RUN_IN_WORKER`, `TARGET_HASH_PROBE` 는 `worker_opens ()` 참 쪽)는 develop 코드와 맞다.
- sql_by_cci 가 `.answer` 와 같아 `.answer_cci` 는 필요 없다.
- 판정: 충족. Approve.

## TLA+ Verification

해당 없음. 이 PR 은 sql TC 파일과 ha_repl diff 파일만 바꾸고 엔진 diff 가 없다.

## Runtime Verification

| 실행 | 빌드 | TC ref | 결과 |
|---|---|---|---|
| `just ctp sql .../cbrd_27674.sql` | develop `a06e9f5af5` CI optdebug (libcubrid ce4843e7...) | pull/5262/head `0cf47bb1b6fa` | PASS 1/1, core 0 |
| 같은 실행 | develop `a06e9f5af5` CI release (ed893121...) | 같음 | PASS 1/1, core 0 |
| `just ctp sql_by_cci` 같은 파일 | develop `a06e9f5af5` CI optdebug | 같음 | OK 1/1 |
| `just ctp ha_repl` 같은 파일 | develop `a06e9f5af5` CI release | 같음 | `[OK]`, diff hunk 15개 = PR 파일 |
| `just ctp sql` 같은 파일 (fail-before) | mutant: `a06e9f5af5` 에서 `sibling_check` 의 `set_flag (result, CANNOT_BUILDVALUE_OPT)` 한 줄만 뺀 로컬 release (2ea51bc2..., factory conf) | 같음 | NOK: 병렬 질의 22개 모두 -588 (`gather: buildvalue`), 직렬 짝, Case 8, Case 11 힙 대조는 답지와 같음 |
| adhoc `rv_margin` (리스트 크기 M1~M8, 힙 안쪽) | develop `a06e9f5af5` CI optdebug | adhoc tree | 20000행 `(id,j)`, `(id,st)` buildvalue / 10000행, 6667행 직렬 / `(id)` 20000행 직렬 / `where id > 0` 없이도 같은 계획 |
| adhoc `rv_fix` (제안 수정 F1~F4) | develop optdebug, develop release, mutant release | adhoc tree | dev 두 빌드: F1, F2 직렬, 짝과 같은 값, F3, F4 buildvalue (두 빌드 차이 0줄) / mutant: F1, F2 -588, F3, F4 buildvalue |

수정 전 빌드(`d6ca98121^` = `9ad3cb7a12`)는 gha-ci 아카이브에 없다 (아카이브는 2026-11-20 부터). 그래서 fail-before 는 최신 develop 에서 수정 한 줄만 되돌린 mutant 로 보였다. mutant 는 release 라 assert 는 돌지 않았고, -588 은 `px_scan_task.cpp` 의 `assert_release_error` 다. `_13_issues/_26_2h` 디렉토리 전체 실행은 하지 않았다 (작성자가 3586 에서 돌렸고, 이 파일은 자기 테이블만 만들고 지운다). 증거: `.claude/review/PR-5262/evidence/` (`*.result`, adhoc `.sql`, `mutant.diff`).
