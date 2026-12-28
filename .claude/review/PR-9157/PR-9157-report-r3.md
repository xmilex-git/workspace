# PR #9157 코드 리뷰 보고서 (r3, 증분: TC Case 11)

**PR:** [CUBRID/cubrid#9157](https://github.com/CUBRID/cubrid/pull/9157)
**제목:** [CBRD-28837] Keep the outer scan parallel when a correlated derived table or subquery runs a hash join
**작성자:** HyunukLee
**HEAD SHA:** `b965baeaeeeb200722a6fa0de75d719bf4af0ea2` (r2와 같음, develop merge-base `762e829c8e`)
**JIRA:** CBRD-28837 (Correct Error, Analysis, 담당 hulee) / 연관: CBRD-28345 (원인 커밋 19d436cc4)
**TC PR:** CUBRID/cubrid-testcases#4977 (`tc/pr-9157` 5e71f06c08, r2 이후 Case 11 커밋 1개) / CUBRID/cubrid-testcases-private-ex#5726 (변경 파일 없음)
**리뷰 일시:** 2026-12-14
**리뷰 결정:** 엔진 PR 새 게시 없음(r1 APPROVE 6294604431 유지; 작성자 답글 4909781834는 greptile 스레드 답) / TC #4977 APPROVE at 5e71f06c08 / private-ex #5726 리뷰 없음 (리뷰 세션 판단, P41). 게시 2026-12-14: TC #4977 APPROVE 6326664117 at 5e71f06c08

> **TL;DR** (Non-blocking): r2에서 TC 미포함으로 남긴 "캐시된 플랜 재실행 시 앞 실행 통계가 남지 않음"을 Case 11이 채웠습니다. 수정 후 빌드에서 OK, 최종 정리의 리셋 두 곳을 뺀 빌드에서 NOK(차이 3줄)로 리셋 유무를 가릅니다. 새 지적은 없습니다.

## Summary

- **변경 요약**: Case 11이 같은 문장을 `recompile` 없이 두 번 돌림. prepared 2회차는 바깥 행 0(`o.k <= 0`)이라 부질의가 안 돌고, `delete from t_ia where k2 <= 300` 뒤 재실행은 build가 빔. 앞 실행 값이 남으면 마스킹되지 않는 `RUNTIME FILTER` 줄이 찍힘.
- **주요 이슈**: 없음
- **확인 필요 사항**: 없음

---

## Findings

없음

## JIRA -> Engine PR

엔진 head가 r2와 같아 r2 판정(충족)을 그대로 둠.

## TC PRs

| 시나리오 | 근거 | 판정 |
|---|---|---|
| Q1~Q3, LEFT OUTER, 2단, GROUP BY/ORDER BY, spill, 직렬 유지 모양 | #4977 Case 1~10 (r1/r2 판정, 이번 커밋에서 출력 변화 없음) | 통과 |
| 병렬 trace의 해시 통계 | #4977 0180977fb0 (r2) | 통과 |
| 캐시된 플랜 재실행 시 앞 실행 값 없음 | #4977 5e71f06c08 Case 11: prepared 병렬/직렬 2회차, delete 뒤 병렬/직렬 재실행 | 통과 |

파일 검토: Case 11의 4쌍 모두 answer가 있고 병렬·직렬 trace의 해시 줄이 같음. 헤더 주석과 `--` 주석에 `;` 없음. delete 뒤 병렬 select의 trace 위에 찍힌 `Query Plan`은 캐시 플랜을 다시 쓴 select가 아니라 앞 DELETE의 플랜(`INDEX SCAN (dba.t_ia.i_ia_k?)`)으로, csql trace가 마지막으로 컴파일한 문장의 플랜을 보이는 기존 동작이라 지적하지 않음. 헤더에 추가된 두 줄이 ` *` 접두 없이 들어간 것은 주석 모양뿐이라 지적하지 않음. 판정: 통과.

## TLA+ Verification

엔진 head가 r2와 같아 r2 결과를 그대로 둠: `RESULT: OK` (30 PASS) - `.git_ignored_dir/scratch/tla/dptr-hashjoin-20261214-135435-2424046`, 모델 `.claude/review/PR-9157/tla/dptr-hashjoin/`. C7(캐시된 플랜의 다음 실행 trace에 앞 실행 통계 없음)이 Case 11이 검사하는 속성이고, r2에서 바깥 0행 실행은 모델 밖이라 런타임으로 확인했던 부분을 Case 11이 CTP로 고정함.

## Runtime Verification

- 빌드: PR head b965baeaee 로컬 optdebug `~/optdebug/CUBRID-pr9157-head` (`libcubrid.so` sha256 af516f63bd24bc8e...), 변형 빌드 = 같은 head에서 `qexec_clear_access_spec_list ()`의 probe 통계 `memset`과 `qexec_clear_xasl ()`의 `hjoin_build_stats_reset ()` 두 곳만 뺀 증분 빌드 (`evidence/r3/mutant-no-final-reset.diff`, 결과 `evidence/r3/cbrd_28837.mutant-no-final-reset.result`).
- CTP (`just ctp`, `PR=9157`, testcases `tc/pr-9157` 5e71f06c08, CS, `parallelism=4`):
  - head `sql` `cbrd_28837` 1/1 OK (`sql-20261214T080341Z-1090176`), head `sql_by_cci` 1/1 OK (`sql_by_cci-20261214T080343Z-1090717`).
  - 변형 `sql` NOK (`sql-20261214T080441Z-1108845`): answer와 차이 3줄, 모두 `RUNTIME FILTER (keys: ?, rows: ?, dropped: ?)` 추가 = prepared 병렬 2회차(answer 653행 뒤), prepared 직렬 2회차(673행 뒤), delete 뒤 병렬 재실행(750행 뒤). 작성자 PR 본문의 세 곳과 같음.
- CI(run 49198069490, `/run rerun`, 참고만, P40): 판정 근거로 쓰지 않음.
