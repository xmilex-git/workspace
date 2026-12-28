# PR #8630 코드 리뷰 보고서 (3차)

**PR:** [CUBRID/cubrid#8630](https://github.com/CUBRID/cubrid/pull/8630)
**제목:** [CBRD-28184] Move EXPR_COMPILE to the trace's plan section, show the page batch per expression and in the default trace, and the hash merge's decision instead of its group estimate
**작성자:** soheejung-cs
**HEAD SHA:** `886eba42fc` (develop merge-base `63fc2c4a43`; 2차 리뷰 head `42111a6b78`)
**JIRA:** CBRD-28184 (Improve Function/Performance, Confirmed, 첨부 없음, 11-24 이후 변경 없음)
**TC PR:** CUBRID/cubrid-testcases#4323 (`1fcf77f8a3`) / cubrid-testcases-private-ex#5012 (`4ba0290aea`)
**리뷰 일시:** 2026-12-05
**리뷰 결정:** 엔진 #8630 게시 없음(기존 APPROVED 6050593983 유지, 2차 두 항목 재게시 안 함) / testcases #4323 Approve 6201387685 at `1fcf77f8a3` + 4688705401 스레드 답글 4809784106 / private-ex #5012 게시 없음(2차 APPROVE 6049883658 유지). workspace-7f 답변 2026-12-05

> **TL;DR** (Non-blocking): 2차 이후 엔진 변경은 `b23a3012c7` 6줄 하나다. develop 의 CBRD-28181(#8663)이 더한 분기(워커가 GROUP BY 목록을 읽지 못해 정렬에 넘김)에서 빠진 hash merge 사유를, 리더 혼자 merge 하게 되는 경우와 같은 사유로 채웠고 결함은 없다. 2차 TC 지적 두 건은 해소됐고, 현재 head 조합 CI(run 46615085744)에서 sql·sql_by_cci·medium·shell 이 모두 통과한다.

## Summary

- **2차 대비 변경**: 두 head 의 PR 고유 diff(각 merge-base 기준)를 비교하면 47줄이 다르다. PR 이 더한 줄 중 달라진 것은 `b23a3012c7` 6줄뿐이고, 나머지는 develop merge 로 바뀐 문맥 줄과 hunk 머리다.
- **CI**: run 46615085744 (`886eba42fc`, optdebug, tc/pr-8630 `1fcf77f8a3` / private-ex `4ba0290aea`) 전 suite pass. `Check TC PRs` 실패는 "TC changes are not on TC develop yet" 이다(TC 를 먼저 머지하는 순서 게이트).
- **HyunukLee 스레드**: HyunukLee 가 11-25 에 Approve 했다("주석·Remarks 의 정책 기록으로 납득"). 기본 trace 사유는 유지로 정리됐고 정책은 뒤집히지 않았다.
- **남은 일**: 엔진 PR 이 지금 develop 과 충돌한다(`expr_batch.c`, `scan_manager.c`, `git merge-tree`). 충돌 상대인 develop 79 커밋 중 CBRD-28429(#8868)는 cached scan 의 page batch 범위를 바꾸므로, 다음 merge 에서 batch 꼬리 답안이 다시 움직일 수 있다.
- **내 엔진 리뷰 상태**: 11-25 02:08 xmilex-git APPROVED(본문 없음, GitHub 표시 commit `fd0351a45f`)가 있다. 이 호스트의 에이전트 기록에는 게시 흔적이 없다. 2차 COMMENT 의 두 항목은 답도 반영도 없다(Existing Comments).

---

## Findings

없음

## JIRA -> Engine PR

| 항목 | PR 상태 | 판정 |
|---|---|---|
| `;plan detail` Query Plan 절에 노드별 `EXPR_COMPILE`, Trace Statistics 에는 없음 | 2차와 같음. shell `cbrd_28184` 통과(CI 46615085744, shard 01) | 충족 |
| 식 줄에 batch 여부 | 2차와 같음 | 충족 |
| 기본 `;trace on` 에 `batch pages` / `batch skipped` | 2차와 같음. HyunukLee 11-25 Approve 로 정책 확정 | 충족 |
| hash GROUP BY 에 고른 작업(텍스트·JSON) | CBRD-28181 merge 로 생긴 reader 실패 분기(`qexec_gby_px_reader_make ()` 실패 -> 정렬)도 `b23a3012c7` 이 `the sort takes workers` 를 남김. 남은 무사유 경로는 merge 자체가 해당 없는 첫 관문(WITH ROLLUP 등)뿐 | 충족 |
| 결과는 develop 과 같음, 바뀐 답안은 trace 줄만 | #4323 201 파일 정규화 비교 0줄 차이(TC PRs 표) | 충족 |

## TC PRs

| 시나리오 | 근거 | 판정 |
|---|---|---|
| `cbrd_28184` 8개 sql (plan 블록, 기본 trace, 병렬, merge 결정, JSON, 분할, 조인 한 번, `last:`) | CI shell 46615085744 (`4ba0290aea`) shard 01 통과 | 통과 |
| `cbrd_27748` answer:150 꼬리 (2차 지적) | `1fcf77f8a3` 150행에 `(batch skipped: no vectorizable filter term)`, CI sql·sql_by_cci shard 09 통과 | 통과 |
| `cbrd_25447` answer·answer_cci:1132 (2차 지적) | CBRD-28249(#8660) merge 뒤 엔진이 다시 `batch pages: ?..? (row path: ?..?)` 를 찍어 답안 유지(작성자 4750397675). CI sql·sql_by_cci 통과 | 통과 |
| reader 실패 분기의 사유 | `b11e3d6cf1`: `cbrd_25447` answer·answer_cci 324행이 `hash merge: no (the sort takes workers)`. CI 통과 | 통과 |
| #4323 바뀐 답안 전체 | 201 파일에서 PR trace 조각(batch 꼬리, `hash merge: no (...)`, `groups (est.)`, GROUPBY `batch:` 묶음, JSON `batch_*`·`hash_merge_skipped`·`groups_est` 키)을 걷어내면 TC develop `d0322d7d3` 과 0줄 차이 | 통과 |
| #5012 2차 이후 | `be7fe262af` 2 파일 3+/2-: `cbrd_28184` case 1 의 bitmap heap lookup 줄(CBRD-28032), `cbrd_27215_expr_program` 의 batch raw 수(CBRD-28249). CI shell shard 01·32 통과 | 통과 |

## TLA+ Verification

TLA+ 검증: 통과 — `.claude/review/PR-8630/tla/plan-detail/`
- `b23a3012c7` 은 `qexec_gby_hash_merge ()` 의 trace 문자열 대입이다. MAP.md 가 `groupby_hash_merge_skip` 을 공유 상태 없는 출력 형식으로 분류하고 모델 밖에 둔다.
- develop merge 뒤에도 모델이 대응하는 코드(`px_scan_task.cpp` 의 flag 상속, `px_task_manager.hpp` 의 설정·해제, `add_expr_compile_dump`, `qexec_set_xasl_trace_to_session`, `session_set_trace_plan_detail`)는 PR 이 더한 줄이 2차와 같다.
- `tools/tla/` 가 1차 실행 뒤 바뀌어(666d2d0) 디렉터리 전체를 다시 돌렸다. 속성 C1~C4, mutant 4개 전부 검출, witness 1, scale-4, Apalache IndInv 통과.
- trace validation: 1차 `36546d0562` TLATRACE 계측 빌드의 기록으로 수용 2건, 거부 3건. 모델 대상 코드가 그대로라 새 head 로 다시 기록하지 않음.
- `RESULT: OK` (13 cfgs, run `.git_ignored_dir/scratch/tla/plan-detail-20261205-162855-3298367`)

## Runtime Verification

- CI run 46615085744: 엔진 `886eba42fc` optdebug(`build.read` mode=debug), sql·sql_by_cci·medium `tc/pr-8630` `1fcf77f8a3`, shell `4ba0290aea`. sql 17979, medium 975, shell 3753 케이스 verdict pass. 엔진 head 와 TC ref 가 모두 현재 PR head 라 로컬 재실행은 하지 않음(runtime.md 1).
- 정규화 비교: `.git_ignored_dir/scratch/pr8630/r3/bin/norm_cmp.py` (`tc-norm2.txt`: files 201, residue 0).

## Existing Comments

| # | 코멘트 | 상태 |
|---|---|---|
| 1 | xmilex-git 4688704978 (HyunukLee 스레드: 재작성 PR 도 꼬리를 다시 맞추게 됨) | 작성자 답 없음, 정책 주석(`scan_manager.c:11574-11578`) 그대로. HyunukLee 는 정책을 받아들여 Approve |
| 2 | xmilex-git 4688705256 NIT `xasl.h` 190자 줄 | 미반영(지금 1217행), 답 없음 |
| 3 | #4323 4688705401 (`cbrd_25447` 1132행) | 작성자 4750397675: CBRD-28249 뒤 엔진이 다시 `batch pages` 를 찍어 그대로 둠. CI 로 확인 |
