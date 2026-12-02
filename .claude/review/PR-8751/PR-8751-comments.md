# PR #8751 post-ready comments

- 대상: CUBRID/cubrid#8751, commit `e4da2c73ea03d079973526171a2129b2dc97cc21`
- 리뷰 이벤트: Approve (본문 1 + 인라인 8) - 2026-11-25 게시, review 6056773443
- TC PR(cubrid-testcases#4460, cubrid-testcases-private-ex#5161): 빈 draft, 리뷰 없음
- 기존 코멘트: github-actions 봇 2건, greptile 요약 1건과 인라인 1건(`AGENTS.md:25`, 일부 단위 테스트가 `add_test()`로 등록되지 않아 `ctest`가 돌리지 않는다는 지적). 인라인 2와 같은 줄이지만 내용이 다르다(CI가 단위 테스트를 돌리지 않는다는 사실). 답글 대상 없음
- 각 인라인의 suggestion 블록은 원래 줄을 그대로 두고 아래 줄을 덧붙인다 (payload는 `.git_ignored_dir/scratch/pr8751/review-payload.json`)

## 본문

루트가 216줄에서 32줄로 줄었고, 두 문서가 인용한 경로와 `check.yml`·`codestyle.sh`·`gha-ci.yml`·`cs/CMakeLists.txt` 설명은 head(`e4da2c73ea`) 트리와 대조했을 때 모두 맞았습니다.

한 가지만 확인 부탁드립니다. `src/base/AGENTS.md` 5, 41, 169행이 아직 루트 `AGENTS.md`의 coding style / "6-place procedure"를 가리키는데, 그 내용은 이 PR에서 `src/AGENTS.md`로 옮겨졌습니다. 파일은 있어서 링크 검사는 통과하지만 읽는 쪽은 절차를 찾지 못합니다. 세 줄만 `src/AGENTS.md`로 바꾸는 것은 어떨까요?

인라인 코멘트는 에이전트로 엔진 작업을 하면서 실제로 걸렸던 것들 가운데 두 문서에 있으면 좋겠다 싶은 것들입니다. 근거 줄은 모두 같은 head에서 확인했고, 필요한 것만 골라 반영하셔도 됩니다.

## 인라인 1: `AGENTS.md:24`

`release`는 `RelWithDebInfo`로 빌드해서 `-Werror`가 붙고 assert가 빠집니다. `debug`와 `optdebug`는 `-Werror`가 없고 assert가 살아 있습니다 (`CMakeLists.txt`의 `CMAKE_BUILD_TYPE MATCHES "Release|RelWithDebInfo"`, `-DNDEBUG`). 회귀 CI도 `shell`/`sql`/`medium`은 optdebug 빌드에서, `sql_by_cci`는 release 빌드에서 돕니다. #8213 작업 중에 optdebug 쪽 컴파일은 깨끗했는데 release 빌드가 `-Werror=maybe-uninitialized`로 멈춘 적이 있습니다. 아래 한 줄을 추가하는 것은 어떨까요?


추가하는 줄:

```markdown
- **Build modes**: `release` (`RelWithDebInfo`) is the only mode compiled with `-Werror` and it compiles asserts out (`-DNDEBUG`); `debug` and `optdebug` keep asserts and do not fail on warnings (`CMakeLists.txt`). Regression CI runs `shell`, `sql`, and `medium` on the `optdebug` build and `sql_by_cci` on `release` (`.github/workflows/gha-ci.yml`). Build `release` and one assert-enabled mode before reporting a clean build.
```

## 인라인 2: `AGENTS.md:25`

`.github/`, `.circleci/`, `Jenkinsfile` 어디에도 `UNIT_TESTS`나 `ctest`가 없어서, 단위 테스트는 어느 CI도 빌드하거나 돌리지 않습니다. 이 줄 끝에 그 사실을 붙이는 것은 어떨까요?

- 줄 끝에 붙이는 문장:

```
No CI workflow configures `UNIT_TESTS` or runs `ctest`, so run the affected module's tests locally.
```

## 인라인 3: `AGENTS.md:27`

debug 칸은 `-m optdebug`로 빌드하고(`gha-ci.yml`의 build matrix), CircleCI workflow는 develop 계열에서 `when: false`입니다. 그리고 regression tests를 돌리라고 쓰는데 러너와 케이스 저장소, `tc/pr-<N>`가 문서에 없습니다. CTP는 정리 단계에서 `pkill cub`와 `kill -9 $(ps -u $USER ...)`를 실행합니다(`cubrid-testtools`의 `CTP/common/script/util_common.sh`). 개발 계정에서 그대로 돌리면 다른 포트에 띄워 둔 서버까지 죽습니다. 진입점과 이 주의를 같이 넣는 것은 어떨까요?

- 줄 안에서 바꾸는 말: `builds release/debug artifacts` -> `builds `release` and `optdebug` (packaged as debug) artifacts`
- 줄 안에서 바꾸는 말: ``.circleci/config.yml`;` -> ``.circleci/config.yml` (its workflow is disabled with `when: false` on develop's lineage);`

추가하는 줄:

```markdown
- **Regression suites locally**: the runner is CTP in `CUBRID/cubrid-testtools`, and the `sql` and `medium` cases live in `CUBRID/cubrid-testcases`. Testcase changes for PR `<N>` go to the bot-created `tc/pr-<N>` branch (`.github/workflows/tc-branch-sync.yml`), and CI takes its cases from that branch. On a PR, the comment `/run shell|sql|medium|sql_by_cci|all` starts a suite and `/run rerun <run id>` re-runs what that run left failed or unrun.
- **CTP ends other processes**: its cleanup runs `pkill cub` and `kill -9` over the invoking user's processes (`CTP/common/script/util_common.sh` in `cubrid-testtools`). Run CTP only in a container or under a dedicated account, never as a user that owns other CUBRID servers.
```

## 인라인 4: `src/AGENTS.md:43`

`SERVER_MODE`의 `db_private_alloc`/`db_private_free`는 `db_private_get_heapid_from_thread (thrd)`로 그 스레드의 heap을 씁니다. 병렬 워커가 할당한 버퍼를 요청 스레드가 해제하면 두 heap이 같이 깨지고, 증상은 한참 뒤 다른 자리에서 나옵니다. `PEEK`도 같은 소유권 문제입니다. 레코드 쪽은 `src/storage/docs/heap-record-pages.md`에 있는데, 리스트 파일 튜플(`qfile_retrieve_tuple`은 peek이면 `size 0`으로 페이지 안을 가리키게 합니다)과 `fetch_peek_dbval`은 문서에 없습니다. 아래 두 줄은 어떨까요?


추가하는 줄:

```markdown
  - `db_private_alloc` memory belongs to the allocating thread's private heap in `SERVER_MODE` (`db_private_get_heapid_from_thread ()`): free it on the same thread. A buffer that crosses threads (parallel worker ↔ requester) is allocated by the thread that frees it, or with `malloc`. In `CS_MODE` the same call is `db_ws_alloc`.
  - `PEEK` results are borrowed, not owned: a peeked `RECDES` points into the fixed page (see `src/storage/docs/heap-record-pages.md`), a peeked `QFILE_TUPLE_RECORD` points into the list scan's current page with `size == 0`, and `fetch_peek_dbval ()` returns a value the caller does not own. Never free or realloc a peeked pointer; use `COPY` / `fetch_copy_dbval ()` for anything that must outlive the page fix or the next fetch.
```

## 인라인 5: `src/AGENTS.md:46`

에러 컨텍스트는 스레드마다 따로 있어서(`cuberr::context::get_thread_local_context ()`), 워커 스레드의 `er_set`은 클라이언트에 답하는 스레드에 보이지 않습니다. `src/query/parallel/`은 워커가 `move_top_error_message_to_this ()`로 메시지를 넘기고, 요청 스레드가 `wait_workers ()` 뒤에 자기 컨텍스트로 swap합니다. 이 인계가 없으면 워커가 세운 에러 메시지는 클라이언트까지 가지 않습니다. 한 줄 추가하는 것은 어떨까요?


추가하는 줄:

```markdown
  - The error context is per thread (`cuberr::context`): an `er_set` on a worker thread is not visible to the thread that answers the client. Hand the error over as `src/query/parallel/` does — the worker calls `move_top_error_message_to_this ()`, and the requester swaps it into its own context after `wait_workers ()`.
```

## 인라인 6: `src/AGENTS.md:69`

네 단계 외에 XASL을 고칠 때 걸리는 자리가 세 군데 더 있습니다. 필터 인덱스의 `pred_stream`과 함수 인덱스의 `expr_stream`은 카탈로그에 저장되어 `stx_map_stream_to_filter_pred ()`/`stx_map_stream_to_func_pred ()`로 다시 읽히므로 스트림 레이아웃 변경은 디스크 포맷 변경이기도 합니다. 실행이 끝난 clone은 `xcache_retire_clone ()`이 `qexec_clear_xasl ()`만 거쳐 풀에 돌려놓고, 병렬 스캔 워커도 같은 풀에서 꺼냅니다. `ER_QPROC_INVALID_XASLNODE`는 클라이언트가 `xasl_id`를 버리고 다시 컴파일하게 만듭니다(`db_vdb.c`). 아래처럼 붙이는 것은 어떨까요?


추가하는 줄:

```markdown
  - Stream layout is also an on-disk format: filter-index predicates (`pred_stream`) and function-index expressions (`expr_stream`) are stored in the catalog and read back with `stx_map_stream_to_filter_pred ()` / `stx_map_stream_to_func_pred ()`.
  - XASL clones are reused across executions and sessions: `xcache_retire_clone ()` resets a clone only through `qexec_clear_xasl ()`, and parallel scan workers take clones from the same pool. Reset any per-execution state you add to a node there.
  - `ER_QPROC_INVALID_XASLNODE` makes the client drop its `xasl_id` and recompile (`src/compat/db_vdb.c`); do not reuse it for an unrelated "cannot happen" check.
```

## 인라인 7: `src/AGENTS.md:70`

`recovery.h`의 `LOG_RCVINDEX` 값은 로그 레코드에 그대로 기록되어(`log_record.hpp`의 `rcvindex`), 중간에 끼워 넣으면 기존 로그의 복구 함수가 어긋납니다. 파일 머리의 RULE 주석도 끝에만 추가하라고 합니다. 디스크 레이아웃을 바꾸면 `release_string.c`의 `disk_compatibility_level`을 올려야 합니다. 이 두 가지를 한 줄로 두는 것은 어떨까요?


추가하는 줄:

```markdown
  - Log and disk formats: add new `LOG_RCVINDEX` entries only at the end of the enum in `src/transaction/recovery.h` (the index is written into log records), and raise `disk_compatibility_level` in `src/base/release_string.c` when an on-disk layout changes.
```

## 인라인 8: `src/AGENTS.md:76`

성능에 민감한 경로에 대한 줄이 두 문서에 없어서 짧은 묶음을 제안드립니다. 세 번째 줄은 #8490에서 겪은 것입니다. 인덱스 스캔의 key loop에서 헬퍼를 빼냈더니 `inline`만으로는 인라인되지 않았고(1,888바이트, 호출자 2곳), 커버링 스캔의 `instructions:u`가 release 빌드에서 +1.2%였다가 `inline __attribute__ ((ALWAYS_INLINE))` 뒤 +0.3%가 됐습니다. 네 번째 줄은 `perf_monitor.h`가 이미 쓰는 방식입니다(`thread_p->m_px_stats[offset] += amount`). 이런 절을 추가하는 것은 어떨까요?


추가하는 줄:

```markdown
- **Performance-sensitive paths** (scans, predicate evaluation, aggregation, any per-row or per-key loop):
  - State a performance claim with its measurement, taken on a `release` build, and never compare numbers across build modes.
  - Keep work the plan already fixes out of the loop: no per-row re-test of a plan-time-constant condition and no unconditional out-of-line call per row.
  - A helper split out of a hot loop in `libcubrid` can stay out of line even when marked `inline`; define it `inline __attribute__ ((ALWAYS_INLINE))` (`src/base/porting_inline.hpp`) and confirm with `nm` that its symbol is gone.
  - Worker threads accumulate statistics in their own buffer and merge once when they finish (`thread_p->m_px_stats` in `src/base/perf_monitor.h`); the shared per-transaction array is updated without atomics.
```
