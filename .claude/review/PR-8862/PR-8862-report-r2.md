# PR #8862 코드 리뷰 보고서 (r2, 증분)

**PR:** [CUBRID/cubrid#8862](https://github.com/CUBRID/cubrid/pull/8862)
**제목:** [CBRD-28451] Keep the DESC direction of a function index key when the index is created again for a partition or a renamed, copied or altered table
**작성자:** HyunukLee
**HEAD SHA:** `6dabed9613` (develop merge-base `03d0e4e6f7`) / 지난 라운드 `c9e13fadbe` 이후 `87638c4933`(수정) + `6dabed9613`(develop 병합)
**JIRA:** CBRD-28451 (Correct Error, 본문 12-07 갱신: 메모리 부족 경로 항목 추가) / 연관: CBRD-24349
**TC PR:** CUBRID/cubrid-testcases#4603 (`tc/pr-8862` `b560148034`, 지난 라운드 `8989fca78` 이후 develop 병합 + Case 9/10) / cubrid-testcases-private-ex#5312 (`dcbf92f154`, 변경 없는 draft)
**리뷰 일시:** 2026-12-07
**리뷰 결정:** 엔진 PR #8862 Approve(`6dabed9613`, 인라인 없음) / TC PR #4603 Approve(`b560148034`) / private-ex #5312 리뷰 없음 (2026-12-07 확인 요청 Q1~Q4, 근거는 정적 확인과 로컬 실행)

> **TL;DR** (Non-blocking): 지난 라운드 인라인(OOM 경로 double free)과 greptile 누수 지적이 `87638c4933` 의 3줄로 닫혔고, PR 의 net diff 는 이 3줄 말고는 `c9e13fadbe` 와 같습니다. TC 에 새로 들어온 Case 9(병렬 인덱스 스캔)와 Case 10(OWNER TO, PROMOTE, MODIFY)은 merge-base 빌드에서 assert 와 방향 밀림으로 실패하고 head 빌드에서 통과합니다. 새 지적은 없습니다.

## Summary

- **변경 요약**: `do_recreate_func_index_constr` 실패 경로 3줄(포인터 NULL, `sm_free_function_index_info` 두 곳), TC 에 Case 9/10 과 `--@queryplan` 5곳
- **주요 이슈**: 없음
- **확인 필요 사항**: 없음

---

## Findings

없음

## JIRA -> Engine PR

지난 라운드 표(Expected 3행, 수정 1~3, ADD PARTITION 2인자 함수)는 net diff 가 OOM 3줄만 달라 판정을 그대로 둔다. 아래는 이번에 바뀐 행이다.

| 항목 | PR 상태 | 판정 |
|---|---|---|
| JIRA 수정 항목(12-07 추가): 해제 뒤 `constr->func_index_info` NULL, `tp_domain_copy` / `malloc` 실패 때 `expr_str` / `expr_stream` 해제 | `87638c4933`. 호출처 7곳의 에러 경로가 모두 `sm_free_constraint_info`(NULL 이면 건너뜀) 또는 필드가 비워진 `new_func_index_info` 해제로 끝남. 같은 짝(`sm_free_function_index_info` + `db_ws_free`)이 `pt_node_to_function_index` 의 `error_exit` 에 이미 있음. 이 시점 `fi_domain` 은 `tp_domain_cache` 결과라 `tp_domain_free` 가 건드리지 않음 | 충족 |
| Expected: 병렬 인덱스 스캔 assert 제거 | TC Case 9: merge-base assert, head 통과(아래 Runtime) | 충족 |

## TC PRs

| 시나리오 | 근거 | 판정 |
|---|---|---|
| 병렬 인덱스 스캔 | #4603 Case 9: 4만 행 두 파티션, `parallel(4)` + `no_parallel_scan` 짝 + 비분할 twin, trace 의 `parallel workers` 줄이 answer 에 고정됨 | 통과 (지난 라운드 부분) |
| OWNER TO / PROMOTE / MODIFY 뒤 방향 | #4603 Case 10: `db_index_key` 부모, 파티션 방향 + 조회 twin | 통과 (지난 라운드 부분) |
| hint 적용 표시 | Case 1, 3, 4 첫 인덱스 질의와 Case 7 두 NL 질의에 `--@queryplan`(cost, card 는 `?`) | 통과 |
| hash / list 분할, PREPARE, UPDATE/DELETE | 엔진 PR 본문 배터리에만 있음 | 부분 (지난 라운드와 같음, 앞선 리뷰 요청에 없던 항목) |

머리 주석과 `--` 주석에 `;` 없음, 새 case 의 answer 있음. soheejung-cs 와 지난 라운드가 요청한 병렬, OWNER TO, PROMOTE, MODIFY, `--@queryplan` 이 모두 들어왔다. `.answer_cci` 는 없고 PR 본문은 CCI 출력이 `.answer` 와 같다고 적었다. 판정: 통과.

## TLA+ Verification

판정: 해당 없음. diff 는 `execute_schema.c` 의 `do_recreate_func_index_constr` / `do_create_partition_constraint` 와 `class_object.c` 의 함수 삭제뿐이고, 모두 `{sa,cs}`(클라이언트 쪽 스키마 코드)에서 한 문장 안의 함수 인덱스 도메인 방향과 실패 경로 해제를 바꾼다. latch, lock, 서버 공유 상태는 바뀌지 않는다.

## Runtime Verification

- 로컬 `just ctp sql`, adhoc tree(TC `b560148034` 의 case 를 나눔), CI optdebug tarball:
  - merge-base `03d0e4e6f7` (libcubrid `d314aeb9`): Case 9 단독은 `domain_rules.c:2826 domain_unresolved_error` assert 3번(병렬 워커마다) + core 1개로 서버가 내려감. Case 10 단독은 answer 와 20줄 다름(함수 키 ASC 9행, 남은 분할 테이블 `ppr` 조회 0행, twin 655행).
  - head `6dabed9613` (libcubrid `e44ae452`): TC `b560148034` 를 answer 그대로 돌려 PASSED 1/1, core 0, `parallel workers` 줄 있음.
- OOM 실패 경로는 코드로만 확인했다(작성자는 gdb 주입으로 확인). 메모리 검사(`use_system_malloc`)와 release 빌드 실행은 하지 않았다.
- 증거: `.git_ignored_dir/scratch/pr8862/r2/` (`base-r2c10.result`, `head-r2full.result`, 실행 로그).

## Existing Comments

| 위치 | 작성자 | 내용 | 상태 |
|---|---|---|---|
| `execute_schema.c:16230` (지난 라운드 인라인) | xmilex-git | OOM 경로 double free | 작성자 답변, `87638c4933` 로 반영 확인 |
| `execute_schema.c:16234` | greptile-apps | `tp_domain_copy` 실패 때 `expr_str` / `expr_stream` 누수 | 작성자 답변, `87638c4933` 로 반영 확인 |
