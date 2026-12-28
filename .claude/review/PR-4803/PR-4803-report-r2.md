# PR #4803 코드 리뷰 보고서 (2라운드)

**PR:** [CUBRID/cubrid-testcases#4803](https://github.com/CUBRID/cubrid-testcases/pull/4803)
**제목:** [CBRD-27299] Extend testcase for PARALLEL_ENABLE functions in parallel scans, subqueries and hash joins
**작성자:** ssihil
**HEAD SHA:** `b0fc5120e1` (1라운드 `bbd832a555`; 증분 커밋 1개 "reviews of xmilex-git,bagus-kim", hash_join.sql +5 -4, plcsql.sql +3 -2, 답지 변경 없음)
**JIRA:** CBRD-27299 / 엔진 PR CUBRID/cubrid#7788 (머지됨, `3339858ec`)
**TC PR:** 이 PR (sql) / CUBRID/cubrid-testcases-private-ex#5538 (shell, 2라운드 Approve 6233014362 로 끝남)
**리뷰 일시:** 2026-12-08
**리뷰 결정:** #4803 Approve 6233431831 (b0fc5120e1, 본문만, inline 없음, 2026-12-08, 오케스트레이터 확인)

> **TL;DR** (Non-blocking): 1라운드의 두 스레드(내 PROBE 문구 4823197302, bagus-kim 의 `r_sql` 거절 본문 4823630334)가 모두 반영됐다. 최신 develop c2e6cf9f2a optdebug 에서 `sql`, `sql_by_cci` 모두 6/6 이 답지와 같고 core 0 이며 새 지적은 없다.

## Summary

- **변경 요약**: hash_join 머리말의 PROBE 문장을 `HASH BUILD` 아래 줄과 `SCAN (hash_probe: ...)` 바로 위 구동 스캔의 `(parallel workers: ...)` 로 바꿈, Case 9 주석의 "keep PROBE parallel" 을 "keep the hash join parallel" 로 바꿈, plcsql Case 13 의 거절되는 `r_sql` 본문을 `return c + n + 10;` 으로 바꾸고 주석 두 줄 추가
- **주요 이슈**: 없음
- **확인 필요 사항**: 없음

---

## Findings

없음

## JIRA -> Engine PR

TC 전용 PR. 엔진 PR #7788 은 머지됐고 이 라운드의 판정 대상이 아니다.

## TC PRs

이번 증분이 건드린 행만 다시 판정하고, 나머지 시나리오는 1라운드 판정(전부 통과, Approve 6218557787)을 그대로 둔다.

| 시나리오 | 근거 | 판정 |
|---|---|---|
| hash_join 머리말이 지금 trace 를 설명 (1라운드 Non-blocking 4823197302) | 답지의 병렬 질의는 `HASH BUILD #?` 아래 줄 `(parallel workers: ?)` 와 `SCAN (hash_probe: #?)` 바로 위 `t_big` 스캔의 `(parallel workers: ?, ... gather: buildvalue)` 를 가짐. 직렬인 Case 5 는 둘 다 없음. 케이스와 답지에 `PROBE` 0건 | 통과 |
| Case 9 주석 | `-- drop it; a reused plan would keep the hash join parallel ...` 로 바뀜, 질의 변화 없음 | 통과 |
| plcsql Case 13 거절 뒤 본문 유지 (bagus-kim 4823630334) | 거절 본문 `return c + n + 10;`. 거절되면 `r_sql(1)` 4, 검사를 건너뛰면 14 로 갈림. 답지의 `Error:-1360` 두 줄, `r_pure YES` / `r_sql NO`, `4 2` 는 그대로 맞음 | 통과 |
| 그 외 시나리오 (scan, subquery, java, cbrd_27299, hash_join 나머지) | 증분 diff 가 건드리지 않음, 1라운드 판정 | 통과 |

- 바뀐 줄에 `;` 로 끝나는 블록 주석 줄, 블록 주석 속 `'`·`?` 가 없다. 새 `--` 주석 두 줄에도 `;` 가 없다.
- 답지가 바뀌지 않았다는 작성자 답글(4835079272, 4835081306)은 아래 실행과 맞는다.
- 열린 스레드 없음: 두 스레드 모두 작성자가 반영 답을 달았다. bagus-kim, soheejung-cs 의 1라운드 Approve 와 내 Approve 가 GitHub 에서 그대로 유효하다(`reviewDecision: APPROVED`, develop 보호 규칙 없음).
- 판정: #4803 Approve.

## TLA+ Verification

해당 없음: TC 전용 PR 이라 엔진 diff 가 없다(바뀐 파일은 `sql/_36_guava/cbrd_27299/cases` 의 .sql 2개, 주석과 거절되는 본문 한 줄).

## Runtime Verification

- 빌드: develop `c2e6cf9f2a` optdebug CI tarball (gha-ci run 47967785892, `11.5.0.3274-c2e6cf9`), `libcubrid.so` sha256 `8d2839fa...b8214c79b`.
- 테스트케이스: `refs/pull/4803/head` = `b0fc5120e10d` (develop 보다 2커밋 뒤이나 그 두 커밋은 `cbrd_27299` 를 건드리지 않음).
- `just ctp sql _36_guava/cbrd_27299` (run `sql-20261208T023131Z-2074550`): 6/6 OK, core 0. hash_join 22.1 s, plcsql 0.5 s, scan 110.6 s.
- `just ctp sql_by_cci _36_guava/cbrd_27299` (run `sql_by_cci-20261208T023151Z-2077545`): 6/6 OK, core 0.
- 작성자 근거: `11.5.0.3266-d4aef36` release `sql`·`sql_by_cci`, debug `sql` 6/6 (스레드 답글).
