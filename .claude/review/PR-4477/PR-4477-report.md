# PR #4477 코드 리뷰 보고서

**PR:** [CUBRID/cubrid-testcases#4477](https://github.com/CUBRID/cubrid-testcases/pull/4477)
**제목:** [CBRD-27735] Revise testcase for partition aggregate list transitions: fix Case 7 pruning, add Case 8/9
**작성자:** zionyun
**HEAD SHA:** `a77ea50b5ee05c1012475dab7f84b5bc91595016` (develop merge-base `02af541d0e4b51168bbf843ab00c4d410678d3f0`, 초회 검토 `352e11722360` 이후 2커밋 추가)
**JIRA:** CBRD-27735 (Correct Error, Test) / 연관: CBRD-27407, CBRD-27926 (Case 8 타임아웃 원인)
**TC PR:** CUBRID/cubrid-testcases#4477 (TC 전용 PR, 엔진 PR: CUBRID/cubrid#8271 머지 완료)
**리뷰 일시:** 2026-11-27
**리뷰 결정:** TC PR #4477 Approve (Non-blocking 인라인 코멘트 2건)

> **TL;DR** (Non-blocking): 게시 직전 재확인(P25)에서 작성자가 커밋 `07aab237c`, `a77ea50b5`를 추가해 `base`/`empty`/`reverse`/`transitions` 4개 `.answer_cci`를 모두 복구/추가했고, 최신 develop 빌드(`11.5.0.3110-6c43128`)의 `optdebug` (assert를 켠 디버그 빌드)와 `release` (assert를 뺀 릴리스 빌드) 모두에서 `sql`과 `sql_by_cci` (CTP가 CCI C 드라이버로 SQL 케이스를 돌리는 스위트) 5/5 통과를 확인했다. 남은 사항은 `cbrd_27735_transitions.sql`의 주석 정확성 1건과 중복 `set system parameters` 1건뿐이라 Approve 가능하다.

## Summary

- **변경 요약**: `cbrd_27735_{base,empty,nulls,reverse,transitions}.sql`의 Case 7에서 기존 `id < 0` 옆에 비프루닝 `v < 0` 쌍을 추가하고, `base` Case 8(262,244행 non-DISTINCT `GROUP_CONCAT`), `empty` Case 9(5행 실제 append), `transitions` Case 4/6 `GROUP_CONCAT` 및 Case 7(`PERCENTILE_CONT`/`PERCENTILE_DISC`), Case 8(`td_ends`)을 추가하며 4개 `.answer_cci`를 갱신/신설함
- **주요 이슈**: Blocking 없음 (초회 검토 `352e11722360`에서 발견한 `sql_by_cci` 4/5 실패는 `a77ea50b5`에서 해결됨). `cbrd_27735_transitions.sql` 주석 1건과 중복 설정 1건만 Non-blocking으로 남음
- **확인 필요 사항**: 없음 (PR 본문의 `run_cci` 불일치 원인도 작성자가 worktree 경로 crash로 정정 완료)

---

## Findings

### Non-blocking (should consider)

- `sql/_13_issues/_26_2h/cases/cbrd_27735_transitions.sql:86-88` -- `reopen-for-append only runs between a parallel partition and the next one` 주석이 엔진 코드와 어긋난다. `px_scan_result_handler.cpp:1518-1525`의 `result_handler<BUILDVALUE_OPT>::read()` (`BUILDVALUE_OPT`는 GROUP BY 없는 집계를 병렬 스캔에서 합치는 결과 처리 경로)는 마지막 병렬 파티션(`p_last`)을 포함한 모든 병렬 파티션 종료 시 행이 있는 리스트를 `qfile_reopen_list_as_append_mode()`로 다시 연다. `td_ends`가 새로 덮는 경로는 마지막 직렬 파티션(`pd_small`)이 reopen된 리스트에 실제로 append한 직후 스캔을 끝내는 종료 상태다.
- `sql/_13_issues/_26_2h/cases/cbrd_27735_transitions.sql:102` -- `set system parameters 'group_concat_max_len=4194304';`가 line 33과 중복된다. 그 사이 `default` 복원이 없어 불필요한 `0` 결과 블록만 1개 늘어난다.

## JIRA -> Engine PR

CBRD-27735의 엔진 수정(`CUBRID/cubrid#8271`, `7e9a2b427a`)은 이미 develop에 머지되었고, 이 PR은 JIRA 코멘트 후속 TC 보강분이다.

| 항목 | PR 상태 | 판정 |
|---|---|---|
| JIRA 본문 repro (`COUNT/SUM DISTINCT`, `MEDIAN`, `GROUP_CONCAT ORDER BY` 병렬 -> 직렬) | 5개 파일 전체 반영 (`base`/`empty`/`nulls`/`reverse`/`transitions`) | 충족 |
| 2026-10-26 개발자 코멘트 (262,244행 non-DISTINCT `GROUP_CONCAT` 길이 1020147) | `base.sql` Case 8 추가, Python 독립 계산 `1020147` / MD5 `38afba4a93908d30538aa9baf29839ea` 일치, 실행 시간 `optdebug` 10.6초 / `release` 5.9초 | 충족 |
| 2026-11-25 QA 코멘트: TC 확장 필요 + 이전 버전 재현 확인 | `base` Case 8 반영 및 수정 전 빌드(`11.5.0.2747-4781495`) 재현 결과 기록 (`nulls`/`empty`/`transitions` `-495` fail -> pass, `base` Case 8은 `CBRD-27926` 900초 타임아웃) | 충족 |
| 2026-11-25 QA 코멘트: 표준권고 (262,144행 축소 검토) | 미반영 사유 명시 (16,384행은 `empty`/`nulls`/`reverse`에 이미 존재하며 262,244행은 개발자 코멘트가 지정한 규모; `CBRD-27926` 수정 후 5.9-10.6초로 종료) | 충족 |

연관 이슈: `CBRD-27407` (해시 GROUP BY 계열 동일 결함, 별도 수정), `CBRD-27926` (`GROUP_CONCAT` O(N^2) 성능 결함, `#8398`에서 수정되어 `base` Case 8 실행 가능).

## TC PRs

`CUBRID/cubrid-testcases#4477` (`a77ea50b5ee0`)의 변경 5개 SQL 케이스, 5개 `.answer`, 4개 `.answer_cci`를 대조했다.

| 시나리오 | 근거 | 판정 |
|---|---|---|
| Case 7 파티션 프루닝 보강 (`base`/`empty`/`nulls`/`reverse`) | `07aab237c`로 기존 `id < 0`과 비프루닝 `v < 0`을 모두 유지, trace에 1개/2개 `PARTITION` 출력 확인 | 통과 |
| `base` Case 8 (262,244행 non-DISTINCT `GROUP_CONCAT`) | `1020147` / `38afba4a93908d30538aa9baf29839ea` 독립 오라클 및 `NO_PARALLEL_SCAN` 일치 | 통과 |
| `empty` Case 9 (빈 패스 후 5행 실제 append) | `count(*)` 16384 -> 16389, `median` `488.000000` (`.answer`) / `488.0` (`.answer_cci`) 일치 | 통과 |
| `transitions` Case 4/6 `GROUP_CONCAT`, Case 7 `PERCENTILE_*`, Case 8 `td_ends` | `concat_md5` `ee7d1294...`, `p_cont` `592.000000`/`592.0`, `p_disc` `592`, `td_ends` `32968`/`1200`/`2509600`/`491.000000`(`491.0`)/`fe5d0abf...` 독립 계산 및 trace 일치 | 통과 |
| `sql_by_cci` 5개 파일 전체 호환 | `a77ea50b5`에서 `base`/`empty`/`reverse`/`transitions` `.answer_cci` 4개 반영 완료 (`nulls`는 `.answer`로 통과) | 통과 |

TC 규칙 점검: 5개 파일 모두 헤더 15-20줄(30줄 이하), 블록 주석 내 `;`/`'`/`?`/`--` 없음, `Coverage:`와 `evaluate` 1..N 일치, ASCII 라벨, LF/ASCII(BOM 없음), 식별자 숫자 없음(`pa_big`..`pd_small`), `set trace off`/`group_concat_max_len=default`/`drop table` 정리 완료, `sql/rules/writing-rules.md` Answer files(`.answer_cci`) 규칙 충족.

판정: 통과 (Approve).

## TLA+ Verification

- 판정: 면제 (TC 전용 PR로 엔진 실행 문 변경 없음, 사용자 요청으로 스킵).
- `RESULT: EXEMPT (TC-only PR, skipped per user request)`

## Runtime Verification

검증용 엔진 PR 및 gha-ci를 열지 않고, develop CI tarball에서 컨테이너 `just ctp`로 5개 파일을 직접 실행했다(전 실행 `pinned=data_buffer_size=512M,parallelism=4,max_parallel_workers=100,max_clients=20`, core 0).

| 대상 TC | 빌드 | 스위트 | 결과 | 비고 |
|---|---|---|---|---|
| 초회 HEAD (`352e11722360`) | `11.5.0.3103-3a15f08` `optdebug` / `release` | `sql` | 5/5 OK / 5/5 OK | core 0 |
| 초회 HEAD (`352e11722360`) | `11.5.0.3103-3a15f08` `optdebug` / `release` | `sql_by_cci` | 1/5 OK, 4/5 NOK (양쪽 동일) | `base`/`empty`/`reverse`/`transitions` `trimnumeric()` `.0` diff |
| `.answer_cci` 4개 로컬 보정본 | `11.5.0.3103-3a15f08` `optdebug` / `release` | `sql` + `sql_by_cci` | 5/5 OK (4개 스위트 전체) | core 0 |
| 최신 HEAD (`a77ea50b5ee0`) | `11.5.0.3110-6c43128` `optdebug` (`ec2a34c5...`) | `sql` | 5/5 OK | 총 15.9s (`base` 10.6s), core 0 |
| 최신 HEAD (`a77ea50b5ee0`) | `11.5.0.3110-6c43128` `optdebug` (`ec2a34c5...`) | `sql_by_cci` | 5/5 OK | 총 15.1s (`base` 10.3s), core 0 |
| 최신 HEAD (`a77ea50b5ee0`) | `11.5.0.3110-6c43128` `release` (`377f5684...`) | `sql` | 5/5 OK | 총 9.2s (`base` 5.9s), core 0 |
| 최신 HEAD (`a77ea50b5ee0`) | `11.5.0.3110-6c43128` `release` (`377f5684...`) | `sql_by_cci` | 5/5 OK | 총 8.8s (`base` 5.8s), core 0 |

실행 provenance와 초회 `.cci.diff` 증거는 `.git_ignored_dir/scratch/pr4477/evidence/`에 보관했다.

## Existing Comments

| 작성자 | 위치 / ID | 요지 | 상태 |
|---|---|---|---|
| `greptile-apps[bot]` | issue comment `#7179497066` (`b5291e3bf`) | CCI 실행에서 기존 사례가 실패하므로 두 전용 답안을 복구한 뒤 병합해야 함 | `a77ea50b5`에서 4개 `.answer_cci` 복구/추가로 실질 해소됨 (미답변) |
