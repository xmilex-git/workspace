# unit_tests/oos 벤치마크 — 유닛테스트 형식의 기준 (#698)

develop `c5d82b8d42`(2026-12-10)의 `unit_tests/oos/`를 읽고, 같은 커밋을 `-DUNIT_TESTS=ON` optdebug로 빌드해 ctest를 돌린 결과다.
빌드 트리 `~/dev/cubrid-worktree/develop-698/build_unit_optdebug`, 설치본 `~/optdebug/CUBRID-develop-698-unit`, 이 호스트
(32코어, 측정 중 load 5–33). 이 보고서가 `cubrid-unit-test` 스킬(`.agents/skills/cubrid-unit-test/`)의 근거다.

## 1. 나눈 구조 — 층

| 층 | 무엇을 띄우나 | 파일 수 | 기준 (CMakeLists 주석과 AGENTS.md) |
|---|---|---|---|
| 순수 로직 | 없음 | `test_oos_record_flags`, `test_oos_read_time_bound`, `test_byte_span_writer`, `test_oos_tde_gate`, `test_oos_reference_errors` | DB 없이 판정되는 함수(비트 분리, 시간 경계, 할당 실패 주입) |
| `SA_MODE` (`ServerEnv`) | `db_restart`로 SA 서버 | `SA_MODE_TESTS` 17개(위 순수 로직 포함) | 저장 계층(OOS 파일, 힙 연동)을 한 스레드로 |
| `SERVER_MODE` (`ServerModeEnv`) | `boot_restart_server`, vacuum·데몬 동작 | `SERVER_MODE_TESTS` 9개 | MVCC, 스레드, vacuum이 필요한 경우 |
| `sql/` (`SqlServerEnv`) | SA 클라이언트 + SQL | `sql/test_oos_sql_*.cpp` 18개(glob) | SQL에서 보이는 결과 |
| `CS_MODE` 단독 | 없음(클라이언트 라이브러리만) | `test_oos_sql_log_cache`, `test_oos_repl_retry` | DB 연결 없이 클라이언트 쪽 상태(로그 캐시, applylogdb 재시도) |
| 자기 DB를 만들고 죽임 | 포크한 자식이 부팅, 바이너리 실행 | `test_oos_server_crash_recovery`, `sql/test_oos_sql_crash_recovery`, `test_oos_workspace` | 로깅을 끄거나, 쓰는 프로세스를 죽이거나, DB를 손상시키는 테스트(CBRD-26950 주석) |
| 스크립트 | bash/python | `test_oos_trigger_threshold.sh`(항목 4), `test_storage_format_guard.sh`, `test_unittestdb_lifecycle.sh`, `test_oos_concurrent_insert*.py`(항목 4) | C++로 몰기 어려운 다중 세션, 볼륨 헤더 패치 |

## 2. 형식

- 파일 `test_oos_<기능>.cpp`, 파일마다 자기 `main ()`에서 `::testing::InitGoogleTest`와 층의 환경을 건다. `GTest::gtest`를 링크하고
  `gtest_main`은 쓰지 않는다. cpp 46개, `TEST` 576개, 파일당 1–49개(중앙값 9).
- 공용 헤더: `test_oos_common.hpp`(`ServerEnv`, 생성 파일 정리), `test_oos_server_common.hpp`(`ServerModeEnv`, 전역 `thread_p`),
  `test_oos_error_log.hpp`(테스트가 연 에러 로그 파일 찾기), `test_oos_utils.hpp`, `test_oos_log.hpp`,
  `sql/test_oos_sql_common.hpp`, `sql/test_oos_persisted_identity.hpp`, `sql/test_oos_sql_heap_fixture.hpp`.
- `bridge_*`: 엔진의 파일 static 함수를 `#if defined(CUBRID_UNIT_TEST_ENABLED)` 래퍼로 연다. 테스트에서 쓰는 이름 37개,
  `oos_file.cpp`에 13곳, `heap_file.c`에 8곳.
