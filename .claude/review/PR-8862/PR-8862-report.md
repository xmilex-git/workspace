# PR #8862 코드 리뷰 보고서

**PR:** [CUBRID/cubrid#8862](https://github.com/CUBRID/cubrid/pull/8862)
**제목:** [CBRD-28451] Keep the DESC direction of a function index key when the index is created again for a partition or a renamed, copied or altered table
**작성자:** HyunukLee
**HEAD SHA:** `c9e13fadbe` (develop merge-base `f729ca4c24`)
**JIRA:** CBRD-28451 (Correct Error, Confirmed) / 연관: CBRD-24349 (Regress, 노출 계기)
**TC PR:** CUBRID/cubrid-testcases#4603 (`tc/pr-8862` `8989fca78`) / cubrid-testcases-private-ex#5312 (변경 없는 draft)
**리뷰 일시:** 2026-12-03
**리뷰 결정:** 엔진 PR #8862 Approve (인라인 1건) / TC PR #4603 Approve / private-ex #5312 리뷰 없음

> **TL;DR** (Non-blocking): merge-base 빌드에서 틀리던 TC와 추가 시나리오(OWNER TO, PROMOTE, MODIFY, REVERSE, 병렬 인덱스 스캔)가 head 빌드에서 모두 정답이고, 막을 결함은 없습니다. 남은 것은 OOM 경로 double free 1건이며, TLA+ 단계는 사용자 요청으로 건너뛰었습니다.

## Summary

- **변경 요약**: 함수 인덱스를 다시 컴파일할 때 `fi_domain` 의 DESC 방향을 살리고, 새 파티션 제약은 부모 제약의 `attributes` / `asc_desc` 를 그대로 복사한다.
- **주요 이슈**: 없음 (OOM 경로 double free 1건, Non-blocking)
- **확인 필요 사항**: 없음

---

## Findings

### Non-blocking (should consider)

- `src/query/execute_schema.c:16230-16235` -- `constr` 경로에서 `fi_info` 를 먼저 해제(`free_and_init (fi_info)`, 16209행)하고 `constr->func_index_info` 는 그대로 두므로, 새로 생긴 `tp_domain_copy` 실패 경로로 `goto error` 하면 `constr->func_index_info` 가 해제된 포인터로 남는다 -> 호출자(`do_recreate_renamed_class_indexes` 의 `error_exit`, `au_change_class_owner_including_partitions` 의 `end`)가 `sm_free_constraint_info` 로 한 번 더 해제한다(double free). OOM 에서만 열리고, 같은 모양의 기존 경로 둘(16219, 16245행)도 같다. 16209행 뒤에 `constr->func_index_info = NULL;` 한 줄이면 세 경로가 함께 닫힌다.

## JIRA -> Engine PR

| 항목 | PR 상태 | 판정 |
|---|---|---|
| Expected: Q1/Q2 가 비분할 사본과 같은 수 | TC Case 1, CI run 47052322485 ok. merge-base 빌드는 0행 | 충족 |
| Expected: 부모, 파티션 모두 함수 키 DESC | TC Case 8, adhoc X1~X4 카탈로그 | 충족 |
| NL inner, 병렬 인덱스 스캔 assert 제거 | TC Case 7 + adhoc X5: merge-base 는 `domain_unresolved_error` assert core, head 는 trace에 `parallel workers` 줄과 정답 | 충족 |
| 수정 1: `do_recreate_func_index_constr` 방향 유지 | 사본(`tp_domain_copy`) -> `tp_domain_cache`, 공유 domain 제자리 변경 없음 | 충족 |
| 수정 2: 부모 `attributes` / `asc_desc` 복사 | 구현. REVERSE 는 카탈로그 로드 시 `asc_desc` 가 1로 고정되므로(`class_object.c` 3316-3320행) 이전과 같음, adhoc X4 확인 | 충족 |
| 수정 3: `classobj_find_cons_index2_col_type_list` 삭제 | 다른 참조 없음(rg) | 충족 |
| ADD PARTITION 뒤 2인자 함수 인덱스 INSERT 실패 | TC Case 6 | 충족 |

design.md / test.md 첨부는 없다(JIRA 본문에 원인, 수정, 검증이 있음).

## TC PRs

| 시나리오 | 근거 | 판정 |
|---|---|---|
| =, >=, between, <, ORDER BY LIMIT (range) | #4603 Case 1, 2 | 통과 |
| ADD / REORGANIZE PARTITION, 뒤늦은 PARTITION BY | Case 3, 4 | 통과 |
| RENAME / LIKE / CHANGE 뒤 방향 | Case 5 | 통과 |
| 2인자 함수 + ADD PARTITION + INSERT | Case 6 | 통과 |
| NL inner | Case 7 | 통과 |
| 병렬 인덱스 스캔 | #4603 본문에 "병렬 케이스 없음"으로만 언급 | 부분 (기존 리뷰에서 요청됨) |
| OWNER TO / PROMOTE / MODIFY 뒤 방향 | TC 없음, adhoc X1~X3 로만 확인 | 부분 (기존 리뷰에서 요청됨) |
| hash / list 분할, PREPARE, UPDATE/DELETE | 엔진 PR 본문 배터리에만 있음 | 부분 |

머리 주석에 `;` 없음, 모든 case 에 answer 있음, `.answer_cci` 불필요(sql_by_cci 통과). 빠진 시나리오와 `--@queryplan` 요청은 soheejung-cs 리뷰(8989fca78)가 이미 남겼고 답이 없다. 판정: 부분, 새 코멘트는 그 스레드와 겹친다.

## TLA+ Verification

판정: 건너뜀(사용자 요청 "tla 없이"). 실행 문장이 바뀌는 DDL 변경이라 Step 3d 면제 대상은 아니다. grill 에서 사용자가 TLA+ 없이 Approve 로 정했다.

## Runtime Verification

- CI: run 46582414692(head c9e13fa, TC f192f83) 전 suite 통과, rerun 47052322485(head c9e13fa, TC 8989fca78, optdebug) sql / sql_by_cci 187건 통과, `cbrd_28451` 포함.
- 로컬 `just ctp sql`, adhoc tree(TC 8989fca78 + `_99_review_adhoc`), CI optdebug tarball:
  - merge-base f729ca4 (libcubrid `72fc5c0d`): `cbrd_28451` answer 와 137줄 다름, core 2개(`domain_unresolved_error` assert). X1/X3 함수 키 ASC, X2 promote 뒤 남은 파티션 인덱스 0행, X4 `i_xasc` / `i_xmix` 새 파티션 방향 밀림과 0행, X5 병렬 질의 `Error:-21019` 뒤 서버 core.
  - head c9e13fa (libcubrid `150e8346`): `cbrd_28451` OK. X1~X5 카탈로그 부모, 파티션 모두 DESC, 모든 인덱스 질의가 twin(비분할, 인덱스 없음)과 count/sum/min/max 일치. X5 는 trace 에 `parallel workers` 줄(CTP 가 숫자를 가림), 200000행 2파티션.
- 증거: `.git_ignored_dir/scratch/pr8862/evidence/`. 메모리 검사(`use_system_malloc`)와 release 빌드 실행은 하지 않았다.

## Existing Comments

| 위치 | 작성자 | 내용 | 상태 |
|---|---|---|---|
| `execute_schema.c:16234` | greptile-apps | `tp_domain_copy` 실패 시 `fi_info_ws` 의 `expr_str` / `expr_stream` 누수, `sm_free_function_index_info` 추가 제안 | 답 없음. 사실이며 OOM 경로 한정 |
| #4603 리뷰 | soheejung-cs | 병렬, OWNER TO / PROMOTE / MODIFY case, `--@queryplan` 요청 | 답 없음 |
