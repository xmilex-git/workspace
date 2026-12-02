# PR #8630 코드 리뷰 보고서 (2차)

**PR:** [CUBRID/cubrid#8630](https://github.com/CUBRID/cubrid/pull/8630)
**제목:** [CBRD-28184] Move EXPR_COMPILE to the trace's plan section, show the page batch per expression and in the default trace, and the hash merge's decision instead of its group estimate
**작성자:** soheejung-cs
**HEAD SHA:** `42111a6b78` (develop merge-base `8e052e99c5`; 1차 리뷰 head `36546d0562`)
**JIRA:** CBRD-28184 (Improve Function/Performance, 첨부 없음) / 연관: CBRD-27215, CBRD-27361
**TC PR:** CUBRID/cubrid-testcases#4323 (`ea23795f1`) / cubrid-testcases-private-ex#5012 (`d49dc24be`)
**리뷰 일시:** 2026-11-25
**리뷰 결정:** 엔진 #8630 Comment(HyunukLee 4672875270 스레드에 Finding 1 증거 답글, Finding 2 NIT 인라인, 상위 본문 없음) / testcases #4323 Comment(`cbrd_25447` answer·answer_cci 인라인, `cbrd_27748` 은 본문) / private-ex #5012 Approve(본문 없음). TLA 1차 기록 유지

> **TL;DR** (작성자 확인 필요): 1차 이후 엔진 변경은 HyunukLee 의 두 지적 반영(`no leftovers`, `free_and_init`)과 정책 주석뿐이고 결함은 없다. 다만 새 head 의 CI sql·sql_by_cci 가 2건씩 NOK 다. 둘 다 develop merge 로 들어온 답안에 기본 trace 의 batch 꼬리가 반영되지 않은 것이고, 그중 `cbrd_25447` 은 batch 커버리지가 아니라 옵티마이저 재작성(CBRD-28076)이 사유를 바꿨다. 작성자가 PR 본문과 주석에 적은 정책("커버리지를 넓히는 커밋이 답안을 다시 맞춘다")보다 비용 범위가 넓다.

## Summary

- **1차 대비 변경**: `685781bc3b` 7+/5- (4 파일) + develop merge. PR 순수 diff 의 차이는 12줄(`git diff` 두 head 의 +/- 줄 비교), 전부 위 세 항목.
- **CI**: run 45370178617 — build·medium·shell 통과, sql·sql_by_cci 각 2 NOK (`cbrd_25447`, `cbrd_27748`).
- **열린 설계 질문**: HyunukLee 4672875270 에 작성자가 "사유는 기본 trace 에 유지" 로 답함(11-24). HyunukLee 재답 없음.

---

## Findings

### Non-blocking (should consider)

1. `src/query/scan_manager.c:9908-9910` — 새 주석은 사유 꼬리가 "batch 커버리지가 바뀔 때" 바뀐다고 적는데, 이번 merge 에서 꼬리를 바꾼 것은 커버리지 변경이 아니라 CBRD-28076 의 재작성이다. `cbrd_25447` 29번 쿼리의 `cola like ?` 가 `cola between ? ge_lt ?` 로 바뀌자, OR 안의 RANGE 잎을 batch 가 받지 않아(`eb_build_filter_interpreted ()` -> `expr_pred_or_raw_leaves ()` < 0) `batch pages: ?..? (row path: ?..?)` 가 `batch skipped: interpreted data filter` 로 바뀌었다. 옵티마이저 재작성 PR 도 batch 와 무관하게 이 꼬리를 다시 맞춰야 한다는 점이 주석·Remarks 에 빠져 있다.
2. `src/query/xasl.h:1186` — `groupby_stat` 의 `batch_rows` 주석 첫 줄이 190자(1차 NIT, 미반영).

## JIRA -> Engine PR

| 항목 | PR 상태 | 판정 |
|---|---|---|
| `;plan detail` Query Plan 절에 노드별 `EXPR_COMPILE`, Trace Statistics 에는 없음 | 1차와 동일, TC `cbrd_28184` 통과(CI shell `d49dc24be`) | 충족 |
| 식 줄에 batch 여부 | 동일 | 충족 |
| 기본 `;trace on` 에 `batch pages` / `batch skipped` | 동일 | 충족 |
| hash GROUP BY 에 고른 작업(텍스트·JSON) | 문구 `no leftovers` 로 변경(HyunukLee 4672875281 반영) | 충족 |
| 결과는 develop 과 같음, 바뀐 답안은 trace 줄만 | 새 NOK 2건도 trace 꼬리 한 줄씩(아래) | 충족 |
| 기본 trace 사유가 답안을 batch 범위에 묶는 비용 | 작성자: 유지 + 정책 명시. 정책이 재작성 PR 의 비용을 빠뜨림(Finding 1) | 부분 |

## TC PRs

| 시나리오 | 근거 | 판정 |
|---|---|---|
| `cbrd_28184` 8개 sql (plan 블록, 기본 trace, 병렬, merge 결정, JSON, 분할, 조인 한 번, `last:`) | CI shell 통과 `d49dc24be` | 통과 |
| `no leftovers` 문구 교체 | #4323 `ad1b7861c` 48 파일 207줄, #5012 `e384bacff` 10 파일 13줄: 바뀐 줄 전부 `no rows left` -> `no leftovers` | 통과 |
| develop merge 로 들어온 답안 | #4323 `cbrd_27748`(새 TC) 150행에 `(batch skipped: no vectorizable filter term)` 누락, `cbrd_25447` 1132행 `answer`·`answer_cci` 가 옛 꼬리 | 미충족 |

- `cbrd_27748`: develop TC `98b4755b9`(CBRD-27748) 가 tc/pr-8630 merge 로 들어왔고 꼬리 없이 남음. diff 2줄.
- `cbrd_25447`: develop TC `6b13269a3`(CBRD-28076) 가 rewritten query 줄만 바꿨고, 엔진은 같은 쿼리에 batch 를 거절. diff 2줄. 이후 TC develop 의 `677607fe9`, `195459d7a` 에는 trace 줄이 없음.

## TLA+ Verification

TLA+ 검증: 통과(1차 기록 유지) — `.claude/review/PR-8630/tla/plan-detail/`
- 1차 이후 엔진 변경이 MAP 함수를 건드리는지: `685781bc3b` 는 `free` -> `free_and_init`(포인터 NULL 화), 문자열, 주석. develop merge 는 MAP 파일 중 `query_executor.c` 만 바꾸고 `qexec_set_xasl_trace_to_session`·plan detail 경로 hunk 0. 바뀐 모듈 없음 -> 재실행 cfg 없음(cubrid-tla P76).
- 속성 C1~C4, mutant 4개 전부 검출, 경계 문장 2·워커 3(scale 3, 4), 반례 없음 — 1차와 동일.
- trace validation: `36546d0562` + TLATRACE 계측 빌드에서 수용 2건, 거부 3건. 새 head 계측 빌드로는 다시 돌리지 않음(위 delta 근거).
- `RESULT: OK` (13 cfgs, run `.git_ignored_dir/scratch/tla/plan-detail-20261124-141203-1822929`)

## Runtime Verification

- CI run 45370178617 (`42111a6b78`, optdebug; sql·medium `tc/pr-8630` `ea23795f1`, shell `d49dc24be`): build·medium·shell 통과, sql·sql_by_cci NOK 2건씩. shard 09 `ctp_log.tgz` 의 answer/result diff: 두 케이스 모두 2줄(한 줄 교체), trace 꼬리만.
- 1차 근거(merge-base `de4bb116e5` fail-before, run 44731625929) 유지.

## Existing Comments

| # | 코멘트 | 상태 |
|---|---|---|
| 1 | HyunukLee 4672875270: 기본 trace 사유 -> plan detail 로 | 작성자 4678259913: 유지, 정책 주석·Remarks 추가, "다르게 보시면 반영". HyunukLee 재답 없음 |
| 2 | HyunukLee 4672875281: `no rows left` | `no leftovers` 로 반영 |
| 3 | HyunukLee 4672875288: `free_and_init` | 반영 |
