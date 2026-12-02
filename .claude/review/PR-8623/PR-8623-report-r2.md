# PR #8623 코드 리뷰 보고서 (2차)

**PR:** [CUBRID/cubrid#8623](https://github.com/CUBRID/cubrid/pull/8623)
**제목:** [CBRD-28120] Compute a compiled generic step over host variables and literals once per execution
**작성자:** soheejung-cs
**HEAD SHA:** `99cb66aa94` (develop merge-base `ed394047b5`; 1차 리뷰 `ab85c1240`)
**JIRA:** CBRD-28120 (Correct Error, CBRD-27215 회귀)
**TC PR:** CUBRID/cubrid-testcases#4314 (빈 draft) / cubrid-testcases-private-ex#5003 (`ac2d2ab5b`, 1차 Approve 뒤 변경 없음)
**리뷰 일시:** 2026-11-24
**리뷰 결정:** 엔진 #8623 Approve (본문 없음). `bug_bts_16493` flake 는 코멘트 안 함

> **TL;DR** (Non-blocking): 1차에 보류한 이유(greptile: `pr_clone_value ()` 가 복제 실패를 버려 슬롯이 NULL 인 채 `once_exec` 가 남음)를 `b02c917b5` 가 고쳤다. 새 `expr_slot_clone ()` 이 `setval` 실패를 `ER_FAILED` 로 돌려주고, `once_exec` 는 복제가 성공한 뒤에만 남는다. 복제 실패를 주입한 실행에서 page batch 가 그 chunk 를 행 경로로 넘겨 같은 step 을 다시 계산했고, 결과(10행)가 맞았다.

## Summary

- **변경 요약**: 1차 뒤 PR 자신의 변경은 `b02c917b5` 하나다(`expr_compile.c` +27 -3). `expr_k_generic ()` 과 `expr_k_relabel ()` 이 슬롯 복제를 `expr_slot_clone ()` 으로 한다. 나머지는 develop merge.
- **주요 이슈**: 없음
- **확인 필요 사항**: 없음

---

## Findings

없음

## JIRA -> Engine PR

| 항목 | PR 상태 | 판정 |
|---|---|---|
| Expected Result: host variable `LIKE ?` 가 리터럴처럼 실행마다 한 번 경계 계산 | 1차 확인 그대로, trace 수용(`like`, 145 사건) | 충족 |
| 결과·오류 그대로 | 복제 실패 때 조용한 NULL 대신 오류 또는 행 경로 재계산(`b02c917b5`) | 충족 |

## TC PRs

1차와 같다. private-ex #5003 은 1차 Approve(`ac2d2ab5b`) 뒤 바뀌지 않았고, CI shell 이 그 sha 로 통과했다. #4314 는 빈 draft 다.

## TLA+ Verification

TLA+ 검증: 통과 — `.claude/review/PR-8623/tla/once-per-exec/` (1차 모델을 새 head 로 고침)
- 속성: C1 equivalence(모든 행이 인터프리터 값과 같은 값을 읽음, PR Remarks) TLC 통과 / C2 safety(식별자가 있는 실행에서 once step 은 한 번만 계산, JIRA Expected, ghost 카운터) TLC 통과 / C3 safety(다른 행·실행의 skip 표시를 읽지 않음) TLC 통과. IndInv 귀납성: Apalache. TLAPS 요청 없음.
- 결함: 없음. 1차 H1(복제 실패 무시)은 `b02c917b5` 로 고쳐져 `mutant-clone-drops-error` 가 되었다.
- mutant: 5개 모두 위반 검출(merge-base, row-once, no-exec-check, no-clear-on-hit, clone-drops-error) / 살아남은 mutant: 없음
- 경계: E = 2 실행, R = 2 행, 복제 실패 fault 켬; scale E = R = 3. liveness 속성 없음.
- trace validation: 수용 6건(LIKE 세 번 145, CONCAT NULL -> 값 218, ESCAPE 49, COALESCE 33, 상관 부질의 617, 복제 실패 주입 91), 거부 4건. `99cb66aa94` + TLATRACE, optdebug, SA.
- 반례: 없음
- `RESULT: OK` (20 cfgs, run `.git_ignored_dir/scratch/tla/once-per-exec-20261124-135122-1709816`)

## Runtime Verification

- CI run 45114936984 (`99cb66aa94`): build debug·release, sql, medium, shell(`tc/pr-8623` `ac2d2ab5b`) 통과. sql_by_cci 실패 3건: `cbrd_28202`, `cbrd_27752` 는 #8587·#8625 실행에서도 실패한다. `bug_bts_16493` (`unix_timestamp()-unix_timestamp(sys_timestamp)=-21600`)은 최근 40개 실행에서 실패가 없지만, 같은 빌드의 JDBC sql 에서는 통과했다. 두 시각 사이에 초 경계가 끼면 `nok` 가 나는 질의라 타이밍 flake 로 본다(`/run rerun 45114936984` 대상).
- 복제 실패 주입(`CUBRID_TLA_CLONE_FAIL_AT=1`, 계측 빌드, SA, 30행): `payload LIKE ?` 의 첫 복제가 `ER_OUT_OF_VIRTUAL_MEMORY` 로 실패하자, `expr_batch_run ()` 이 오류를 지우고 그 chunk 를 행 경로로 넘겼다. 행 경로는 같은 step 을 같은 실행에서 다시 계산했다(`Once`). 두 실행 모두 `count(*)` 10, 오류는 없었다. 작성자는 1차 head 에서 같은 자리의 할당 실패로 `COUNT(*)` 20 이 오류 없이 0 이 되는 것을 보고했다(스레드 4641945957).
