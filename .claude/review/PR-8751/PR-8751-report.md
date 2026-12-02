# PR #8751 코드 리뷰 보고서

**PR:** [CUBRID/cubrid#8751](https://github.com/CUBRID/cubrid/pull/8751)
**제목:** [CBRD-27539] Rewrite root and src AGENTS.md against live codebase
**작성자:** vimkim
**HEAD SHA:** `e4da2c73ea` (develop merge-base `cbed1d5707`)
**JIRA:** CBRD-27539 (Sub-task, Confirmed) / 연관: 상위 CBRD-27537
**TC PR:** CUBRID/cubrid-testcases#4460 (`tc/pr-8751` 1532357e, 빈 draft) / CUBRID/cubrid-testcases-private-ex#5161 (52113a51, 빈 draft)
**리뷰 일시:** 2026-11-25
**리뷰 결정:** 엔진 PR Approve (본문에 Finding 1, 인라인 8건에 Finding 2와 S1~S5, S7~S11, S13을 팁 형태로) / TC PR 2건 리뷰 없음 (빈 draft) / S6, S12와 하위 AGENTS 후속 후보 7건은 게시하지 않음

> **TL;DR** (Non-blocking): 문서 두 개만 바꾸는 PR이고, 본문이 인용한 경로 44개와 CI·CMake 주장은 head 트리와 모두 맞는다. `src/base/AGENTS.md` 3곳이 이번에 루트에서 지워진 절을 아직 가리킨다. 막을 결함은 없어 Approve하고, 에이전트가 실제로 걸리는 함정 가운데 두 문서에 없는 것을 S1~S13 제안으로 붙인다.

## Summary

- **변경 요약**: 루트 `AGENTS.md`를 216줄에서 32줄로 줄여 진입점·공통 원칙·검증 진입점·보고 기준만 남기고, `src/AGENTS.md`에 빌드 모드 경계·CMake 등록·할당자 짝·예외 변환·include 검사·모듈 간 영향 확인을 모았다.
- **주요 이슈**: `src/base/AGENTS.md`가 "6-place procedure (see root AGENTS.md)"를 가리키는데 그 절차는 이제 `src/AGENTS.md`에 있다.
- **확인 필요 사항**: 회귀 테스트를 "돌리라"고 쓰면서 어디서 어떻게 돌리는지(CTP, `tc/pr-<N>`)는 두 문서 어디에도 없다 (S3, S4).

---

## Findings

### Non-blocking (should consider)

1. `src/base/AGENTS.md:5,41,169` — 세 줄이 루트 `AGENTS.md`의 "coding style, anti-patterns, error handling", "6-place procedure"를 가리키는데, 이 PR이 그 절들을 루트에서 지우고 에러 코드 절차를 `src/AGENTS.md`로 옮겼다. 파일은 존재해서 링크 검사는 통과하지만 읽는 쪽은 절차를 찾지 못한다. `src/AGENTS.md`로 바꾸는 3줄 수정이면 된다.
   ```
   src/base/AGENTS.md:41  ... Adding new codes requires 6-place update (see root AGENTS.md)
   src/base/AGENTS.md:169 | Add error code | `error_code.h` (see root AGENTS.md for 6-place procedure) |
   ```
2. 루트 `AGENTS.md` Regression CI 줄 — "builds release/debug artifacts"라고 쓰지만 debug 칸은 `-m optdebug`로 빌드한다 (`gha-ci.yml:519` `args: "-m optdebug"`, `build.sh:454`가 패키지 이름만 debug로 바꾼다). 같은 줄의 CircleCI는 develop 계열에서 `when: false`다 (`.circleci/config.yml:583`). "Legacy or supplementary" 대신 사실을 적으면 "live 설정을 확인하라"는 같은 문서의 원칙과 맞는다.

### 추가 제안 (workspace 지식에서 뽑은 것; 근거 줄은 head `e4da2c73ea`에서 확인, S4는 cubrid-testtools develop `8af4f3b`)

루트 `AGENTS.md` (Build & Verification / Reporting):

- **S1. 빌드 타입의 뜻.** release는 `-DNDEBUG`로 assert가 빠지고 (`CMakeLists.txt:229`), 회귀 CI는 `shell`/`sql`/`medium`을 optdebug(assert 켜짐)에서, `sql_by_cci`를 release에서 돌린다 (`gha-ci.yml:146-171` `build_mode`). "release에서는 에러, optdebug에서는 assert로 죽는" 변경이 CI에서 처음 드러난다. 한 줄: "assert-enabled build is what CI runs; verify on `-m optdebug` as well as release".
- **S2. `-Werror`는 release 빌드에만 붙는다** (`CMakeLists.txt:615-617`, `CMAKE_BUILD_TYPE MATCHES "Release|RelWithDebInfo"`; `build.sh`의 release는 `RelWithDebInfo`, optdebug는 `OptDebug`). debug/optdebug만 빌드한 에이전트는 경고를 보고도 "빌드 통과"라고 보고하고, release 빌드에서 깨진다. `-Wmaybe-uninitialized`는 최적화 단계에서만 나와 `-fsyntax-only`로도 안 잡힌다 (workspace 사례: PR 8213 gate, 2026-10-23).
- **S3. 회귀 테스트의 진입점.** "run relevant ... regression tests"라고만 쓰고 도구와 저장소가 없다. CTP는 공개 저장소 `CUBRID/cubrid-testtools`, sql/medium 케이스는 `CUBRID/cubrid-testcases`, PR의 TC 변경은 봇이 만든 `tc/pr-<N>` 브랜치에 넣고 (`tc-branch-sync.yml`), CI는 그 브랜치의 케이스로 돈다 (`gha-ci.yml:947`). PR 코멘트 명령은 `/run shell|sql|medium|sql_by_cci|all`, `/run rerun <run id>`다 (`gha-ci.yml:268-283`).
- **S4. CTP를 호스트에서 돌리면 그 사용자의 프로세스가 죽는다.** CTP 정리 단계가 `pkill cub`와 `kill -9 $(ps -u $USER ...)`를 실행한다 (`cubrid-testtools` `CTP/common/script/util_common.sh:30,40`, `CTP/shell/init_path/init.sh:825`). 에이전트가 개발자 계정에서 CTP를 돌리면 다른 포트의 `cub_server`까지 죽는다. "컨테이너나 전용 계정에서만"이라는 한 줄이 안전 규칙으로 필요하다 (workspace 사고 2026-08-28).
- **S5. 단위 테스트는 어느 CI도 돌리지 않는다.** `.github/`, `.circleci/`, `Jenkinsfile`에 `UNIT_TESTS`·`ctest`가 0건이다. "Unit tests" 줄에 이 사실을 붙이면 "CI 초록 = 단위 테스트 통과"라는 오해가 없다.
- **S6. Reporting Results에 두 가지.** (a) 빌드 타입(release/optdebug)과 커밋을 결과와 함께 적는다. (b) 실행 경로를 바꾼 변경은 답만이 아니라 그 경로가 실제로 돌았다는 증거(plan, trace)를 붙인다. 폴백 경로로 조용히 돌아도 결과는 같기 때문이다.

`src/AGENTS.md`:

- **S7. `db_private_alloc`은 할당한 스레드의 힙에 속한다.** SERVER_MODE에서 `db_private_alloc`/`db_private_free`는 `db_private_get_heapid_from_thread (thrd)`로 그 스레드의 힙을 쓴다 (`memory_alloc.c` `hl_lea_alloc`/`hl_lea_free`). 병렬 워커가 할당한 것을 리더가 해제하면 두 힙이 함께 깨지고, 증상이 다른 커밋에서 나타나 bisect가 흔들린다 (workspace #307). 할당자 짝 목록에 "같은 스레드에서 해제, 스레드 사이에 넘기는 버퍼는 넘겨받는 쪽이 할당하거나 `malloc`" 한 줄. CS_MODE에서는 `db_ws_alloc`으로 바뀐다는 점도 같은 자리.
- **S8. 에러 컨텍스트는 스레드별이다.** 워커 스레드의 `er_set`은 요청 스레드에 보이지 않는다. 기존 코드는 워커가 메시지를 보관함으로 옮기고 (`px_interrupt.hpp` `move_top_error_message_to_this`) 리더가 자기 컨텍스트로 swap한다 (`px_scan.cpp:1988`). 새 워커 경로가 이 인계를 빠뜨리면 사용자는 원인 없는 `-495 Query execution failure`만 본다.
- **S9. XASL 변경 체크에 세 가지 추가.**
  - 저장되는 스트림: 필터 인덱스 `pred_stream`과 함수 인덱스 `expr_stream`은 카탈로그에 저장되고 (`class_object.c:847-850`) `stx_map_stream_to_filter_pred`/`stx_map_stream_to_func_pred`로 다시 읽힌다 (`btree_load.c:1266,1277`, `filter_pred_cache.c:424`, `partition.c:3380`). regu/pred/arith 스트림 레이아웃 변경은 직렬화 변경이면서 디스크 호환 변경이다.
  - 재사용되는 clone: 실행이 끝난 XASL clone은 `xcache_retire_clone`이 `qexec_clear_xasl`만 거쳐 풀에 돌려놓고 (`xasl_cache.c:2789,2884`), 병렬 스캔 워커도 같은 풀에서 꺼낸다 (`px_scan_task.cpp:749`). XASL 노드에 실행 중 상태를 더하면 `qexec_clear_xasl`에서 지워야 한다. 안 지우면 다른 세션의 다음 실행이 그 값을 읽는다 (CBRD-27484).
  - `ER_QPROC_INVALID_XASLNODE`는 일반 "있을 수 없는 경우" 에러로 쓰지 않는다. 클라이언트가 이 코드를 받으면 `xasl_id`를 버리고 다시 컴파일한다 (`db_vdb.c:3606-3613`, `execute_statement.c:16956`).
- **S10. Storage & transaction 줄에 복구 인덱스와 호환 레벨.** `recovery.h`의 `RV*` 열거는 로그에 기록되므로 끝에만 추가한다 (파일의 RULE 주석). 디스크 포맷을 바꾸면 `rel_disk_compatible` (`release_string.c:228`)을 올린다.
- **S11. 성능에 민감한 경로 (cpp-perf-rules에서).** 짧은 절 하나:
  - 성능 주장은 release 빌드의 측정값과 함께 적고, 서로 다른 빌드 타입을 비교하지 않는다.
  - 행마다 도는 루프(스캔, 술어 평가, 집계)에 계획 시점에 정해지는 값의 재검사나 무조건 호출되는 out-of-line 함수를 넣지 않는다.
  - `libcubrid`에서 루프 밖으로 뺀 헬퍼는 `inline`만으로 인라인되지 않는다. `inline __attribute__ ((ALWAYS_INLINE))` (`porting_inline.hpp:31`, src에서 35개 파일이 사용)을 정의에 붙이고 `nm`으로 심볼이 없는지 본다. PR #8490 실측: 커버링 스캔 `instructions:u` +1.2% -> +0.3%.
  - 워커의 통계는 스레드별로 모아 끝에서 한 번 합친다. `perf_monitor.h:1042`가 이미 `thread_p->m_px_stats`로 받고 있고, 공유 배열 `tran_stats[tran_index][offset] += amount` (`:1054`)는 원자적이지 않다.
- **S12. CI가 안 잡는 주석·선언 관례.** 주석에 `파일명:라인`을 쓰지 않고 심볼 이름을 쓴다. `.c` 파일의 static 프로토타입 블록은 정의 순서를 따른다. 리뷰에서 반복해서 지적되는 항목이다.
- **S13. `PEEK` 결과는 빌린 포인터다.** 슬롯 레코드 쪽은 head 문서에 이미 있다 (`src/storage/docs/heap-record-pages.md:105`, `storage-foundations.md:75`). 빠진 것은 storage 밖의 소비자다: `PEEK` 사용 631건 중 253건이 storage 밖이고 (query 187, transaction 46), `src/query/AGENTS.md`에는 소유권 언급이 0건이다. 리스트 파일은 `qfile_retrieve_tuple`이 peek일 때 레코드를 스캔의 현재 페이지 튜플에 `size 0`으로 묶고, COPY일 때만 `qfile_reallocate_tuple`로 버퍼를 잡는다 (`size == 0`이면 새로 할당, 아니면 realloc). 값 쪽은 `fetch_copy_dbval`만 "caller must clear"다. `src/AGENTS.md`는 storage 문서를 "`src/storage/`에서 작업할 때"만 읽으라고 하므로, 할당자 짝 줄에 일반 규칙 한 줄을 두는 자리가 맞다.

하위 `AGENTS.md` 후속 후보 (이 PR 범위 밖, CBRD-27537의 다른 하위 이슈용; workspace에서 develop으로 확인한 날짜 기준이며 head 재확인 전):

| 대상 | 내용 | workspace 근거 |
|---|---|---|
| `src/parser/` | 호스트 변수 노드는 재컴파일에서도 `PT_TYPE_MAYBE`이고, 재작성이 만든 사본은 원본과 같은 바인드 위치를 쓴다. 사본을 CAST로 감싸면 원본 위치의 기대 도메인이 바뀐다. | PR 8213 CI shell 4건 (2026-10-22) |
| `src/query/` 파티션 | `ALTER ... PARTITION BY`/`REORGANIZE` 도중에는 루트 힙에 행이 있다. DML 스캔은 루트에서 시작한다. | CTP sql 75건 (2026-10-13) |
| `src/object/` 도메인 | 다중 컬럼 키의 `setdomain` 원소는 `next`로 이어진 사슬이다. regu·coerce·캐시에 넘기기 전에 하나만 복사한다. | 서버 코어 7건 (2026-10-17) |
| `src/query/` 리스트 파일 | 임시 튜플 레이아웃은 `type_list.domp`에서 계산된다 (#7866). 첫 행을 쓰기 전에 도메인이 정해져 있어야 한다. | 머지 게이트 36건 (2026-09-29) |
| `src/storage/` B-tree | DOUBLE `-0.0`과 `0.0`은 한 키를 쓴다. 키에서 값을 읽는 경로는 먼저 들어간 쪽의 값을 돌려준다. | develop 4e389935d (2026-11-06) |
| `src/query/` 값 비교 | `tp_value_compare (..., total_order)`는 NULL을 가장 작게 정렬하고, `cmpval`은 NULL을 검사하지 않는다. | CTP sql 코어 2건 (2026-10-17) |
| 실행 확인 방법 | `csql -S`(SA)는 SERVER_MODE 전용 경로와 네트워크 값 전송을 타지 않는다. 재실행·trace·병렬 경로의 확인은 CS 모드에서 한다. | SA trace NULL 12/12 (2026-09-29) |

## JIRA -> Engine PR

| 항목 | PR 상태 | 판정 |
|---|---|---|
| `c_to_cpp.sh` 설명 교정 | `src/AGENTS.md` Compilation language 절 | 충족 |
| 예외 전면 금지 -> 경계 규칙 | Error-code interfaces 절, 예시 3개 파일에 `catch` 4/7/7건 확인 | 충족 |
| 할당자·해제 짝 | Allocator/deallocator pairing 절 | 충족 |
| include 검사 예외 | `check.yml` memory-monitor-check와 문장 단위로 일치 | 충족 |
| 빌드·CI 안내 | gha-ci 트리거 4종, 스위트 4종 일치 | 충족 (Finding 2는 표현) |
| 소스 등록 위치 | 대상 `CMakeLists.txt` 8종 모두 존재 | 충족 |
| 두 파일과 연결되는 참조·충돌 확인 | `src/base/AGENTS.md` 3줄이 옛 루트 절을 가리킴 | 부분 (Finding 1) |
| 완료 조건: 줄 단위 검토 기록 | PR 본문이 외부 audit-report.md 링크 | 충족 (기록 내용은 읽지 않음) |

판정: Finding 1을 고치면 충족.

## TC PRs

시나리오: PR Test Plan은 문서 검사(`git diff --check`, 링크·경로 검증)뿐이고 SQL 동작 변경이 없다. 두 TC PR은 봇의 init 커밋만 있는 빈 draft다 (`compare` files 0). TC 리뷰 대상 없음.

## TLA+ Verification

면제. diff가 `AGENTS.md`와 `src/AGENTS.md` 두 Markdown 파일만 바꾸고 (+82/-236), 실행문을 바꾸지 않는다.

## Runtime Verification

빌드·CTP 없음 (문서 전용). 정적 대조만 했다: head `e4da2c73ea` 트리에서 인용 경로 44개 존재, `cs/CMakeLists.txt`의 클라이언트 부분집합 12개 파일, 히스토그램 3개 파일의 타깃 소속, `check.yml`·`codestyle.sh`·`check-pr-title`·`gha-ci.yml` 문장 대조. CI는 `code-style`, `cppcheck`, `license`, `pr-style`, `memory-monitor-check` pass, `Check TC PRs`는 TC Merge Gate 대기로 fail(머지 직전 정리 대상).