- 검사는 `EXPECT_*`/`ASSERT_*`이다. `assert (`는 테스트 cpp 6개에 남아 있다(`test_oos.cpp`, `test_oos_eager_diagnostics.cpp`,
  `test_oos_real_vacuum_server.cpp`, `test_oos_reference_errors.cpp`, `test_oos_vacuum_server.cpp`, `sql/test_oos_sql_crash_recovery.cpp`).
  `ServerEnv`는 부팅 결과를 `assert`로 본다(`test_oos_common.hpp:76`). 그래서 release 빌드에서는 부팅 실패를 못 보고,
  OOS는 assert가 켜진 빌드(debug, optdebug)에서만 돈다.

## 3. CMake

- `SA_MODE_TESTS`/`SERVER_MODE_TESTS` 목록의 `foreach`는 실행 파일만 만들고, 등록은 따로 한다(`add_test` 후 `set_tests_properties`).
  `sql/`은 glob이다. CS 테스트는 하나씩 선언한다.
- `add_test` 88개(`ctest -N -R oos` 88), 그중 픽스처 셋업 9개. 한 바이너리를 `--gtest_filter`로 여러 항목에 나눈다:
  `test_oos_real_vacuum_server` 9항목, `test_oos_workspace` 6항목, `test_oos_update_reuse_server` 3항목,
  `test_oos_sql_deferred_write` 5항목. 모두 TIMEOUT 60초 안에 맞추기 위해서다.
- `oos_check_test_timeouts`(`cmake_language(DEFER CALL ...)`): TIMEOUT이 1–60초가 아닌 항목이 있으면 configure를 멈춘다.
- `FIXTURES_SETUP/REQUIRED/CLEANUP`: 공유 `OOS_DB`(unittestdb)와 격리 DB 6개(`oosnologdb`, `oosrecoverydb`, `oosservercrashdb`,
  `oosserialdb` 4K 페이지, `oosformatdb`, `oosconcurdb`).
- 직렬화: SA는 `RESOURCE_LOCK OOS_SHARED_UNITTESTDB`, SERVER와 `sql/`은 `RUN_SERIAL TRUE`, 픽스처 셋업과 정리는
  `RESOURCE_LOCK OOS_DATABASES_REGISTRY`(databases.txt)이다. CMakeLists 끝의 루프가 픽스처를 쓰는 모든 항목을 `RUN_SERIAL`로 만든다.
- 모든 항목에 `CUBRID_CALL_STACK_DUMP_ON_ERROR=no`를 건다.

## 4. 픽스처

- `scripts/setup_unittestdb.sh`: `$CUBRID/conf/cubrid.conf`에서 예전 픽스처 섹션을 지우고 백업한 뒤 자기 섹션을 붙이고, 끝나면
  백업을 되돌린다. 있는 unittestdb는 그대로 다시 쓴다. `createdb --db-volume-size=20M --log-volume-size=20M`.
- 정리 스크립트는 자기 셋업이 만든 DB만(receipt 파일) `server stop`과 `deletedb`를 한다.
- 결과: OOS 테스트는 설치본의 conf와 databases.txt를 고친다. 그래서 같은 빌드의 scratch 설치본에서만 돌린다.
  fork의 `unit_tests/fold`(ws-697, `fold_test_env.hpp`)는 바이너리마다 자기 CUBRID 루트를 두므로 설치본을 고치지 않는다.
  둘의 비교는 스킬 `LAYERS.md`에 있다.

## 5. 역학 — 시점 의존 상황을 결정적으로

| 수단 | 예 |
|---|---|
| 엔진 훅 | `oos_test_set_reclaim_postpone_hook`(원자적 함수 포인터, `oos_file.cpp`), `oos_test_set_reclaim_fail_stop_hook` |
| 환경변수 파라미터 | `CUBRID_PAGE_LATCH_TIMEOUT_IN_MSECS=2000;CUBRID_FAULT_INJECTION_IDS=800000;CUBRID_VACUUM_WORKER_COUNT=1` (`test_oos_real_vacuum_latch_timeout*`) |
| 마감 시간까지 폴링 | `wait_for_vacuum (pred, timeout_sec)`: 100ms마다 확인. 일어나면 안 되는 일은 짧은 폴링이 false로 남는지 본다(`drained_early`) |
| 포크한 자식 | 크래시 복구: 자식 부팅, kill, 다음 자식이 재시작해 확인 |
| `sleep` | 6개 파일, 폴링 루프 안에서만 쓴다 |
| Python 드라이버 | 다중 세션 동시 insert(8세션 × 1500행, 3라운드)에만 쓴다 |

