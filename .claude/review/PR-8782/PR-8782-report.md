# PR #8782 코드 리뷰 보고서 (Round 2 로컬 재리뷰 갱신)

**PR:** [CUBRID/cubrid#8782](https://github.com/CUBRID/cubrid/pull/8782)
**제목:** [CBRD-28426] Page dead-latch (LATCH TIMEDOUT, debug abort) when a scan runs a subquery or stored function while holding a heap or B-tree page
**작성자:** xmilex-git
**HEAD SHA:** `6b77862c9d336dfcb352c53f2b57392e5cefb696` (로컬 `/home/cubrid/dev/cubrid-worktree/CBRD-28426` 및 원격 `fork/CBRD-28426` 일치; develop merge-base `435b0b70059a3fb650fc18f148db4930a345ba04`, 7개 커밋, 30 files changed, +727/-120)
**JIRA:** CBRD-28426 (Bug, In Progress) / 연관: CBRD-28421, CBRD-28380, CBRD-20048
**TC PR:** CUBRID/cubrid-testcases#4504 (`bb3e8822c6`) / CUBRID/cubrid-testcases-private-ex#5199 (`302a5f1d3e`)
**리뷰 일시:** 2026-11-27 (Round 2 로컬 재리뷰)
**리뷰 결정:** Approve with minor comments (Blocking 0건)

> **TL;DR** (Approve with minor comments): Round 1에서 제기한 차단 결함 3건(bitmap heap scan `eval_data_filter` latch 보유, `pt_to_outlist` 병렬 인덱스 스캔 leaf latch 아래 서브쿼리 실행 및 병렬 힙 스캔 중복 실행, `cbrd_28163.sh` 회귀)과 비차단 2건(`expr_k_generic` assert 우회, 누락 TC)이 커밋 `8b3b00e3d0` / `cfd7d777e0` / `6b77862c9d` 및 동반 TC PR(`bb3e8822c6`, `302a5f1d3e`)에서 모두 해소되었습니다. 최신 로컬 `HEAD`(`6b77862c9d`, `optdebug` 실측 + TLA+ 22/22 PASS)에서 추가 차단 결함은 발견되지 않았으며, `6b77862c9d`의 혼합 SELECT-list 평가 순서 역전, 0행 선평가 동작 변화 인지, `qexec_precompute_output_subqueries` 재귀 깊이, 외부 `fixed_scan_xasl` + 내부 비-`TARGET_CLASS` 스캔 등 비차단 항목만 정리합니다.

---

## Round 1 지적 사항 해소 확인

| Round 1 항목 | 해소 커밋 | 검증 결과 |
| --- | --- | --- |
| Blocking #1: 직렬/병렬 bitmap heap scan `eval_data_filter` heap latch 보유 (`scan_manager.c:8384`) | `cfd7d777e0` (`scan_manager.c:8485`, `px_scan_index_leaf_slot_walker.cpp:532`, `px_scan_slot_iterator_index.cpp:207`) | **해소 확인** — `ESTIMATED_TABLE_ROWS` / `INDEX_CARDINALITY` / `s_seq.next_value` / `sp_zero()` 모두 bitmap heap scan 경로에서 정상 통과, `m_bm_unfixed` idempotency 확인 |
| Blocking #2: `pt_to_outlist` `precomp_owner_regu` 누락으로 병렬 인덱스 스캔 abort 및 병렬 힙 스캔 N회 중복 실행 | `cfd7d777e0` (`px_scan_checker.cpp:1268`) + `6b77862c9d` (`xasl_generation.c:19068-19069`, `query_executor.c:24314-24354, 25026-25061`, `regu_var.hpp:238`) | **해소 확인** — 실제 4-워커 병렬 covered index / bitmap heap / `groupby_skip` / 병렬 heap 스캔에서 `INT`/`VARCHAR`/`NUMERIC`/`SET`/`NULL` 반환값 정확성 및 서브쿼리 1회 실행 확인 |
| Blocking #3: `cbrd_28163.sh` 회귀 | `8b3b00e3d0` (`T_SLEEP`/`PT_SLEEP`을 waiting operator에서 제외, `qexec_gby_skip_regu_is_local`에는 유지) | **해소 확인** — `SLEEP`이 key filter / 병렬 인덱스 / covered visit / `groupby_skip`에서 assert 없이 동작 |
| Non-blocking #1: `expr_k_generic` assert 우회 | `cfd7d777e0` (`expr_compile.c:1623`) | **해소 확인** |
| Non-blocking #2: T10/T11 및 신규 회귀 TC 보강 | `#4504` (`17e269eac9`, `bb3e8822c6`), `#5199` (`4575a5d450`, `302a5f1d3e`) | **해소 확인** — bitmap heap scan, select-list subquery, path expression, `groupby_skip`, reevaluated UPDATE, `cbrd_26931` / `cbrd_26722` answer 갱신 포함 |

---

## Findings (Round 2 로컬 `6b77862c9d` 기준)

### Blocking (must fix)

- 없음.

### Non-blocking (should consider)

1. **`src/query/query_executor.c:25026-25061` (`6b77862c9d`) — 베어 SELECT-list 서브쿼리와 연산식 내 SELECT-list 서브쿼리가 섞일 때 좌->우 평가 순서 역전**
   - **원인**: `output_pass == 0`이 `REGU_VARIABLE_OUTPUT_SUBQUERY` 플래그가 없는 `aptr_list` 서브쿼리(`pt_make_regu_subquery` 경유: `WHERE` 절 및 `0 + (SELECT ...)` 같은 연산식 내부 서브쿼리)를 먼저 실행하고, `output_pass == 1`이 `REGU_VARIABLE_OUTPUT_SUBQUERY`가 붙은 베어 SELECT 항목(`pt_to_outlist` 경유)을 나중에 역순 실행합니다.
   - **실증 결과** (`optdebug` `6b77862c9d`):
     - `SELECT (SELECT s_seq.next_value FROM db_root) AS c1, (SELECT s_seq.next_value FROM db_root) AS c2 FROM t_bm WHERE a = 1 LIMIT 1;` -> `(1, 2)`
     - `SELECT (SELECT s_seq.next_value FROM db_root) AS c1, 0 + (SELECT s_seq.next_value FROM db_root) AS c2 FROM t_bm WHERE a = 1 LIMIT 1;` -> **`(2, 1)`** (`c2`가 `c1`보다 먼저 실행)
     - `SELECT 0 + (SELECT s_seq.next_value FROM db_root) AS c1, (SELECT s_seq.next_value FROM db_root) AS c2 FROM t_bm WHERE a = 1 LIMIT 1;` -> `(1, 2)`
   - **개선 제안**: 커밋 메시지가 의도적으로 `WHERE` -> 베어 `SELECT` 순서를 분리한 것이므로 대부분 문제없으나, 혼합 SELECT 목록에서도 좌->우 순서를 일관되게 보장하려면 `pt_to_outlist` 단계에서 출력식 하위 비상관 서브쿼리에도 동일 플래그/순서를 부여하는 방안을 고려할 수 있습니다.

2. **`src/query/query_executor.c:24337-24354` (`6b77862c9d`) — `qexec_precompute_output_subqueries`의 `aptr_list` 길이 비례 재귀 호출**
   - `qexec_precompute_output_subqueries`가 출력 플래그가 없는 노드까지 포함해 `xptr->aptr_list` 전체를 재귀로 내려간 뒤 되돌아오며 실행합니다. 수천 개의 `aptr_list` 엔트리를 가진 자동 생성 쿼리에서는 스택 프레임을 불필요하게 소모할 수 있으므로, 2-pass 카운트 후 스택/동적 배열 역순 루프로 바꾸면 스택 안전성이 확보됩니다.

3. **`6b77862c9d` 의미 변화 인지 메모 — 빈 outer / 0행 조건에서의 베어 SELECT-list 및 `UPDATE SET` 비상관 서브쿼리 선평가**
   - `pt_to_outlist`가 `precomp_owner_regu`를 설정하면서, 기존에 첫 출력 행에서 지연 평가되던 베어 SELECT-list 비상관 스칼라 서브쿼리와 `UPDATE ... SET col = (SELECT ...)` 서브쿼리도 스캔 오픈 전에 먼저 실행됩니다(`WHERE` 및 연산식 내 서브쿼리는 `435b0b7005` 기준 이미 동일하게 선평가).
   - 실측 확인:
     - `SELECT (SELECT v FROM t_two) FROM t_empty;`, `WHERE a = -999`, `GROUP BY a HAVING count(*) < 0`, 0행 상관 중간 서브쿼리(`WHERE t2.a = -t1.v`) -> `-459 (Query result contains more than a single tuple)` 발생.
     - `SELECT (SELECT 1/0 FROM db_root) FROM t_bm WHERE a = -999;` -> 0 나눗셈 오류 발생.
     - `SELECT (SELECT s_seq.next_value FROM db_root) FROM t_empty;` / `WHERE a = -999` -> 0행 반환이지만 시리얼 값이 1 증가.
     - 상수 폴딩되는 `LIMIT 0` / `WHERE 1 = 0` / `HAVING 1 = 0`은 기존과 동일하게 0행 반환.
   - `#4504`(`bb3e8822c6`)의 `cbrd_26931_eager_eval` Cases 8-9와 커밋 메시지에 이 변화가 명시적으로 기록되어 있어 의도된 변경으로 확인됩니다. 릴리스 노트/호환성 메모에 함께 남기면 좋습니다.

4. **`src/query/query_executor.c:25103-25138` (기존 코드 방어적 개선) — 외부 `TARGET_CLASS` `fixed_scan_xasl`과 내부 비-`TARGET_CLASS` 스캔(`TARGET_CLASS_ATTR`, `TARGET_METHOD`, `TARGET_DBLINK`, `TARGET_SHOWSTMT`) 조합**
   - `fixed_scan_xasl` 선택 루프가 `specp->type == TARGET_CLASS`일 때만 `fixed_scan_xasl`을 갱신하므로, 외부 순차 힙 스캔(`t_s`)과 내부 `TARGET_CLASS_ATTR`(`class t_cls`)을 NL 조인하면 외부 `t_s`가 `fixed_scan = true`를 유지한 채 첫 행에서 내부 스캔의 `scan_start_scan` -> `heap_attrinfo_start`를 호출합니다(클래스 힙 페이지 fix). `TARGET_METHOD`/`TARGET_DBLINK`가 내부 NL 스캔으로 붙는 경우에도 동일하게 외부 힙 페이지가 고정된 채 내부 스캔이 시작됩니다.
   - PR #8782의 신규 회귀는 아니지만, `fixed_scan_xasl` 선택 루프에서 `TARGET_CLASS` 외에 페이지/메서드/원격 호출을 수행할 수 있는 스펙(`TARGET_CLASS_ATTR`, `TARGET_METHOD`, `TARGET_DBLINK`, `TARGET_SHOWSTMT`)을 만나면 `fixed_scan_xasl = NULL`로 해제(또는 `expr_xasl_node_runs`에 반영)하면 불변식이 더 완전해집니다.

5. **`src/query/scan_manager.c:8384, 8485, 8518` (미래 방어 메모, 현재 도달 불가)**
   - `scan_next_index_bitmap_heap`(8384행)은 `isidp->scan_cache.cache_last_fix_page = true`로 둔 채 `scan_next_index_lookup_heap`을 호출하고, `cfd7d777e0`은 `eval_data_filter` 직전(8485행)에 `page_watcher`를 unfix합니다. 현재는 `qo_bitmap_heap_allowed`(`src/optimizer/query_planner.c:4097-4099`)가 모든 row-locking 스캔(`FOR UPDATE`, `UPDATE`/`DELETE`)을 배제하므로 8518행(`locator_lock_and_get_object_with_evaluation`)에 도달하지 않아 안전합니다. 다만 향후 bitmap heap scan이 locking scan까지 허용되면 `cache_last_fix_page == true` 상태로 `heap_clean_get_context`가 MVCC 재평가 중 힙 페이지를 다시 캐시할 수 있으므로, `8384`행을 `isidp->scan_cache.cache_last_fix_page = isidp->bitmap_keep_page;`로 설정해 두면 미래 확장 시에도 안전합니다.

---

## 추가 감사 완료 (안전 확인된 경계 경로)

Round 2 재리뷰에서 의심 가설을 세워 정적 분석 및 라이브 `optdebug` 실행으로 **안전함을 확인하고 기각**한 항목들:
- **Analytic `PERCENTILE_CONT`/`PERCENTILE_DISC` + `sp_zero()` under `XASL_ANALYTIC_SKIP_SORT` (`covered_visit` 및 NL 조인 `fixed_scan`)**: `pt_expand_analytic_node`(`src/parser/xasl_generation.c:32175-32198`)가 비-상수 `percentile` 식을 `select_list_ex`에 추가하므로 `xasl->outptr_list`(`a_outptr_list_ex`)와 `a_scan_regu_list`에 포함되어 `expr_xasl_node_runs`가 정확히 감지함(라이브 검증 완료).
- **`SELECT ... FOR UPDATE` 순차 힙 스캔 / 2-테이블 NL 조인 + 동시 `X_LOCK` 대기 및 MVCC 재평가**: `locator_lock_object_unless_ours`(`src/transaction/locator_sr.c:15669-15675`)가 `home_page_watcher` unfix 후 무조건 잠금 대기하며 라이브 동시 커밋 테스트 통과.
- **단일/다중 테이블 `UPDATE` MVCC 재평가 + `sp_zero()` / 서브쿼리**: `locator_sr.c:16068-16075`, `16590` 정상 동작(라이브 동시 커밋 테스트 통과).
- **`CONNECT BY` + `sp_zero()` (`START WITH`, `CONNECT BY`, `PRIOR`, `SELECT`, `WHERE`)**: 정상 동작(라이브 통과).
- **`JSON_TABLE` + `sp_zero()`**: `m_json_reguvar` 검사 및 비상수 `DEFAULT` 문법 거부 확인(라이브 통과).
- **병렬 인덱스 스캔 (`parallel workers: 4`) + `!is_single_tuple` `ALL`/`SOME`/`EXISTS` (비어 있는/채워진 테이블 서브쿼리 모두)**: `px_scan_task.cpp:143-157`의 `leader_list` 공유 및 복원 정상(라이브 4-워커 검증 통과).
- **병렬 힙 스캔 + 배치 NL 조인(`019e067b7e`, `px_scan_input_handler_heap.cpp:79`)**: `S_END` 시 `page_watcher` unfix 확인, 라이브 4-워커 통과.
- **`src/storage/btree.c` split/merge 오류 전파 및 `BTREE_IS_PAGE_VALID_LEAF`**: `btree_get_next_page` 오류 전파, `retry_repair` 루트 재탐색, `PAGE_BTREE` 선검사 모두 안전.
- **`REGU_VARIABLE_OUTPUT_SUBQUERY = 0x20000`**: 32-bit `int` (`or_pack_int`/`or_unpack_int`) 직렬화 안전.

---

## TLA+ Verification (Round 2 `6b77862c9d` 갱신)

- **판정:** **PASS (22/22 cfgs, `RESULT: OK`)**
- **Spec 디렉터리:** [scan-latch-release](file:///home/cubrid/dev/workspace/.claude/review/PR-8782/tla/scan-latch-release/MAP.md)
- **갱신 내용:** Round 1에서 실패하던 두 exact-code P9 결함(`CodeBitmapBug=TRUE`, `CodeOutlistBug=TRUE`)이 `cfd7d777e0`과 `6b77862c9d`에서 해소됨에 따라 회귀 mutant(`mutant-bitmap-bug`, `mutant-outlist-bug`)로 전환하고, `ScanLatchRelease.code-healthy.cfg`가 5개 전체 모드에서 `6b77862c9d` 정확 코드를 검증하도록 갱신함.
- **검증 요약:**
  - TLC 기본/정확 코드/Liveness (`Workers=2`, 5 modes): 450/228 states, depth 14, PASS (dead-expr 0).
  - TLC 스케일 (`scale-3-workers`, `Workers=3`): 2324/864 states, depth 18, PASS (dead-expr 0).
  - Mutants (8/8 PASS): `mutant-bitmap-bug` (C1), `mutant-outlist-bug` (C2), `mutant-keep-fixed` (C1), `mutant-reeval-keep` (C1), `mutant-skip-precomp` (C2), `mutant-rerun-subq` (C3), `mutant-deadlatch-wait` (C4), `mutant-writer-race` (C5).
  - Trace Validation (7/7 PASS): `dd810a0e9a` 실제 계측 트레이스 4건 accept, 변조 및 수정 모델 대비 구 버그 트레이스 3건 reject.
  - Apalache 귀납 불변식 (`ScanLatchReleaseInd.apalache-indinv`, `--cinit=CInit --length=1`): PASS (4s).
  - **최신 `tools/tla/tla-check` 실행 기록:** `/home/cubrid/dev/workspace/.git_ignored_dir/scratch/tla/scan-latch-release-20261127-124206-1195630` -> `RESULT: OK`.

---

## Runtime Verification (Round 2 로컬 `6b77862c9d`)

- **대상 바이너리:** `/home/cubrid/optdebug/CUBRID-cbrd28426/lib/libcubrid.so.11.5` (sha256 `c2954ef98f05cc8154fc58f82961bd3fed1a9c0059ebed1ab1e71e79b13c514b`, 격리된 심볼릭 링크 인스턴스 `pr8782r` / 포트 `1708`에서 실행 후 정상 중지 및 포트 반납 완료)
- **실측 항목:**
  1. Bitmap heap scan + `ESTIMATED_TABLE_ROWS` / `INDEX_CARDINALITY` / `s_seq.next_value` / `sp_zero()` -> PASS (`SHOW TRACE`로 `SCAN (bitmap heap lookup)` 활성 확인).
  2. 실제 4-워커 병렬 covered index scan / 병렬 bitmap heap scan / 병렬 `groupby_skip` / 병렬 analytic / 병렬 heap scan + 베어 SELECT-list 스칼라 서브쿼리(`INT`, `VARCHAR`, `NUMERIC`, `SET`, `NULL`, `s_seq.next_value`) -> PASS, `D2` 값 검증(25,000행 전체 `d_int=1/500`, `d_str=1/len 207`, `d_num=1/500.0000`, `non_null_cnt=0`) 및 시리얼 1회 실행 확인.
  3. 실제 4-워커 병렬 bitmap heap scan + `ALL` / `SOME` / `EXISTS` (채워진/빈 테이블 서브쿼리 모두) -> PASS.
  4. 실제 4-워커 병렬 heap scan + 배치 NL 조인(`019e067b7e`) + CTE -> PASS.
  5. `SELECT ... FOR UPDATE` (단일 힙 스캔, 2-테이블 NL 조인), 단일/다중 테이블 `UPDATE` 동시 커밋 MVCC 재평가 + `sp_zero()` + 서브쿼리 -> PASS.
  6. `PERCENTILE_CONT`/`DISC(0.5 + 0 * sp_zero())` under `XASL_ANALYTIC_SKIP_SORT`, `CONNECT BY` + `sp_zero()`, `TARGET_CLASS_ATTR` NL 조인, `JSON_TABLE` + `sp_zero()`, `T_SLEEP` key filter/parallel/`groupby_skip` -> PASS.
  7. `6b77862c9d` 의미 변화 및 순서 역전 실증: `t_empty` / `WHERE a = -999` / `HAVING count(*) < 0` / 0행 중간 상관 서브쿼리에서 `-459`, `1/0` 오류, 시리얼 증가 확인; `(SELECT s_seq.next_value), 0 + (SELECT s_seq.next_value)`에서 `(2, 1)` 역전 확인.
  8. 서버 에러 로그(`pr8782r_*.err`): `ASSERT`/`FATAL`/`SIGABRT`/`SIGSEGV` 0건 확인.
