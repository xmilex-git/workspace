# PR #5895 코드 리뷰 보고서

**PR:** [CUBRID/cubrid-testcases-private-ex#5895](https://github.com/CUBRID/cubrid-testcases-private-ex/pull/5895)
**제목:** [CBRD-27594] Add shell testcase for the worker count of PARALLEL(n) on a CTE result scan
**작성자:** ssihil
**HEAD SHA:** `83013cd07c` (develop merge-base `07b7889594`)
**JIRA:** CBRD-27594 (Correct Error, Resolved, 담당 Il Han Song) / 연관: CBRD-26722 (힌트 범위 규칙), CBRD-27597 (CTE 결과 일부만 읽는 병렬 list 스캔, 해결됨)
**TC PR:** 이 PR (QA의 후속 shell TC). 엔진 PR CUBRID/cubrid#8131 (`8f57aa0d77`, 2026-10-13 머지), sql TC CUBRID/cubrid-testcases#3691 (머지)
**리뷰 일시:** 2026-12-16
**리뷰 결정:** TC PR APPROVE (인라인 없음)

> **TL;DR** (Non-blocking): 이 TC는 CTP sql TC가 숫자를 가려 못 보던 CTE 결과 스캔의 워커 수를 csql trace에서 읽어, 엔진 수정의 두 갈래(`PARALLEL(n)`, `NO_PARALLEL_SCAN`)를 모두 지난다. 수정 직전 빌드에서 case 2, 3, 6~11이 NOK, develop debug·release에서 11건 모두 OK로, 본문 주장과 같다. 고칠 것 없음.

## Summary

- **변경 요약**: `shell/_06_issues/_26_2h/cbrd_27594/`에 list TC 하나(검사 11개, `init.sql`, `_NN_*.sql`/`.answer`)를 더함
- **주요 이슈**: 없음
- **확인 필요 사항**: 없음

---

## Findings

없음

## develop 대비 달라지는 것

없음: TC 파일만 더하는 PR이고 엔진 코드를 바꾸지 않는다.

## TC PRs

기준: 시나리오는 JIRA `test.md` T1~T7, JIRA 본문 Additional Information, 엔진 PR 본문의 두 주장(참조마다 자기 블록의 힌트, 힌트 없는 질의 불변), HOIL KWON 코멘트(워커 수 shell TC 요청)다.

| 시나리오 | 근거 | 판정 |
|---|---|---|
| T1/T2/T3/T5/T7 `NO_PARALLEL_SCAN`, `PARALLEL(0)`/`(1)`의 직렬 여부, 본문 힌트 범위 | sql TC `cbrd_27594.sql` (#3691, 머지) | 충족 |
| T4 힌트 없음 양성 대조 | case 1 (`temp scan: 3 workers`) | 충족 |
| T6 / Additional Information: `PARALLEL(2)`이면 워커 2개 | case 2, 대조 case 4 (파생 테이블) | 충족 |
| 자동 병렬도(3)보다 큰 힌트 | case 3 (`PARALLEL(4)` -> 4) | 충족 |
| 본문 힌트는 바깥 temp 스캔에 번지지 않음 (design.md) | case 5 (heap 2, temp 3) | 충족 |
| 참조마다 그 블록의 힌트 (엔진 PR 본문, design.md) | case 6 (UNION ALL 두 질의 2, 4), case 7 (파생 테이블 안) | 충족 |
| 재귀 CTE 결과 스캔, 재귀 부분 직렬 유지 | case 8, 9 | 충족 |
| CTE를 읽는 CTE | case 10, 11 | 충족 |
| HOIL KWON 코멘트: 워커 수를 보는 shell TC | 이 TC 전체. `PARALLEL(8)`은 코어 8개가 필요해 `PARALLEL(4)`로 대신함 (본문 "넣지 않은 것") | 충족 |

TC 파일 검토:
- 룰북 대조: 위치(Correct Error -> `_06_issues/_26_2h/`), list TC 형태(`_NN_` 파일마다 answer), 설명 블록, abort 경로(`write_nok` -> 정리 -> `finish` -> `exit 1`), DB 크기 20M, 남은 DB 정리, 커밋 제목 형식 모두 맞다. shell TC로 쓴 이유(CTP sql이 trace 숫자를 가림)는 설명 블록에 있다.
- 답지 값: `sum(v)` = 100 x 499500 = 49950000, 재귀 CTE 행 수 100000 + 50000 + 25000 = 175000, `sum(lvl)` = 100000 + 100000 + 75000 = 275000. 손 계산과 같다.
- 워커 수: `compute_parallel_degree` (병렬도 계산 함수) 자동 경로는 `floor(log2(pages/256)) + 2`를 `parallelism`(기본 4)으로 자르고, 힌트 경로는 힌트를 코어 수로만 자른다. 930페이지 -> 3, 힌트 2/4 -> 2/4로 답지와 같다. 코어 수는 `effective()`가 affinity와 cgroup quota의 작은 쪽을 `floor`로 내며, TC의 검사도 `quota / period` 정수 나눗셈으로 같은 값을 낸다.
- 힌트 이름(`materialize`, `recompile`, `parallel`, `no_parallel_scan`, `no_merge`)은 수정 직전 `bc340943`과 develop의 `csql_grammar.y` 힌트 표에 모두 있다.
- 기존 코멘트 3건(cgroup quota, `loaded.log` 보존, 페이지 범위 설명)은 `83013cd07c`에서 반영됐다.

판정: 시나리오 전부 근거가 있고, 수정 전 NOK / 수정 후 OK가 본문 표와 같다. APPROVE.

## TLA+ Verification

해당 없음: TC 파일만 더하는 PR이고, 엔진 PR #8131도 `pt_to_cte_table_spec_list`에서 힌트 flag 두 개를 access spec에 옮기는 XASL 생성 단계 변경이라 스레드가 함께 쓰는 상태를 바꾸지 않는다.

## Runtime Verification

모두 `just ctp shell _06_issues/_26_2h/cbrd_27594`, `TC_REF=83013cd07c`, 컨테이너 이미지 `cubridci/cubridci:test_rl8.10`, pinned `parallelism=4`(엔진 기본값과 같음), 코어 파일 없음.

| 빌드 | 종류 | 결과 | run |
|---|---|---|---|
| develop `5ec2446b1c` CI tarball | optdebug | 11/11 OK, 3회 | `shell-20261216T112742Z-2970849`, `...T120633Z-3398525`, `...T120634Z-3398524` |
| develop `5ec2446b1c` CI tarball | release | 11/11 OK | `shell-20261216T112741Z-2970850` |
| 수정 직전 `bc34094368` 로컬 빌드 (libcubrid sha256 `2f4a49b5...`) | optdebug | case 1, 4, 5 OK / 2, 3, 6~11 NOK | `shell-20261216T120547Z-3391593` |

- 수정 직전 NOK는 모두 워커 수 차이다(case 2: 3 대 2, case 3: 3 대 4, case 6: 3,3 대 2,4, case 9/11: 병렬 대 serial). case 8~11은 행 값도 다르다(예: case 10 `23840 11881840`). CBRD-27597의 결과이며 이 이슈와 따로 워커 수도 다르므로, NOK는 이 이슈를 가리킨다.
- 작성자 검증표(3478 release/debug OK, 2671 release/debug 같은 NOK 목록)와 같다.
