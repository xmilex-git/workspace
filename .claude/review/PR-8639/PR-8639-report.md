# PR #8639 코드 리뷰 보고서

**PR:** [CUBRID/cubrid#8639](https://github.com/CUBRID/cubrid/pull/8639)
**제목:** [CBRD-28211] [Regression][parallel query] A GROUP BY DESC skip read forward by a parallel index scan makes one run per group, and the leader's run merge pins a page per run until the buffer pool runs out: hang, -1123, debug assert
**작성자:** shparkcubrid
**HEAD SHA:** `81fa96bf1` (develop merge-base `9ca709eef`)
**JIRA:** CBRD-28211 (Correct Error, Open, CBRD-27728 회귀) / 연관: CBRD-27664 (같은 원인의 다른 경로, 이 PR이 함께 해결)
**TC PR:** CUBRID/cubrid-testcases#4337 (`tc/pr-8639` `bf0ab6634`) / cubrid-testcases-private-ex#5025 (`3e262da43`, 답안 1줄)
**리뷰 일시:** 2026-11-20
**리뷰 결정:** 엔진 PR #8639 Approve (근거 한 줄) / TC #4337 Approve / private-ex #5025 Approve

> **TL;DR** (Non-blocking): 새 결함을 찾지 못했다. 정렬 플랜(`qo_sort_new ()`)이 하위 플랜의 역방향 스캔 표시를 물려받아, GROUP BY DESC skip 이 병렬 워커마다 run 하나로 끝난다(merge `runs=4`). merge-base 는 같은 TC 에서 서버가 abort 한다.

## Summary

- **변경 요약**: `qo_sort_new ()` 가 `use_iscan_descending` 을 하위 플랜에서 물려받고, `need_final_sort` 경로의 저장·복원 코드를 지운다(+3 -11).
- **주요 이슈**: 없음
- **확인 필요 사항**: 없음

---

## Findings

없음

## JIRA -> Engine PR

기준: JIRA Expected Result 가 재현 조건에서 성립하는가. `design.md`·`test.md` 첨부는 없다.

| 항목 | PR 상태 | 판정 |
|---|---|---|
| Expected: 병렬 질의가 직렬과 같은 결과를 멈춤 없이 돌려줌 | TC #4337 Case 1~5(200,000행, `parallel(4)` 와 직렬 쌍둥이 결과 같음): head optdebug CI ok(12.9 s). merge-base optdebug 는 같은 TC 에서 `qexec_gby_skip_merge_runs` -> `pgbuf_claim_bcb_for_fix` assert 로 abort | 충족 |
| 원인: 정렬 플랜이 역방향 표시를 잃음 | `qo_sort_new ()` 가 표시를 물려받음. `qo_planner_search ()` 는 맨 위 플랜의 표시만 읽고, 다른 `qo_sort_new` 호출 자리(SORT_TEMP·SORT_LIMIT 9곳)는 표시가 꺼진 하위 플랜이거나 같은 방향을 다시 실을 뿐이다 | 충족 |
| CBRD-27664 경로(DESC 인덱스 + 오름차순 GROUP BY + ORDER BY) | TC Case 3, 계측 trace 의 `Sort sub=1 out=1` | 충족 |

판정: 충족.

## TC PRs

기준: PR 본문 검증 표의 시나리오가 TC 에 있는가.

| 시나리오 | 근거 | 판정 |
|---|---|---|
| `group by a desc ... order by` (covered / not covered) | #4337 Case 1 | 통과 |
| `group by a desc` + DISTINCT | #4337 Case 2 | 통과 |
| `a desc` 인덱스 + `group by a ... order by` | #4337 Case 3 | 통과 |
| ROLLUP, 다중 열 DESC | #4337 Case 4 | 통과 |
| 오름차순 GROUP BY(정방향 유지) | #4337 Case 5 | 통과 |
| 기존 TC 플랜 변화(`bug_bts_12883` test4) | #5025 답안 1줄(`(desc_index)`) | 통과 |

#4337 은 케이스·답안이 짝을 이루고, 머리 주석에 `;` 가 없다. trace 의 `desc_index: true`, `parallel workers`, `GROUPBY (hash: false, sort: false)` 줄이 경로를 보여 준다. 판정: 두 TC PR 모두 승인 가능.

## TLA+ Verification

TLA+ 검증: 통과 — `.claude/review/PR-8639/tla/desc-skip/`
- 속성: C1 safety(역방향을 요청한 skip 은 위에 어떤 정렬이 와도 역방향으로 읽음, PR Purpose) TLC 통과 / C2 safety(요청하지 않은 skip 에 역방향이 켜지지 않음, PR Implementation) TLC 통과 / C3 safety(병렬 GROUP BY skip 이 그룹마다 run 을 닫지 않음, JIRA Expected) TLC 통과 / C4 safety(skip 이 자기 순서로 키를 읽음) TLC 통과. IndInv 귀납성: Apalache. TLAPS 요청 없음.
- 결함: 없음
- mutant: 4개 모두 위반 검출(merge-base 2, 정렬이 역방향을 켬, `qo_set_use_desc` 미적용). 살아남은 mutant 없음.
- 경계: GROUP BY·ORDER BY skip, skip·인덱스 방향 각 2, 위 정렬 0~2개(scale 0~3), 직렬·병렬.
- trace validation: 수용 2건(클라이언트 28 이벤트, 서버 `Merge runs=4` 4건·`Back` 0건), 거부 4건. `81fa96bf1` + TLATRACE, optdebug, CS 모드, TC #4337 의 질의 6개.
- 반례: 없음
- `RESULT: OK` (14 cfg, 2026-11-20)

## Runtime Verification

- CI (run 44666623447, head `81fa96bf1` optdebug·release): build, sql, medium, shell, sql_by_cci 통과. sql 은 `tc/pr-8639` `bf0ab6634`, shell 은 `3e262da43` 로 돌았고 `cbrd_28211.sql:ok`.
- fail-before: merge-base `9ca709eef` optdebug CI 타볼(`libcubrid.so` `ea22cad9`), `just ctp sql _36_guava/cbrd_28211`(PR=8639): 서버 abort. 코어 텍스트 트레이스 `qexec_gby_skip_merge_runs` -> `qexec_gby_skip_run_next` -> `qfile_scan_next` -> `pgbuf_claim_bcb_for_fix` 의 assert.
- trace 기록 run: 계측 빌드(`libcubrid.so` `7675acdb`), 포트 1707 의 CS 서버, 결과가 TC 답안과 같음.
- develop 드리프트: merge-base 이후 `src/optimizer` 커밋 2개(CBRD-26357, CBRD-28089 힌트 처리). TC 질의의 힌트(`parallel`, `no_parallel_scan`, `using index`)와 관련 없음.
