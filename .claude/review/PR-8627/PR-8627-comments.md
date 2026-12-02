# PR #8627 Review Comments (Local Draft -- Not Posted to GitHub)

---

## CUBRID/cubrid#8627 (HEAD `772b4695b3fd01f0ef9de45e75a0c47b37f40a5d`)

- Review event: `REQUEST_CHANGES` (local draft only)

### Top-level comment

비트맵 힙 스캔과 배치 조인 구현 확인했습니다. 비트맵 테이블과 `readahead` 경로, `use_system_malloc=yes` 스모크는 정상 동작하지만 `sq` 배치 경로에서 실행으로 확인된 중복 행 오답과 단락 조건 에러 회귀가 있고 `origin/develop`(CBRD-28111)과 머지 충돌이 있어 수정이 필요합니다.

확인 부탁드립니다:
- `sq` 배치와 `memoize_storage`가 결합할 때 0번 행 `sq->b.seen` 누락과 `begin_key()` 반환값 무시로 중복 행이 출력되는 결함 (`query_executor.c:13204,13309`)
- `qexec_sq_batch_add`가 `CASE WHEN` / `OR` 단락 조건 전에 상관 서브쿼리를 미리 열어 런타임 에러를 내는 회귀 (`query_executor.c:13517,13942`)
- `origin/develop` `bfb59bdd13`(CBRD-28111) 리베이스 시 `qo_plan_saves_sort` (`query_planner.c:3930`)의 `plan->skip_orderby_opt` 반영 및 `qo_iscan_cost` 정합성 확인

추가로 논의가 필요해 보이는 항목:
- `CBRD-28032` JIRA 본문(L87), `design.md`(L87, L107), `test.md`(L31, L113-127)에 이전 필드명 `nlbatch:`와 `미정` 4건이 남아 있어 최신 구현(`readahead:`)에 맞춰 정리 부탁드립니다.
- 기존 `vimkim`님과 `shparkcubrid`님이 지적한 항목(`stat_unused`, `partition_stats`, `best_no_order.nplans == 0`, `query_executor.c:12573` 주석)은 중복 남기지 않았습니다.

### Inline comments

1. `src/query/query_executor.c:13204`
   `sq->b.n_rows > 0`일 때만 `qexec_nl_batch_seen`을 불러 새 배치 0번 행의 메모이즈 키가 `sq->b.seen`에 들어가지 않습니다. 1개 외부 행만으로 `16 * 8 = 128`B 임계에 걸려 `close_now`가 켜진 상태에서 같은 키의 2번 행이 오면 `sq->early`가 `false`로 남아 불필요한 메모이즈 미스가 나고, 이어서 `L13309`의 `begin_key()` 반환값 무시와 결합해 중복 행이 출력됩니다. 새 배치 0번 행을 `sq->b.seen`에 넣고 `docs/tla/CBRD-28032/BatchMemo.tla`도 `seen` 0번 행, `close_pending`, `b->skip`, 멀티맵 중복을 반영하도록 보강해야 하는 것으로 보입니다.

2. `src/query/query_executor.c:13309`
   `begin_key()`가 `true`(키가 이미 `m_key_value_map`에 있음)를 돌려주는데 `(void)`로 버려, 버퍼 풀 히트 뒤 `b->skip = 64`로 즉시 스캔하는 외부 행이 같은 키를 `unordered_multimap`에 한 번 더 `put`합니다. 10행 재현(`s5c_o` `k=(1,1,2,2,3,3,1,2,3,1)`)에서 base는 `count=10, sum=190 (hit:7, miss:3)`인데 HEAD는 `count=12, sum=210 (hit:6, miss:4)`을 반환합니다. `begin_key()`가 `true`이면 `sq->taint = true`로 두거나 불변식 `assert`로 중복 저장을 막아야 하는 것으로 보입니다.

3. `src/query/query_executor.c:13517`
   `qexec_sq_batch_arm`이 조건부 가드(`CASE WHEN`, `OR`, `after_join_pred`, `if_pred`) 여부를 검사하지 않고 `sq` 배치를 켠 상태에서 `after_join_pred`(L13557)와 `if_pred`(L13572) 앞에서 `qexec_sq_batch_add` -> `scan_start_scan`을 호출합니다. `WHERE (CASE WHEN i.denom <> 0 THEN (SELECT MAX(s.v) FROM s WHERE s.k = 100 / i.denom) ELSE 999 END) > 0`이나 `o.flag = 0 OR ...` 쿼리가 base에서는 3행 정상 반환되지만 HEAD에서는 `Attempt to divide by zero.` / 형변환 에러로 실패합니다. 조건부 가드 아래 상관 서브쿼리는 `qexec_sq_batch_arm`에서 `sq` 배치를 끄는 편이 안전해 보입니다.

