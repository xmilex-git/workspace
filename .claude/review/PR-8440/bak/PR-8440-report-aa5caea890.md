# PR #8440 코드 리뷰 보고서 (4차)

**PR:** [CUBRID/cubrid#8440](https://github.com/CUBRID/cubrid/pull/8440)
**제목:** [CBRD-27351] Share one materialization when the same view is referenced multiple times in a query
**작성자:** jihyekim-0
**HEAD SHA:** `aa5caea89065a0823498a26be4dfeee7d5464926` (develop merge-base `ba4bddb8d46e7008abf6b32424124ed770e60acb`, 17 files +1725/-7; 3차 `14b4f25b52` 이후 6커밋 증분)
**JIRA:** [CBRD-27351](https://jira.cubrid.org/browse/CBRD-27351) (Improve Function/Performance, Analysis) / 연관: [CBRD-28390](https://jira.cubrid.org/browse/CBRD-28390) (Correct Error, Open)
**TC PR:** [CUBRID/cubrid-testcases#4075](https://github.com/CUBRID/cubrid-testcases/pull/4075) (`tc/pr-8440` `750395e3da`, OPEN) / [CUBRID/cubrid-testcases-private-ex#4781](https://github.com/CUBRID/cubrid-testcases-private-ex/pull/4781) (`tc/pr-8440` `7e1bbe567b`, OPEN)
**리뷰 일시:** 2026-11-30 (3차 11-26 보고서/코멘트는 `bak/`로 이동)
**리뷰 결정:** 엔진 PR #8440 `REQUEST_CHANGES` (`6104279561`, F1 Blocking + F2 Non-blocking + CI/미답변 스레드 확인 요청), TC PR #4075 `COMMENT` (`6104279653`, F1/F2 회귀 TC 추가 요청), Private TC PR #4781 `APPROVE` (`6104279715`) -- 사용자 요청에 따라 확인 없이 게시 완료

> **TL;DR** (Blocking): `98277d3397`..`aa5caea890` 사후 묶기 및 XASL 시점 producer 분리 재설계로 3차 리뷰의 `QUERY_CACHE` 부질의 크래시, `COUNT(*)` 크래시, `sizeof(PT_NODE)` +8B 증가가 모두 해소되었다. 그러나 `PT_TYPE_OBJECT` 사용자 컬럼을 첫 컬럼으로 뽑는 뷰에 analytic 함수가 함께 있으면 `mq_share_analytic_keys_pre ()`와 `mq_update_analytic_pos ()`가 암묵적 OID로 오인해 정렬 키가 한 칸 밀리며, 그 결과 조용한 오답(`1:4,2:3,3:2,4:1`) 또는 `Semantic: N in sort spec is out of range` 에러가 발생한다(F1).

## Summary

- **변경 요약**: 뷰 변환이 끝난 뒤(`mq_share_view_results ()`) 파생 테이블을 select 목록 없이 비교해 같은 본문 참조들을 `PT_SHARE_GROUP`으로 묶고, XASL 생성 시점(`pt_make_share_producers ()`)에 공유 producer를 한 번만 만들어 최상위 `CTE_PROC`으로 올린다. `PT_QUERY_INFO`의 `share_groups` 포인터를 `has_share_groups` 1비트로 줄여 `sizeof(PT_NODE)`를 develop과 같은 520B로 되돌렸고, `PREPARE` 플랜 캐시 키 등록과 `ACCESS_SPEC_FLAG_SHARED_VIEW_READER` 검증 assert를 추가했다.
- **주요 이슈**: (1) 사용자 `PT_TYPE_OBJECT` 첫 컬럼 + analytic 함수 조합에서 `mq_share_analytic_keys_pre ()`(`18180`)와 `mq_update_analytic_pos ()`(`17499`, `17522`)가 `pos -= 1`을 건너뛰어 오답 또는 의미 에러를 낸다(F1, Blocking). (2) `mq_share_text_drop_lists ()`(`17927`)가 `sort->info.sort_spec.expr = item;` 대입 때 `item->next`를 끊지 않아, `ORDER BY` 뷰의 select 목록 뒤쪽 자동 파라미터 상수/부질의가 호스트 변수 비교에 섞여 공유가 빠진다(F2, Non-blocking).
- **확인 필요 사항**: CI(`46291869947`) `test_shell` 24번 shard의 무관한 `cbrd_23338_monetary.sh` 실패 재실행 확인, 미답변 상태인 `soheejung-cs`의 `px_scan_task.cpp:681` 스레드(`r4705544713`) 처리 방향 회신.

---

## Findings

### Blocking (must fix)

1. **[F1] 사용자 `PT_TYPE_OBJECT` 첫 컬럼 + analytic 함수 -> 조용한 오답 또는 `Semantic: N in sort spec is out of range`** (`src/parser/view_transform.c:18180`, `18373`, `18438`, `17499`, `17522`)
   `mq_rewrite_vclass_spec_as_derived ()`(`view_transform.c:7092`, `7134`)는 뷰를 파생 테이블로 바꿀 때 암묵적 OID 컬럼을 이미 제거하므로, `mq_share_make_producer ()`가 다루는 `old_list`와 `member_list`의 analytic 정렬 키 위치는 항상 1-based이다. 그런데 `aa5caea890`에서 추가한 `mq_share_analytic_keys_pre ()`(`18180`)와 여기서 호출하는 `mq_update_analytic_pos ()`(`17499`, `17522`; 호출부 `18373`, `18438`)가 `type_enum == PT_TYPE_OBJECT`인 첫 컬럼을 암묵적 OID로 가정하고 `pos -= 1`을 건너뛴다. 그 결과 `DONT_REUSE_OID` 클래스 타입 컬럼을 첫 컬럼으로 선택하는 뷰에 `row_number() over (order by k)` 같은 analytic 함수가 함께 있으면 모든 정렬 키 위치가 +1 밀린다. CS optdebug A/B 검증에서 `v_obj_an(obj, k, x, rn)`의 `v1=(obj,k,x)` / `v2=(k,rn)` 질의(`P1B`)는 develop(`ba4bddb8d4`)이 `98, '1:1,2:2,3:3,4:4'`를 반환하는 반면 HEAD(`aa5caea890`)는 `x` 기준 역순인 `98, '1:4,2:3,3:2,4:1'`로 조용한 오답을 냈다(`LIMIT` 뷰 `P1F`, `old_list`/`member_list` 양쪽 `P7_1_explicit`/`P7_2_explicit` 모두 `1234 -> 4321` 오답; `v1=(obj,k)`/`v2=(rn)` `P1A`와 `PARTITION BY obj` `P7_7`은 `Semantic: 2/4 in sort spec is out of range` 에러). `mq_share_analytic_keys_pre ()`는 조건 없이 `pos -= 1`로 두고, `mq_update_analytic_pos ()`에 암묵적 OID 건너뛰기 여부를 인자로 넘겨 `mq_share_make_producer ()`에서는 사용자 `PT_TYPE_OBJECT` 컬럼을 건너뛰지 않도록 수정해야 한다.

### Non-blocking (should consider)

1. **[F2] `mq_share_text_drop_lists ()`의 `item->next` 잔존 -> `ORDER BY` 뷰 공유 누락** (`src/parser/view_transform.c:17927`)
   `mq_share_text_drop_lists ()`는 `ORDER BY` 위치 키를 select 식 노드 하나로 치환한 뒤 `select.list`를 NULL로 비워 본문만 비교하도록 준비한다. 그런데 `sort->info.sort_spec.expr = item;`이 `item->next`를 끊지 않은 채 대입하므로 `pt_apply_sort_spec ()`의 `PT_APPLY_WALK`가 버려진 `select.list` 뒤쪽 컬럼까지 계속 순회한다. 그 결과 select 목록 뒤쪽 컬럼에 자동 파라미터로 바뀐 상수나 스칼라 부질의가 있으면 참조마다 `mq_share_text_hvars_pre ()`가 수집하는 호스트 변수 개수와 번호가 달라져 공유가 빠진다(`aa5caea890` optdebug CS `T3A`/`T3B`에서 `v_ob_hv` `ORDER BY 1 DESC LIMIT 10` 두 참조가 동일 본문인데도 `SHOW TRACE`에 `CTE`가 없고 뷰가 2회 실행됨). 같은 루프 뒤의 `pt_get_node_from_list ()` 조회를 깨지 않으면서 `next`를 끊으려면 `parser_copy_tree (parser, item)`으로 복사해 대입하는 편이 안전하다.

### Questions for the author

1. **CI `test_shell` 24번 shard 실패 재실행**: run `46291869947`의 `cbrd_23338_monetary.sh` 실패는 `loaddb -C` 쪽 무관한 실패로 보이나, 다음 push 또는 재실행으로 `test_shell` 전체 통과를 확인해 줄 수 있는지.
2. **미답변 스레드 처리 방향**: `src/query/parallel/px_scan/px_scan_task.cpp:681`(`r4705544713`)에서 `soheejung-cs`가 짚은 develop 기원 NULL 방어 및 `m_scan_func_ptr` 누수를 이 PR에 포함할지 별도 JIRA로 분리할지.

## JIRA -> Engine PR

| 기준 (출처) | 근거 (`aa5caea890` vs `ba4bddb8d4`) | 판정 |
|---|---|---|
| 같은 뷰 다중 참조 1회 구체화 및 결과 불변 (`CBRD-27351`) | CI `test_sql` 17,937건 통과, 3차 `QUERY_CACHE`/`COUNT(*)` 크래시 해소, `PT_TYPE_OBJECT` 첫 컬럼 + analytic 오답/의미에러(F1) 및 `ORDER BY` 공유 누락(F2) 발견 | 미충족 |
| pushdown/비결정/부질의 결과캐시 분리 (`CBRD-27351`) | `QUERY_CACHE` 부질의 분리(`cbrd_27351.sh` CI shard 13 통과 + 라이브 CS 재현 통과), `PREPARE` DML/트리거 일치, `MALLOC_CHECK_=3` 무이상 | 충족 |
| 병렬 스캔 worker의 CTE 오답 수정 (`CBRD-28390`) | `T10` 비폴딩 `UNION ALL` 우측 `WITH` CTE + `PARALLEL(4)`: develop `0, NULL` -> HEAD `200000, 9599502` (`parallel workers: 4`) | 충족 |

**판정: 미충족 (F1 Blocking 수정 필요)**

## TC PRs

| 시나리오 | 근거 (`#4075` `750395e3da`, `#4781` `7e1bbe567b`) | 판정 |
|---|---|---|
| SQL 공유/비공유/회귀(`R1~R14`, `S23`, `N10`) 및 `CBRD-28390` | `#4075` 6개 `.sql` + 7개 `.answer` 짝 일치, CI `46291869947` `test_sql` 17,937건 `fail=0` | 통과 |
| F1 (`PT_TYPE_OBJECT` + analytic) / F2 (`ORDER BY` + select 부질의 상수) | `#4075` `R14`는 정수 컬럼만 다루어 F1/F2 회귀 케이스 부재 (`#4075` 리뷰 `6104279653`로 추가 요청) | 누락 |
| `QUERY_CACHE` 결과 캐시 활성화 shell TC (`CBRD-27351`) | `#4781` `shell/_40_guava/cbrd_27351/cases/cbrd_27351.sh` (`0 5050`, `RESULT CACHE`, `RECOMPILE`, core/assert 0건), CI shard 13 PASS (`6.155s`), `APPROVE` (`6104279715`) | 통과 |

**판정: `#4781` 승인 완료, `#4075`는 엔진 F1/F2 수정 후 회귀 TC 보완 필요**

## TLA+ Verification

- **판정: 실패 (PR head 결함 확인)** -- [ShareGroupProducer/MAP.md](file:///home/cubrid/dev/workspace/.claude/review/PR-8440/tla/share-group-producer/MAP.md) ([ShareGroupProducer.tla](file:///home/cubrid/dev/workspace/.claude/review/PR-8440/tla/share-group-producer/ShareGroupProducer.tla), [ShareGroupProducerTrace.tla](file:///home/cubrid/dev/workspace/.claude/review/PR-8440/tla/share-group-producer/ShareGroupProducerTrace.tla))
  - **Claims**: C1 `NoAnalyticKeyShift`(F1), C2 `NoDroppedTailLeak`(F2), C3 `CollectionCleanAfterGen`, C4 `ReaderMatchesProducerAfterRun`. `Mutant="fix"` (`NM=2 NC=2`, `30420/27040`, `depth=8`, `2s`, `dead-expr-lines=99,100,101` 설명 완료), `scale-3m` (`NM=3 NC=2`, `1423656/1265472`, `depth=8`, `19s`), `apalache-ind` (`8s`) 모두 통과.
  - **Mutants / Witnesses**: mutant 6종(`mutant-obj-analytic`, `mutant-orderby-tail`, `mutant-no-release`, `mutant-no-dissolve`, `mutant-no-cte-first`, `mutant-bad-pos-map`)과 witness 2종(`witness-shared-obj-analytic`, `witness-dissolved-single`) 모두 기대 위반 검출 (`8/8 PASS`).
  - **Trace validation**: `aa5caea890` additive 계측 optdebug 빌드(`CUBRID 11.5.0.3158-aa5caea`, `libcubridsa.so.11.5` sha256 `517eb008...`)의 실측 로그 3종(`traces/{ok,f1_obj_analytic,f2_orderby_tail}.log`)과 역순 오염 로그(`traces/bad_order.log`) 4개 cfg(`witness-trace-ok` `5613/5613`, `witness-trace-f1` `5711/5711`, `witness-trace-f2` `7440/7440`, `reject-bad-order` `3380/3380`) 모두 `PASS`.
  - **반례 분류**: `ShareGroupProducer.cfg` (`Mutant="head"`, P9)가 `FAIL expect=[pass] got=[violation NoDroppedTailLeak] states=4736/4736 depth=2`로 PR head의 F2/F1 결함(라이브 CS 오답/의미에러/공유누락 재현 완료)을 확인함. 최종 실행(`share-group-producer-20261130-034634-555760`): `RESULT: FAILED (1)` (`15/16 PASS`).
- **기존 모델 재검증 (통과)**: [PxScanCteClone/MAP.md](file:///home/cubrid/dev/workspace/.claude/review/PR-8440/tla/px-scan-cte-clone/MAP.md) (`px-scan-cte-clone-20261130-033726-499579`) `RESULT: OK` (`14/14 PASS`).

## Runtime Verification

- **재사용 CI 증거 (`gha-ci` run `46291869947`, `aa5caea890` + `#4075` `750395e3da` + `#4781` `7e1bbe567b`)**:
  - `build (debug)`, `build (release)`, `test_medium`, `test_sql_by_cci`, `test_sql` (17,937건, `fail=0`), 정적 게이트(`license`, `pr-style`, `code-style`, `cppcheck`, `memory-monitor-check`, `Greptile Review`): 모두 `SUCCESS`.
  - `test_shell` (3,732건): 1건 실패(`shard 24` `cbrd_23338_monetary.sh` case 7 `loaddb -C` monetary syntax error -- 뷰 공유와 무관). PR 추가 TC `cbrd_27351.sh`는 `shard 13`에서 `PASS` (`6.155s`). `TC Merge Gate`는 TC PR OPEN 상태로 `FAILURE`.
- **신규 라이브 CS optdebug A/B 프로브**:
  - **빌드**: BASE `ba4bddb8d4` (`11.5.0.3121`, `libcubrid.so.11.5` sha256 `7e7ee9be...`) vs HEAD `aa5caea890` (`11.5.0.3158`, `libcubrid.so.11.5` sha256 `8e2abdc8...`).
  - **F1 재현**: `P1B`/`P1F` (`98, '1:1,2:2,3:3,4:4'` -> `98, '1:4,2:3,3:2,4:1'`), `P7_1_explicit`/`P7_2_explicit` (`1234` -> `4321`), `P1A`/`P1D`/`P7_7` (`Semantic: 2/4 in sort spec is out of range`).
  - **F2 재현**: `T3A`/`T3B` (`v_ob_hv` `ORDER BY 1 DESC LIMIT 10` + select-list 스칼라 부질의 -> `SHOW TRACE`에 `CTE` 미출력, 2회 실행).
  - **회귀/메모리 점검**: R3 F1/F3, `PREPARE`(멀티테이블 `DELETE`/트리거 `UPDATE`/`MERGE`), `WITH RECURSIVE`, `CONNECT BY`, `ROLLUP`, `PERCENTILE_CONT`, `T10` `UNION ALL` 우측 `WITH` CTE + `PARALLEL(4)`(`200000, 9599502`) 모두 일치; `use_system_malloc=yes` + `MALLOC_CHECK_=3 MALLOC_PERTURB_=165` CS 실행 `rc=0`, server assert/abort/core 0건.

## Existing Comments

작성자(`jihyekim-0`) 답글이 없는 top-level 코멘트 1건 (총 스레드 25건 중 24건 답글 완료, 5건 resolved):

| 작성자 | 위치 / 코멘트 | 요지 |
|---|---|---|
| `soheejung-cs` | `px_scan_task.cpp:681` ([r4705544713](https://github.com/CUBRID/cubrid/pull/8440#discussion_r4705544713), 후속 [r4715739105](https://github.com/CUBRID/cubrid/pull/8440#discussion_r4715739105)) | develop 기원 worker NULL 방어 및 `m_scan_func_ptr` 누수를 이 PR에서 수정할지 별도 JIRA로 낼지 문의 |
