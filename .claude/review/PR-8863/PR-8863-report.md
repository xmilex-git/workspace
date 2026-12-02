# PR #8863 코드 리뷰 보고서

**PR:** [CUBRID/cubrid#8863](https://github.com/CUBRID/cubrid/pull/8863)
**제목:** [CBRD-28345] Hash join writes both inputs and its result to temporary list files (TPC-H Q9 forced to hash joins: 8.35G -> 16.31G instructions)
**작성자:** xmilex-git
**HEAD SHA:** `5fa02e7204a29b7ec47898a691629aefa4b9df12` (develop merge-base `753d46afbf25669693f1959af5080bbff7bac7a6`, 선행 9커밋 중 `src/parser/xasl_generation.c` 2커밋은 비충돌)
**JIRA:** CBRD-28345 (Improve Function/Performance, Analysis, target: guava) / 연관: CBRD-27659 (Won't Do)
**TC PR:** [CUBRID/cubrid-testcases#4605](https://github.com/CUBRID/cubrid-testcases/pull/4605) (draft, `tc/pr-8863` `379a5a3bc0`, 92파일) / [CUBRID/cubrid-testcases-private-ex#5313](https://github.com/CUBRID/cubrid-testcases-private-ex/pull/5313) (draft, `tc/pr-8863` `64b2751853`, 22파일)
**리뷰 일시:** 2026-12-01
**리뷰 결정:** grill 대기 중 (권고: 엔진 PR Request Changes / 공개 TC PR #4605 Request Changes / 비공개 TC PR #5313 Comment)

> **TL;DR** (Blocking): 기존 `HASHJOIN_PROC`를 스트리밍 `HASHBUILD_PROC` + `TARGET_HASH_PROBE` 파이프라인으로 교체하고 중첩 `HASHBUILD_PROC` 병렬 Phase 2까지 확장한 변경(43파일, +10,678/-12,543)이다. 그러나 `expr_batch` 런타임 필터(RTF)가 복합 키 내 로컬 비-`TYPE_ATTR_ID` 컬럼(`TYPE_OID`, `TYPE_SHARED_ATTR_ID`, `TYPE_CLASS_ATTR_ID`, `TYPE_CLASSOID`)을 외부 스테이지 키로 오분류해 일치하는 모든 행을 0건으로 탈락시키는 사일런트 오답 결함이 HEAD `5fa02e7204`에서 재현되며, CI `sql`/`sql_by_cci`/`shell`과 draft 상태인 두 TC PR 확인이 남아 있다.

## Summary

- **변경 요약**: `XASL`(실행 계획 트리)의 해시 조인을 `HASHBUILD_PROC`(해시 테이블 빌드 전용 노드)와 `TARGET_HASH_PROBE`(스캔 체인 내 해시 프로브 단계)로 분리해 인메모리 경로의 임시 리스트 파일 쓰기를 없애고, Blocked Bloom `RTF`(프로브 스캔 조기 탈락 필터), 동적 하이브리드 스필 및 중첩 빌드 병렬 Phase 2, 적응형 직렬->병렬 프로브 교환 큐를 추가했다.
- **주요 이슈**: (1) `expr_batch`(페이지 단위 배치 표현식 필터)의 `eb_build_rtf_leaf`가 `TYPE_ATTR_ID`와 `TYPE_OID`/`TYPE_SHARED_ATTR_ID` 복합 조인 키를 `EB_RTF_KEY_OUTER_VAL`로 오분류해 CS `optdebug`(어서트 활성 최적화 빌드) `5fa02e7204`에서 100건/500건 결과를 0건으로 반환한다. (2) 공개 TC PR #4605의 `cbrd_28345_runtime_filter.sql` Case 8은 단일 OID 키만 검사해 이 결함을 놓쳤고, 두 TC PR이 아직 draft 상태여서 `TC Merge Gate`가 실패한다.
- **확인 필요 사항**: PR 본문의 "프로토콜은 바뀌지 않습니다" 문구와 XASL 직렬화 포맷 변경(`HASHBUILD_PROC`, `TARGET_HASH_PROBE`)의 정합성, Greptile이 지적한 `hjoin_p2_px_collect_pages` 등 `std::vector` `bad_alloc` 처리 방향.

---

## Findings

### Blocking (must fix)

1. **`expr_batch` Blocked Bloom RTF가 복합 조인 키의 로컬 비-`TYPE_ATTR_ID` 컬럼을 외부 키로 오분류해 0건 사일런트 오답 발생** (`src/query/expr_batch.c:2358-2371`, `src/query/expr_batch.c:1204`, `src/query/expr_batch.c:5443-5474`, `src/query/query_hash_join.c:981`)
   - `hjoin_find_rtf_target_stage`는 `val_list`(스캔 단계의 런타임 컬럼 값 슬롯 목록)에 속한 모든 `TYPE_CONSTANT` 프로브 키(`TYPE_OID`, `TYPE_SHARED_ATTR_ID`, `TYPE_CLASS_ATTR_ID`, `TYPE_CLASSOID` 포함)를 타깃 스테이지에 연결하지만, `eb_build_slot_map`은 `TYPE_ATTR_ID`만 `b->slots`에 등록한다.
   - `eb_build_rtf_leaf`는 `eb_slot_lookup`이 실패한 키를 소유 스테이지 확인 없이 `EB_RTF_KEY_OUTER_VAL`(`rk->outer_val = e->key_vals[k]`)로 분류하므로, 복합 키에 일반 `TYPE_ATTR_ID`가 1개 이상 섞이면(`local_keys >= 1`) 배치 RTF가 설치되고 `eb_rtf_kid`가 청크 디코딩 전에 미초기화/이전 `val_list` 슬롯을 읽어 모든 비-UNK 행을 탈락시킨다.
   - CS `optdebug` `5fa02e7204`에서 `t_sh_p(id INT, s INT SHARED 42)`와 `t_oid(id INT) DONT_REUSE_OID` 복합 조인(`WHERE a.id = b.id AND a.s = b.s`, `WHERE a.id = b.id AND a = b`, `WHERE a.id = b.id AND a = b.obj`)을 실행해 develop `753d46afbf` 및 `USE_NL` 기준(100건/500건) 대비 0건(`RUNTIME FILTER dropped: 500`) 오답을 재현했으며, `ExprBatchRtfClassify.head-hole.cfg` 반례로도 확인했다.
   - 수정: `hjoin_find_rtf_target_stage`에서 `key_depths[k] < target_depth`로 `key_is_outer[k]`를 기록해 `eb_build_rtf_leaf`가 비외부 미등록 키를 거부(행 경로 `hjoin_rtf_list_pass_row` 폴백)하도록 수정하고, 공개 TC PR #4605 `cbrd_28345_runtime_filter.sql`에 복합 `TYPE_OID`/`TYPE_SHARED_ATTR_ID` + 일반 컬럼 케이스를 추가한다.

### Non-blocking (should consider)

1. **`xts_pack_hash_probe_keys` / `xts_sizeof_hash_probe_keys`의 NULL `pnode` 역참조 위험** (`src/query/xasl_to_stream.c:7898,7936`, `src/query/stream_to_xasl.c:4057-4067`): `xts_resolve_hash_probe_key_pair`가 `pnode == NULL`로 `false`를 반환한 직후 `for` 증감식 `pnode = pnode->next`가 실행된다. `pnode = (pnode != NULL) ? pnode->next : NULL`로 가드하고, `stx_build_hash_probe_spec_type`에서도 `TP_DOMAIN_TYPE` 호출 전 `kd->probe_dom`/`kd->build_dom` NULL 검사를 두는 편이 안전하다.
2. **`expr_batch` 문자열 정밀도 `short` 비교 트랩** (`src/query/expr_batch.c:1113,2515`): `plan->vsrc[vec].precision`은 16비트 부호 `short`인데 `CHAR`/`VARCHAR`의 `int target_dom->precision`과 비교한다. 현재는 `domain_resolve_hash_key`가 `MAX(p1, p2)`를 선택해 무해하지만, `VARCHAR(>32767)`이 음수로 래핑될 수 있어 `int`로 맞추거나 `target_dom->precision` 비교 전 타입 폭을 일치시키는 편이 안전하다.
3. **삭제된 디렉터리 참조 잔존 (`src/query/AGENTS.md:19,38`)**: 이 PR에서 제거한 `parallel/px_hash_join/` 경로가 `src/query/AGENTS.md` 표에 남아 있다.
4. **정적 함수 프로토타입 순서 위반 (`src/optimizer/plan_generation.c:83`)**: `qo_hjoin_should_swap`(2916행 정의)의 정적 선언이 뒤에 정의된 `gen_hashjoin`(3054행 정의, 81행 선언) 아래에 놓여 있다(Step 3b P8).
5. **중복 조건식 정리 (`src/query/scan_manager.c:9932`, `src/query/expr_batch.c:7187`)**: `scan_batch_keep_matches`가 `keep->has_rtf == (in->rtf_list != NULL) && in->rtf_list == NULL`을 검사해 `in->rtf_list != NULL`일 때 `expr_batch_plan_rebind_rtfs` 경로가 도달 불가한 중복 조건이 남아 있다.
6. **PR 본문 문구 불일치**: PR 본문에 "프로토콜은 바뀌지 않습니다"라고 적혀 있으나 `HASHJOIN_PROC` -> `HASHBUILD_PROC` 재정의 및 `TARGET_HASH_PROBE` 추가로 클라이언트-서버 XASL 바이너리 스트림 포맷이 변경된다(Greptile #4754736085 연관).

### Questions for the author

1. `test.md`에 미실행으로 남긴 오류/취소 경로(프로브 교환 큐 워커 예약 실패, 사용자 취소, Wave B2 오류, `hjoin_px_build_leader_append` 오류)는 이번 PR에서 별도 재현 없이 모델 검증과 기존 경로로 갈음할지, 아니면 추가 확인이 필요한지 확인 부탁드립니다.
2. Greptile(#4754736100)이 지적한 `hjoin_p2_px_collect_pages`, `extra_build_spill`, `page_matched`의 `std::vector` `std::bad_alloc` 미포착은 `hjoin_p2_px_try_start` 이후 워커가 대기 중인 상태에서 예외가 전파되면 `hjoin_p2_px_finish`를 건너뛰게 됩니다. `query_executor.c:1771`처럼 `try/catch (const std::bad_alloc &)`를 추가할 계획인지 확인 부탁드립니다.

## JIRA -> Engine PR

기준: JIRA `CBRD-28345` 본문과 첨부 `design.md`/`test.md`의 요구 항목이 엔진 PR #8863 HEAD `5fa02e7204`에 누락과 결함 없이 구현되었는지 확인한다.

| JIRA 요구 항목 | 엔진 PR 반영 위치 | 판정 |
|---|---|---|
| 스트리밍 `HASHBUILD_PROC` + `TARGET_HASH_PROBE` (인메모리 임시 리스트 0건) | `xasl.h`, `plan_generation.c`, `query_hash_join.{h,c}`, `query_executor.c` | 충족 |
| `INNER`/`LEFT`/`RIGHT`/`SEMI`/`ANTI` + 다단 해시 조인 체인 | `plan_generation.c:2916-3460`, `query_hash_join.c` | 충족 |
| 동적 하이브리드 스필 + 병렬 Phase 2 + 중첩 `HASHBUILD_PROC` 병렬 Phase 2 | `query_hash_join.c:2348-3288,5521-5910`, `px_scan_result_handler.cpp` | 충족 (TLA+ 23/23 + 런타임 확인) |
| Blocked Bloom RTF 푸시다운 + `expr_batch` 배치 통합 + 4096행 자동 해제 | `query_hash_join.c:949-1280`, `expr_batch.{h,c}`, `scan_manager.c` | 미충족 (Blocking #1 복합 비-`TYPE_ATTR_ID` 0건 오답) |
| 적응형 직렬->병렬 프로브 교환 큐 (`px_thread_safe_queue` 하드닝 포함) | `px_thread_safe_queue.{hpp,cpp}`, `query_hash_join.c:7529-7881` | 충족 (런타임 확인) |
| `XASL` 직렬화/복원, `query_dump` trace, 기존 `px_hash_join` 제거 | `xasl_to_stream.c`, `stream_to_xasl.c`, `query_dump.c`, 6파일 삭제 | 부분 충족 (Non-blocking #1, #3, #6) |

판정: Blocked Bloom RTF의 `expr_batch` 키 소유권 결함(Blocking #1)으로 미충족.

## TC PRs

기준: 엔진 PR의 새 실행 경로와 trace/계획 출력 변경을 공개(#4605) 및 비공개(#5313) TC PR이 빠짐없이 검증하고 머지 가능 상태인지 확인한다.

| 시나리오 (`test.md` 기준) | 공개 TC PR #4605 (draft) | 비공개 TC PR #5313 (draft) | 판정 |
|---|---|---|---|
| 기존 trace/계획 답안 갱신 (`sql` 72 + `sql_by_cci` 4 + `cbrd_27515` 12) | 72 `.answer` + 4 `.answer_cci` + 12 `.sql` 갱신 | 14 shell + 7 `.answer` + `ResourceProbe27772.java` | 부분 충족 (CI `sql`/`sql_by_cci`/`shell` 진행 중, 두 PR draft) |
| Blocked Bloom RTF 배치/폴백 (`cbrd_28345_runtime_filter.sql`) | Case 1-8 포함 (Case 8은 단일 OID 키만 테스트) | - | 미충족 (복합 `TYPE_OID`/`TYPE_SHARED_ATTR_ID` 누락) |
| 스필/병렬 Phase 2/교환 큐/중첩 `HASHBUILD_PROC` (`cbrd_28345_spill_exchange.sql`) | 신규 케이스 1건 포함 | shell 회귀 갱신 | 충족 (CI 완료 확인 필요) |

- TC 파일 검토: Round 1에서 지적된 `cbrd_23749.answer_cci` 누락과 신규 회귀 TC 부재는 #4605(`379a5a3bc0`, `cbrd_28345_{runtime_filter,spill_exchange}.sql`)와 #5313(`64b2751853`)에 반영되었다. 다만 #4605 `cbrd_28345_runtime_filter.sql`에 복합 비-`TYPE_ATTR_ID` 키 케이스 추가가 필요하며 두 TC PR 모두 draft 해제가 필요하다.
- 판정: 공개 TC PR #4605 Request Changes (복합 RTF 회귀 TC 추가 + draft 해제), 비공개 TC PR #5313 Comment (CI `test_shell` 완료 및 draft 해제 대기).

## TLA+ Verification

- 판정: **실패** (HEAD `5fa02e7204`의 `expr-batch-rtf-classify`에서 Blocking #1 반례 확인; 중첩 병렬 Phase 2 모델 `nested-hashbuild-phase2`는 통과)
- Spec 1: `.claude/review/PR-8863/tla/nested-hashbuild-phase2/` (기존 `docs/tla/CBRD-28345/MAP.md:208`이 미모델/미트레이스로 남긴 HEAD `5fa02e7204` 중첩 `HASHBUILD_PROC` 병렬 Phase 2 프로토콜)
  - Claims: C1 행 보존 및 파티션 배치(`NestedBuildExact`), C2 RTF 무결성(`NestedRtfComplete`), C3 워커 조인 후 변이(`NestedNoRace`), C4 스필 정리 및 오류 전파(`NestedCleanTeardown`, `NestedErrorHonored`), C5 메모리 예산 및 종료성(`NestedMemBounded`, `NestedFinishes`) -- 모두 통과.
  - Bounds: main `Workers={"w1","w2"}, NumParts=2, P1Pool={1,2}, P2Pool={3,4}, MemBudget=2` (13,211/7,181 states), scale-1 `Workers=3, P2Pool=3, MemBudget=3` (334,037/136,172 states), Apalache `IndInv` 통과(27s), 8 mutants(C1-C5 전부 사살), 5 witnesses.
  - Trace validation: HEAD `5fa02e7204` 순수 가산 계측(삭제 0행, 추가 102행, patch sha256 `ebe87ee0cd33...`, `libcubrid.so.11.5` sha256 `d3e7db1e827c...`) CS `optdebug`(`parallelism=2`, `64K`) 실행 4종(`spill-fast`, `mid-shrink`, `resident-ok`, `worker-error`) 수락 + 오염 2종(`reject-append-before-join`, `reject-end-after-abort`) 거부.
  - 최종 줄: `RESULT: OK` (23/23 cfgs).
- Spec 2: `.claude/review/PR-8863/tla/expr-batch-rtf-classify/` (`hjoin_find_rtf_target_stage` + `eb_build_slot_map` + `eb_build_rtf_leaf` + `eb_rtf_kid`)
  - Claims: C1 일치 행 오탈락 금지(`NoFalseDrop`, `SafeInstall`), C2 종료성(`AlwaysFinishes`).
  - HEAD `5fa02e7204` 변형(`ExprBatchRtfClassify.head-hole.cfg`, `FixCheckOwner=FALSE`, `expect: pass` 유지): `SafeInstall` 위반(49/39 states) -- 반례 분류: **실제 코드 결함** (로컬 `TYPE_ATTR_ID` + 비-`TYPE_ATTR_ID` 복합 키 -> 런타임 0건 오답으로 재현됨).
  - 수정안(`FixCheckOwner=TRUE`): main `NKeys=2` (53/41 states), scale-1 `NKeys=3` (211/157 states), liveness, Apalache `IndInv`(9s), 2 mutants(C1-C2 사살), 2 witnesses(외부 복합 키 배치 유지 + 로컬 비-`TYPE_ATTR_ID` 행 폴백) 8/8 통과.
  - trace-exempt: 단일 스레드 분류 결정표이며 HEAD 반례를 CS `optdebug` `5fa02e7204` 서버에서 직접 재현했다.
  - 최종 줄: `RESULT: FAILED (1)` (유일한 실패: `ExprBatchRtfClassify.head-hole`).

## Runtime Verification

- **GitHub CI (run `46630508569`, HEAD `5fa02e7204`, TC ref `tc/pr-8863`)**: `build (debug)`, `build (release)`, `test_medium`(pass), `code-style`, `cppcheck`, `license`, `memory-check`, `pr-style`, `Greptile Review` 통과. `test_sql`, `test_sql_by_cci`, `test_shell`은 리뷰 시점(23:13 KST) 실행 중. `TC Merge Gate` 실패(TC PR #4605/#5313 draft 상태).
- **독립 CS `optdebug` 차분 검증 (`tools/fast-gate/fast-cs-csql.sh`, `data_buffer_size=512M`, CI `optdebug` 아티팩트)**:
  - 빌드 지문: head `5fa02e7204` `libcubrid.so` `2635cabf389e...` vs merge-base `753d46afbf` `libcubrid.so` `d63aaf330da3...`, 메모리 검증(`use_system_malloc=yes` + `MALLOC_CHECK_=3 MALLOC_PERTURB_=165`) 병행.
  - **Blocking #1 재현 (`probe_pr8863_v2.sql`, 직렬/병렬 힙 스캔 모두)**: `TYPE_SHARED_ATTR_ID` 복합 조인 `base`/`USE_NL`/`hash_join_runtime_filter=no` = `100, 5050` vs `head` = `0, NULL`(`RUNTIME FILTER keys: 100, rows: 500, dropped: 500`); `TYPE_OID`(`DONT_REUSE_OID`) 복합 자가조인 `base` = `500, 125250` vs `head` = `0, NULL`; `TYPE_OID` 테이블-객체 복합 조인 `base` = `100, 5050` vs `head` = `0, NULL`.
  - **정상 경로 확인 (`probe_pr8863.sql`, `probe_pr8863_v2.sql`, `probe_pr8863_v3.sql`, `parallelism=4`)**: 음수 `NUMERIC(10,2)=NUMERIC(12,3)`/`INT=NUMERIC(12,2)`, `DOUBLE -0.0=+0.0`, 빈 빌드 단축, `NULL=NULL`, 스필 해시 조인 `FOR UPDATE`, 중첩 `HASHBUILD_PROC` 병렬 Phase 2(`HASH BUILD #1 method: hybrid, parallel workers: 4` + 내부 `SCAN hash_probe #2 spill: parallel workers: 4`, 116,000건/104,000건), `input: exchange queue`(`parallel workers: 4`) + `GROUPBY (hash: true)` + 32KiB 초과 행 모두 `head == base == head_mem == USE_NL` 일치, 서버 에러/어서트/힙 오류 0건.
  - **정리**: 임시 추출 아티팩트, 계측 워크트리, 오버레이 DB 삭제 및 잔존 프로세스 0건 확인.

## Existing Comments

| 코멘트 | 작성자 | 위치 | 검토 요약 |
|---|---|---|---|
| `#4754736085` | `greptile-apps[bot]` | `src/query/xasl_to_stream.c:3931` | `develop`(미출시 11.5 guava)은 XASL 메모리 스트림 변경을 허용하지만, PR 본문의 "프로토콜은 바뀌지 않습니다" 문구 수정이 필요하다(Non-blocking #6). |
| `#4754736100` | `greptile-apps[bot]` | `src/query/query_hash_join.c:5511` | `hjoin_p2_px_try_start` 이후 `std::vector` `bad_alloc` 미포착 시 `hjoin_p2_px_finish`를 건너뛸 수 있어 작성자 확인이 필요하다(Question #2). |
