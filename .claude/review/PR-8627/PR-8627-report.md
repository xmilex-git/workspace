# PR #8627 코드 리뷰 보고서

**PR:** [CUBRID/cubrid#8627](https://github.com/CUBRID/cubrid/pull/8627)
**제목:** [CBRD-28032] Bitmap heap scan and batch join: heap lookups of an index scan in file order, and the inner heap pages of a nested-loop join told to the OS ahead
**작성자:** xmilex-git
**HEAD SHA:** `772b4695b3fd01f0ef9de45e75a0c47b37f40a5d` (develop merge-base `96f9fb1c9e0da6c9744888cdc717126b782ee511`; `origin/develop` `bfb59bdd13` CBRD-28111와 `CONFLICTING`)
**JIRA:** CBRD-28032 (Development, In Progress) / 연관: CBRD-28033 (Duplicate), CBRD-28297, CBRD-28326
**TC PR:** [CUBRID/cubrid-testcases#4318](https://github.com/CUBRID/cubrid-testcases/pull/4318) (`tc/pr-8627` `5b3d5ef152`) / [CUBRID/cubrid-testcases-private-ex#5007](https://github.com/CUBRID/cubrid-testcases-private-ex/pull/5007) (`tc/pr-8627` `603d3b96a4`)
**리뷰 일시:** 2026-11-25
**리뷰 결정:** GitHub 미게시 (`herdr` 4번 Claude 세션 전달; 내부 판정: 엔진 PR Request changes, TC PR #4318 Request changes, TC PR #5007 Comment; 그릴 Q1-Q6 전원 확정)

> **TL;DR** (Blocking): `sq` 배치(상관 서브쿼리용 배치 버퍼)와 `memoize_storage`(조인 키별 내부 행 캐시)가 함께 돌 때 0번 행 키 누락과 `begin_key()` 반환값 무시로 중복 행 오답이 발생하고, `qexec_sq_batch_add`가 `CASE WHEN`/`OR` 단락 조건 전에 상관 서브쿼리를 미리 열어 런타임 에러를 낸다. `origin/develop`(CBRD-28111) 머지 충돌과 TC PR #4318 필터드 인덱스 `-494` 실패도 머지 전에 해소해야 한다.

## Summary

- **변경 요약**: 인덱스 스캔의 힙 조회를 파일 페이지 순으로 묶어 읽는 비트맵 힙 스캔(직렬/병렬)과, 중첩 루프 조인(NL join) 및 상관 서브쿼리 내부 힙 페이지를 `posix_fadvise`로 미리 읽는 배치 조인(`nl_batch`, `sq` 배치)을 추가한다(30개 파일, +5109/-405).
- **주요 이슈**: (1) `sq` 배치 + `memoize_storage` 중복 저장으로 2배 중복 행 출력(CS optdebug 재현: 10행 `10/190` -> `12/210`, 100행 `200/20520` -> `222/21840`), (2) `qexec_sq_batch_add`의 단락 조건(`CASE WHEN`/`OR`) 선행 평가로 정상 쿼리 4종이 `Attempt to divide by zero` / 형변환 에러로 실패.
- **확인 필요 사항**: `qo_find_best_parallel_driving_plan_on_info` (`query_planner.c:10592`)가 `bitmap_heap_pass`에서 `info->best_bitmap`을 보지 않는 동작이 의도한 제한인지 확인 필요.

---

## Findings

### Blocking (must fix)

1. **`sq` 배치 + `memoize_storage` 중복 저장 오답 (`src/query/query_executor.c:13203-13213, 13299-13310, 14149-14154, 14272-14277`, `src/query/memoize.cpp:746-794`)**: `qexec_execute_scan_row`가 `sq->b.n_rows > 0`일 때만 `qexec_nl_batch_seen`을 호출해 새 배치 0번 행 `O1(K1)`의 키가 `sq->b.seen`에 기록되지 않고, `L13309`가 `begin_key()` 반환값 `true`(이미 저장됨)를 버린다. 첫 배치 임계값(`16 * 8 = 128`B)으로 `O1` 뒤 `close_now`가 켜진 상태에서 `O2(K1)`가 도착하면 `sq->early`가 `false`로 남아 불필요한 메모이즈 미스가 나고, 버퍼 풀 히트 상태(`b->hinted == 0`)에서 `b->skip = 64`로 즉시 스캔한 `O2(K1)`가 `m_key_value_map`(`std::unordered_multimap`)에 `K1`을 한 번 더 `put`해 이후 `K1` 히트 행마다 2배 중복 행을 조용히 출력한다(CS optdebug 10행 `s5c`: base `count=10, sum=190, hit:7/miss:3` vs HEAD `count=12, sum=210, hit:6/miss:4`; 100행 `s5v2`: `200/20520` vs `222/21840`). 새 배치 0번 행을 `sq->b.seen`에 등록하고 `L13309`에서 `begin_key()`가 `true`이면 `sq->taint = true`로 중복 저장을 막아야 한다.
2. **`qexec_sq_batch_add`의 `CASE WHEN`/`OR` 단락 조건 위반 (`src/query/query_executor.c:13514-13540, 13942-14023`)**: `qexec_sq_batch_arm`이 `xasl->dptr_list`의 단일 상관 서브쿼리에 조건부 가드(`CASE WHEN`, `OR`, `after_join_pred`, `if_pred`) 여부를 검사하지 않고 배치를 켠 뒤, `qexec_execute_scan_row` (`L13517`)가 `after_join_pred` (`L13557`)와 `if_pred` (`L13572`) 앞에서 `qexec_sq_batch_add` -> `scan_start_scan`을 선행 호출한다. 그 결과 `LIMIT` 없는 일반 쿼리에서도 단락 평가로 실행되지 않아야 할 행의 키 범위(`100 / i.denom`, `CAST(i.bad AS INT)`)를 평가해 런타임 에러가 발생한다(CS optdebug 3행 `s4v4` 4개 쿼리 모두 base 3행 정상 vs HEAD `Attempt to divide by zero.` / `Cannot coerce value of domain "character varying" to domain "integer".`). 조건부 가드 아래 상관 서브쿼리는 `sq` 배치를 끄거나, 서브쿼리를 참조하지 않는 가드 조건을 `qexec_sq_batch_add` 앞에서 먼저 평가해야 한다.
3. **`origin/develop`(CBRD-28111) 머지 충돌 및 `qo_plan_saves_sort` (`src/optimizer/query_planner.c:3930`, `query_planner.h`)**: `origin/develop` `bfb59bdd13`과 `query_planner.{c,h}`가 충돌하며, CBRD-28111이 공유 `QO_INDEX_ENTRY->orderby_skip`을 탐색 말미에 초기화하고 플랜별 `plan->skip_orderby_opt`를 도입했으므로 리베이스 시 `qo_plan_saves_sort` (`L3930`)도 `plan->skip_orderby_opt == QO_PLAN_SKIP_ORDERBY_USE`를 검사하고 `qo_iscan_cost`의 `limit_whole_*_cost`와 `bitmap_gain` 차감 순서를 맞춰야 한다.

### Non-blocking (should consider)

1. **정적 함수 선언/정의 순서 불일치 (`src/optimizer/query_planner.c:492-497` vs `L3887-4122`, `src/query/query_executor.c:12663-12679` vs `L12923-14389`)**: 정적 함수 전방 선언 순서가 파일 내 정의 순서와 어긋나므로 CUBRID 관례에 맞게 정의 순으로 정렬한다.
2. **bare `free()` 직접 호출 (`src/query/query_executor.c:12883-12909, 12955, 14003, 14015, 14042-14064`, `src/query/scan_manager.c:7224-7225`)**: `free_and_init()` 매크로 대신 `free()`를 직접 호출하므로 `free_and_init()`으로 통일한다.
3. **잔여 헤더, 미사용 누적 필드, 구 주석 (`PHYS-01`)**: `src/query/parallel/px_scan/px_scan_input_handler_index.{hpp:33-43,cpp:25-36}`와 `src/query/scan_manager.h:53-56`에 `scan_bitmap_marks` 이동 뒤 남은 미사용 헤더(`heap_file.h`, `list_file.h`, `log_impl.h`, `mvcc.h`, `<algorithm>` 등)와 프로젝트 헤더 뒤에 놓인 C++ 표준 헤더가 있다. `src/query/parallel/px_scan/px_scan_task.cpp:741-745`는 `m_bitmap_fixes.fetch_time`을 누적하지만 `L1608-1610`에서 읽지 않는다. `src/query/xasl.h:966`(`qo_plan_decide_bitmap_heap_scan`), `src/query/scan_manager.c:7528,7585`(`bitmap_init_on_main`), `src/query/query_executor.c:12573`("all the stored OIDs ... at once") 주석이 현재 코드와 맞지 않는다.

### Questions for the author

1. **병렬 드라이빙 플랜 선택 (`src/optimizer/query_planner.c:10592`)**: `qo_find_best_parallel_driving_plan_on_info`가 `info->best_no_order`만 순회해 `bitmap_heap_pass`에서 `info->best_bitmap`에 담긴 병렬 드라이빙 플랜을 고려하지 않는다. 의도한 제한인지 확인 부탁드린다.

## JIRA -> Engine PR

기준: JIRA `CBRD-28032` 본문 및 첨부(`design.md`, `test.md`) 요구사항과 PR #8627 구현의 일치 여부.

| 항목 | JIRA 요구 / 문서 | PR #8627 상태 | 근거 |
|---|---|---|---|
| 비트맵 힙 스캔 (직렬/병렬) | 페이지 순 힙 조회, 비용 모델, `SHOW TRACE` `bitmap:` | 구현 완료 | `scan_manager.c`, `px_scan_task.cpp`, `query_planner.c` |
| 배치 조인 (`nl_batch`, `sq` 배치) | NL 내부 힙 선행 읽기, 행 순서/메모이즈 보존 | **결함 2건** | Blocking 1(오답), Blocking 2(단락 에러) |
| 트레이스 필드명 일치 | 본문 L87 / `design.md` L87 / `test.md` L113-127에 `nlbatch:` 기재 | **문서 불일치** | HEAD `772b4695b3`에서 `readahead:`로 변경됨 |
| 설계/테스트 첨부 완결성 | `design.md` L107 3건, `test.md` L31 1건 `미정` | **미완** | TLA+ 트레이스 검증 포함 `미정` 잔존 |

판정: **미충족 (Blocking 2건 + JIRA 본문/첨부 `nlbatch:` 및 `미정` 갱신 필요)**

## TC PRs

기준: 변경 경로별 정상/경계/회귀 시나리오의 TC 반영 및 실행 정합성.

| 시나리오 | TC PR 반영 상태 | 근거 |
|---|---|---|
| 비트맵 힙 스캔 기본/병렬/오버플로우 | 반영 (`#4318`) | `cbrd_28032_bitmap_heap_scan.sql` |
| 필터드 인덱스 비트맵 스캔 (Case 6) | **실패 중 (`Error:-494`)** | `#4318` `cbrd_28032_bitmap_heap_scan.sql:46` (`grp` 키 누락 -> `TABLE SCAN`, `soheejung-cs` 미해결) |
| `EXISTS` 트레이스 확인 (Case 14) | **누락** | `show trace` 없음 (`shparkcubrid` 미해결) |
| `sq` 배치 + `memoize` 반복 키 (Blocking 1) | **누락** | `cbrd_28032_batch_join_row_state.sql` 3건뿐 |
| `CASE WHEN`/`OR` 가드 상관 서브쿼리 (Blocking 2) | **누락** | 단락 평가 회귀 케이스 없음 |
| 다단/세미/안티 배치 조인 & private TC | **미흡 / 구제목** | `#4318` 미추가(`shparkcubrid`, `HyunukLee`), `#5007` 제목 `nlbatch` 잔존 |

판정: **Request changes (`#4318` Case 6 수정 + Blocking 1/2 및 배치 조인 TC 추가 필요; `#5007` 제목 갱신)**

## TLA+ Verification

- 판정: **실패 (실제 PR 결함 1건 확인; 수정 모델은 TLC/Apalache/Trace 전건 통과)**
- Spec 디렉터리: `.claude/review/PR-8627/tla/batch-memo/` (`BatchMemoCode.tla`, `BatchMemoCodeTrace.tla`, `MAP.md`)
- 배경: 작성자의 `docs/tla/CBRD-28032/BatchMemo.tla:43`은 `sq->b.seen`을 `HeldKeys`로 추상화하고 `close_pending`, `b->skip`, 멀티맵 중복을 빼 `trace-exempt`로 두어 Blocking 1을 놓쳤다.
- 모델 경계: `BatchMemoCode.cfg` (`Mode="code"`, `N=3, K=2, F=1, Cap=1`), `fixed.cfg` (`N=3, K=2, F=2, Cap=2`), `scale-fixed.cfg` (`N=4, K=2, F=2, Cap=2`), `apalache-ind.cfg` (`CInit: N=3, K=2, F=1, Cap=1, Mode="fixed"`, `--length=1`).
- Claims & Mutants:
  - C1 `NoDuplicateMemo` (`memoize.cpp:764`, `query_executor.c:13309`): `Mode="code"` **FAIL** (depth 11, 350 states) / `mutant-no_seen_ignore_bk` kills C1, C2.
  - C2 `NoExtra /\ ExactEmit` (SQL 조인 동치): `fixed`/`scale-fixed` PASS / `mutant-no_end_flush` kills C2.
  - C3 `InOrder` (외부 행 순서): `fixed`/`scale-fixed` PASS / `mutant-no_has_key` kills C3.
  - C4 `SameHits` (메모이즈 히트 일치): `fixed`/`scale-fixed` PASS / `mutant-no_seen_init` kills C4.
- Inductive & Trace Validation (`inst-instr` optdebug `libcubrid.so.11.5` sha256 `3e60d811...`, `scratch/pr8627/tla_instr.diff`):
  - `BatchMemoCode.apalache-ind`: **PASS** (Apalache 0.62.4, 18s).
  - `witness-trace-bug-code` (실제 오답 `s5c` 트레이스 47건, `MemoPut cnt=2` 포함): **PASS** (`Mode="code"` 48/48 수용).
  - `witness-trace-clean` (정상 `s5cl` 트레이스 27건): **PASS** (`Mode="fixed"` 28/28 수용).
  - `reject-bug-on-fixed`: **PASS** (실제 오답 트레이스 5번 이벤트 `OuterCheck key=1 early=0`에서 거부).
  - `reject-corrupt`: **PASS** (위조 `MemoPut cnt=2` 9번 이벤트에서 거부).
- 반례 분류: `BatchMemoCode.cfg`의 `NoDuplicateMemo` 반례(11단계)는 **실제 엔진 코드 결함(Blocking 1)**으로 분류되며 CS optdebug 실행과 47건 실측 트레이스로 확정됨.
- 최종 실행 (`batch-memo-20261125-163013-771664`, 13/14 PASS, 의도된 코드 버그 1건 FAIL): `RESULT: FAILED (1)` (`BatchMemoCode.cfg` `violation NoDuplicateMemo`).

## Runtime Verification

- **CI 증거 (`772b4695b3`, 2026-11-25 16:23 KST)**:
  - `github-checks` (`45556565058`): license, pr-style, code-style, cppcheck, memory-monitor-check 5/5 PASS.
  - `TC Merge Gate` (`45556559109`): FAIL (TC PR 미머지 상태).
  - `ci` (`45558091487`): `build (debug)` PASS, `build (release)` PASS, `medium` PASS; `sql`(10), `sql_by_cci`(10), `shell`(50)은 리뷰 시점 QUEUED 미완료.
- **로컬 CS-mode optdebug 실행 (`data_buffer_size=512M`, port `1707`)**:
  - 빌드: 공식 CI `runtime/base` (`96f9fb1c9e`, `libcubrid.so` sha256 `a23ea5ea...`) vs `runtime/head` (`772b4695b3`, `libcubrid.so` sha256 `5e34d6b7...`).
  - Blocking 1 (`repro_bugs_v4.sql` BUG 1C / `repro_bugs_v2.sql` TEST 1B): base `10/190` (`hit:7, miss:3`) vs HEAD `12/210` (`hit:6, miss:4`); 100행 base `200/20520` vs HEAD `222/21840`.
  - Blocking 2 (`repro_bugs_v4.sql` BUG 2A-2D): base 4/4 쿼리 3행 정상 vs HEAD 4/4 런타임 에러.
  - 메모리 검사 (`use_system_malloc=yes`, `MALLOC_CHECK_=3 MALLOC_PERTURB_=165` on `runtime/head`): 비트맵 힙 스캔(직렬/병렬 4), 배치 조인, `sq` 배치, `LEFT JOIN` 전건 정상(`MALLOC_SMOKE_RC=0`).

## Existing Comments

| PR | 작성자 | 위치 / 요지 | 상태 |
|---|---|---|---|
| `#8627` | `vimkim` (`#6052825894`) | 첫 윈도우 `readahead` `stat_unused` 누락, `partition_stats` 미복사, `best_no_order.nplans == 0` | 미답변 (중복 등록 제외) |
| `#8627` | `shparkcubrid` (`#4661394037`) | `query_executor.c:12573` 주석과 윈도우 단위 구현 불일치 | 미해결 |
| `#4318` | `soheejung-cs` (`#4639384577`) | `cbrd_28032_bitmap_heap_scan.sql:46` 필터드 인덱스 `-494` 에러 | 미해결 |
| `#4318` | `shparkcubrid` (`#4638568981`, `#4638568987`), `HyunukLee` (`#4673023272`) | Case 14 `show trace` 누락, 배치 조인 TC 부족 | 미해결 |