4. `src/optimizer/query_planner.c:3930`
   `origin/develop`의 `bfb59bdd13`(CBRD-28111)과 `query_planner.{c,h}`가 충돌합니다. CBRD-28111이 탐색 말미에 공유 `QO_INDEX_ENTRY->orderby_skip`을 비우고 플랜별 `plan->skip_orderby_opt`를 도입했으므로, 리베이스 시 `qo_plan_saves_sort`도 `plan->skip_orderby_opt == QO_PLAN_SKIP_ORDERBY_USE`를 검사하고 `qo_iscan_cost`의 `limit_whole_*_cost`와 `bitmap_gain` 차감 순서를 맞춰야 하는 것으로 보입니다.

5. `src/optimizer/query_planner.c:10592`
   `qo_find_best_parallel_driving_plan_on_info`가 `info->best_no_order`만 순회해 `bitmap_heap_pass`에서 `info->best_bitmap`에 담긴 병렬 드라이빙 플랜을 보지 않습니다. 의도한 제한인지 확인 부탁드립니다.

6. `src/optimizer/query_planner.c:492`
   NIT: `L492-497` 정적 함수 전방 선언 순서가 파일 내 정의 순서(`L3887-4122`)와 다릅니다. `src/query/query_executor.c:12663-12679` 전방 선언도 정의 순서(`L12923-14389`)와 맞춰 두면 어떨까요?

7. `src/query/query_executor.c:12883`
   `qexec_nl_batch_free` (`L12883-12909`), `qexec_nl_batch_seen` (`L12955`), `qexec_sq_batch_arm` (`L14003, 14015`), `qexec_sq_batch_free` (`L14042-14064`), `scan_manager.c:7224-7225`에서 `free()`를 직접 호출합니다. 기존 코드 관례대로 `free_and_init()`으로 맞추는 편이 좋아 보입니다.

8. `src/query/parallel/px_scan/px_scan_input_handler_index.cpp:25`
   `scan_bitmap_marks` 이동 뒤 `px_scan_input_handler_index.{hpp:33-43,cpp:25-36}`에 미사용 헤더(`heap_file.h`, `list_file.h`, `log_impl.h`, `mvcc.h`, `<algorithm>` 등)가 남아 있고, `px_scan_input_handler_index.hpp:39-43`과 `scan_manager.h:53-56`에서 C++ 표준 헤더가 프로젝트 헤더 뒤에 놓여 있습니다. 함께 정리하면 어떨까요?

9. `src/query/parallel/px_scan/px_scan_task.cpp:745`
   `m_bitmap_fixes.fetch_time`을 누적하지만 `L1608-1610`에서 읽거나 병합하지 않습니다. 사용하지 않는 필드이면 누적을 빼거나 통계에 연결하는 편이 깔끔해 보입니다.

10. `src/query/xasl.h:966`
    NIT: 주석이 삭제된 `qo_plan_decide_bitmap_heap_scan ()`을 가리키고 있습니다(`qo_bitmap_heap_gain ()`). `src/query/scan_manager.c:7528,7585`의 `bitmap_init_on_main` 주석도 `scan_bitmap_marks::init ()`으로 맞춰 주시면 좋겠습니다.

---

## CUBRID/cubrid-testcases#4318 (HEAD `5b3d5ef152d430d6900a68f234129d3f000a539a`)

- Review event: `REQUEST_CHANGES` (local draft only)
- Note: 기존 미해결 스레드(`soheejung-cs` Case 6 `-494`, `shparkcubrid` Case 14 `show trace` 및 배치 조인 TC, `HyunukLee` 배치 조인 TC)는 중복 게시하지 않고 기존 스레드에서 답변 권장.

### Inline comments

1. `sql/_36_guava/cbrd_28032/cases/cbrd_28032_batch_join_row_state.sql:1`
   배치 조인 `sq` 배치 경로의 회귀 검증을 위해 (1) `memoize` + `sq` 배치에서 반복 키가 첫 배치 직후 따뜻한 버퍼로 들어오는 케이스(`count`/`sum` 및 `MEMOIZE hit/miss` 확인), (2) `CASE WHEN i.denom <> 0 THEN (SELECT ... 100 / i.denom) ELSE ...` 및 `o.flag = 0 OR ...` 단락 가드 상관 서브쿼리 케이스를 추가하면 어떨까요?

---

## CUBRID/cubrid-testcases-private-ex#5007 (HEAD `603d3b96a415358a3b12075f160a10e5db09b538`)

- Review event: `COMMENT` (local draft only)

### Top-level comment

PR 제목에 이전 트레이스 항목명 `nlbatch`가 남아 있어 `readahead`로 맞춰 주시면 좋겠습니다.