## 6. 실행 시간 (develop `c5d82b8d42`, optdebug, `UNIT_TESTS=ON`, `ctest -j 8`)

- 전체 116항목, wall 281초. 항목별 시간의 합은 471초다(RUN_SERIAL 때문에 병렬 효과가 작다).
- OOS 89항목(픽스처 15개 14초 포함), 합 329초. OOS가 아닌 27항목, 합 142초.
- 분포: 1초 미만 58, 1–5초 33, 5–15초 15, 15–30초 8, 30초 초과 2. 상위: `test_lockfree_hashmap` 41.3초,
  `test_radix_sort` 38.1초, `test_lockfree_cqueue` 25.5초, `test_oos_trigger_threshold` 22.1초, `test_oos_workspace_lob` 20.2초.
- develop에서 이미 실패하는 3개(gha-ci는 유닛테스트를 돌리지 않는다):
  - `test_packing`: `free(): invalid pointer` abort
  - `test_oos_reference_errors`: `InlineReferencesUseZeroHeapAllocations` 실패(할당 17회, 기대 0)
  - `test_radix_sort`: `db_make_numeric` digits assertion으로 abort
- 로그(`.git_ignored_dir/scratch/ws-698/ctest_full_1.log`)는 세션 정리 때 지웠다. 재현은 `just unit-build optdebug` 뒤 `just unit-test optdebug`로 한다(#700).

## 7. 성장 방식

- `git log -- unit_tests/oos`: 커밋 24개(2026-11-20 #7990 도입부터 12-10까지). 그중 22개가 `src/` 수정과 테스트를 한 커밋에 담는다.
  테스트만 바꾼 커밋은 2개(CBRD-28273 #8953 serial 테스트 추가, CBRD-27539 #8765 문서)다.
- 한 PR이 테스트를 더하는 모양:
  - 기존 파일에 `TEST`를 더한다: `test_oos_bestspace.cpp` +328줄(c5d82b8d42), `test_oos_identity_stamp.cpp` +305줄(a75eb7b072).
  - 새 바이너리와 CMake 등록을 더한다: `test_oos_spacedb.cpp`(a2e7633c6e), `test_oos_repl_retry.cpp`(a63d6b67f2),
    `test_pgbuf_conditional_latch_server.cpp`(18607263cc).
  - 큰 시점 의존 수정은 `--gtest_filter` 항목과 훅을 함께 더한다: 5dd6bdfd93 CBRD-28022는 `test_oos_real_vacuum_server.cpp` +498줄,
    reclaim hold 훅, 크래시 복구 항목을 더했다.
- 실패 재현 테스트를 먼저 두는지: 한 커밋 안에 수정과 테스트가 같이 들어오므로 히스토리로는 순서가 보이지 않는다. 수정을
  되돌린 빌드에서 그 테스트가 실패하는지는 8절에서 잰다.

## 8. 선택 실행 실측

### 지도
- 트리: `build_unit_coverage`(optdebug + `--coverage -fPIE`, `just unit-build coverage`), 설치본 `~/coverage/CUBRID-develop-698-unit`.
  처음에는 coverage preset(-O0)으로 만들었는데, 항목이 몇 배 느려졌고(`test_lockfree_cqueue` 181초, optdebug 25.5초)
  TIMEOUT에 걸려 죽은 항목은 카운터를 남기지 않아서 바꿨다(스킬 P17).
- `just unit-map`: 픽스처를 뺀 99항목을 하나씩 돌렸다. 항목 시간 합 1168초(항목마다 자기 픽스처 포함), 지도 파일 29MB.
  실패 4개: develop에서 원래 실패하는 3개, 그리고 `test_lockfree_hashmap`(TIMEOUT 300초에 걸려 카운터 없음).
  같은 항목의 시간은 optdebug의 1.9배(중앙값), p90 3.5배였다(지도 쪽은 항목마다 픽스처를 따로 돈다).

### 세 후보
- (a) 파일 소유표: 지도에서 "바뀐 파일을 실행한 항목"으로 근사하면, 커밋 6개 모두 67–68/99항목(map 기준 523–524초 / 1168초)을 고른다.
  `src/storage/oos_file.cpp`를 실행하는 항목이 67개다. 손으로 쓰는 LABELS 표는 이보다 좁을 수 없다(실행하는 파일을 빼면 놓친다).
- (b) code-index `callers` 폐포: `oos_alloc_page_with_reclaim`에서 깊이 5까지 13개 함수로 작다. 그러나 폐포는 테스트를 모른다.
  함수에서 테스트로 가는 연결에는 실행 기록(= c)이나 손으로 쓴 표(= a)가 따로 필요하다.
- (c) 커버리지 지도: 바뀐 함수의 줄을 실행한 항목. 함수 하나를 바꿨을 때 고르는 항목 수(지도에서 계산):

| 파일 | 함수 | 어떤 항목이든 실행한 함수 | 함수당 항목 중앙값 (p25 / p75) | map 기준 초(중앙값) |
|---|---|---|---|---|
| `src/storage/oos_file.cpp` | 148 | 134 | 18 (2 / 50) | 131 |
| `src/storage/heap_oos.cpp` | 28 | 26 | 10 (3 / 34) | 83 |
| `src/query/vacuum.c` | 185 | 144 | 16 (13 / 65) | 183 |
| `src/storage/heap_file.c` | 556 | 375 | 67 (7 / 67) | 523 |
| `src/storage/page_buffer.c` | 313 | 216 | 67 (20 / 67) | 523 |

  부팅 경로의 함수(heap_file, page_buffer)는 OOS 항목 거의 전부(67)에 걸린다.

### 누락 검사 (수정 되돌림)
develop의 OOS 수정 커밋에서 `src/`만 되돌리고 테스트는 남긴 채 빌드했다. 실행마다 픽스처 DB를 지우고 시작했다
(첫 시도는 크래시한 실행의 unittestdb가 다음 실행으로 넘어가 무효, 스킬 P19). 스크립트는 `tools/unit-select/miss-check`다(당시의 scratch 스크립트를 옮겼다).

| 커밋 | 고른 항목 | 선택 시간 | 전체 실행 / 고른 실행 | 전체가 잡은 새 실패 | 고른 실행이 잡았나 |
|---|---|---|---|---|---|
| `20fbea5e1e` CBRD-28036 | 67/99 | 1.7초 | 299초 / 255초 | `test_oos_growth_sweep` | 예 |
| `e313dbb79a` CBRD-28550 | 68/99 | 2.7초 | 285초 / 253초 | `test_oos_sql_visible_version` | 예 |
| `a75eb7b072` CBRD-27981 | 67/99 (exit 2) | 1.6초 | 294초 / 277초 | 45항목 | 42개가 고른 실행에서도 실패. 나머지 3개(`test_oos_boundaries`, `test_oos_delete`, `test_oos_reclaim`)도 골랐지만, 고른 실행에서는 앞쪽(2–4번째)에 돌아 통과했고 전체 실행에서는 다른 항목이 공유 DB를 깨뜨린 뒤인 102–105번째에 abort했다. 순서에 따른 연쇄이고 선택 누락이 아니다 |

- develop에서 원래 실패하는 `test_packing`, `test_radix_sort`, `test_oos_reference_errors`는 비교에서 뺐다.
- `c5d82b8d42`, `63904583d1`, `1006529926`은 `src/`만 되돌리면 테스트가 새 함수를 불러서 빌드되지 않았다(스킬 P20).
- `a75eb7b072`과 `e313dbb79a`의 exit 2(uncovered)는 되돌림 방향 때문에 생긴 것이다. HEAD에서 지운 옛 함수가 되살아나서
  지도에 없는 함수가 됐다. 정방향 변경이라면 "새 함수에 테스트를 더하라"는 신호가 된다.

### 판단
- (c)만 누락 0이고(측정한 3커밋) 함수 단위로 좁다. (a)는 OOS 파일 하나에 67항목이고 (b)는 테스트 연결이 없다. 선택에 드는 시간은 1.6–2.7초다.
- 이번에 측정한 세 수정은 공통 경로의 함수를 바꿔서 OOS 안에서는 고른 항목이 67/99로 컸고, 시간도 10–15%만 줄었다.
  함수 하나짜리 변경이면 `oos_file.cpp`에서 중앙값 18항목(map 기준 131초)이다. 부팅 경로를 바꾸면 거의 전체다.
