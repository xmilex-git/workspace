# PR #8960 코드 리뷰 보고서

**PR:** [CUBRID/cubrid#8960](https://github.com/CUBRID/cubrid/pull/8960)
**제목:** [CBRD-28627] Keep heap page within an OID set during inner index lookup
**작성자:** xmilex-git
**HEAD SHA:** `44a7729dd9` (develop merge-base `9506a1b8e2`, origin/develop `7ccb5bc867`)
**JIRA:** CBRD-28627 (Improve Function/Performance, Develop) / 연관: CBRD-28426
**TC PR:** CUBRID/cubrid-testcases#4738 (`tc/pr-8960` `6e69841261`, Draft, TEMP 커밋 1건) / CUBRID/cubrid-testcases-private-ex#5467 (`tc/pr-8960` `2ebe2f561a`, Approved)
**리뷰 일시:** 2026-12-06
**리뷰 결정:** 로컬 리뷰 전용 (GitHub/JIRA 미게시) -- `scan_index_nl_batch_keep_first` 1줄 보완 및 TC PR #4738 TEMP 커밋 정리 후 머지 권장

> **TL;DR** (Blocking): 동시성과 래치 안전성(C1, C2, C4~C7), 메모리/파티션 경로는 모두 통과합니다. 다만 배치 조인(batched nested-loop join)의 첫 바깥 행이 한 OID 버퍼를 넘길 때 `scan_index_nl_batch_keep_first` 가 `cache_last_fix_page` 를 켜지 않아 해당 패스에서 힙 페이지 유지가 동작하지 않습니다(C3 위반, 런타임/TLA+ trace 재현). 공용 TC PR #4738 에 남아 있는 `[TEMP, revert before merge]` 커밋도 머지 전 정리해야 합니다.

## Summary

- **변경 요약**: 가장 안쪽 인덱스 조회가 한 OID(객체 식별자) 묶음을 읽는 동안 힙 페이지를 유지하고, 다음 리프 읽기(`call_get_next_index_oidset`)와 스캔 종료(`scan_handle_single_scan`)에서 `pgbuf_ordered_unfix`(페이지 버퍼 핀 해제)하도록 직렬/병렬 스캔 워커 경로를 수정
- **주요 이슈**: `scan_manager.c:6872-6887` `scan_index_nl_batch_keep_first` 에서 `cache_last_fix_page`(스캔 캐시에 마지막 힙 페이지를 남기는 플래그) 설정 누락, 공용 TC PR(봇이 여는 테스트케이스 PR) #4738 의 TEMP 커밋 잔존
- **확인 필요 사항**: JIRA AC 2 의 JOB 13d, 3a, 3b, 3c 성능 서버 실행 시간 실측 계획(현재 PR Remarks 에 미측정으로 명시)

---

## Findings

### Blocking (must fix)

- `src/query/scan_manager.c:6872-6887` (`scan_index_nl_batch_keep_first`) -- 배치 조인의 첫 바깥 행이 한 OID 버퍼(`index_scan_oid_buffer_size`, 최소 `2 * DB_PAGESIZE` = 32K)를 넘는 OID 를 반환할 때 `qexec_nl_batch_add` 가 이 함수를 호출해 `scan_id->position = S_ON` 으로 바로 넘깁니다. 그 결과 `scan_next_index_scan` 이 `S_BEFORE`(스캔 시작 전 위치, `scan_manager.c:7118`)를 건너뛰어 `isidp->scan_cache.cache_last_fix_page` 가 `false` 로 남고, 해당 키의 모든 OID 버퍼에서 행마다 힙 페이지를 놓아 develop 과 동일하게 동작합니다(CS `optdebug`(assert 활성 디버그 빌드) `44a7729dd9` vs `9506a1b8e2`, 10,000행 키 단건 조인: 양쪽 모두 `fetch: 160,122` 로 0건 절감; 직전 1행 키로 `S_BEFORE` 를 먼저 지나면 `160,146 -> 120,542` 로 39,604건 절감; TLA+ `witness-trace-keep-first` depth 4 실패). `scan_manager.c:6883` 앞에 1줄을 넣으면 해결됩니다:
  ```c
  isidp->scan_cache.cache_last_fix_page = (isidp->keep_heap_page && !scan_id->mvcc_select_lock_needed);
  scan_id->position = S_ON;
  isidp->curr_oidno = -1;
  ```
- `CUBRID/cubrid-testcases#4738` (`tc/pr-8960` `6e69841261`) -- 브랜치에 `[TEMP, revert before merge] take the cbrd_28239 answer of cubrid-testcases#4755` 커밋이 남아 있고 선행 PR `cubrid-testcases#4755` 는 아직 OPEN 상태입니다. PR #8960 은 SQL TC 변경이 없으므로 머지 전에 해당 TEMP 커밋을 되돌리고 #4738 을 닫아야 합니다.

## JIRA -> Engine PR

기준: JIRA Expected Result(AC 1~3)가 재현 조건에서 성립하고, `design.md` 변경 항목이 구현되며, 미정 항목이 해소되면 충족.

| 항목 | PR 상태 | 판정 |
|---|---|---|
| AC 1: 한 키 10행 조인 `fetch` 2,400,000 -> 800,000 이하(병렬/직렬), 1행 조인 600,000 유지 | PR 본문 release 실측 619,230 / 600,000; 로컬 CTP `cbrd_28627` T2/T4/T5 통과. 단 배치 조인 첫 행 OID 버퍼 초과 시 `keep_first` 가 `fetch` 를 줄이지 못함(Blocking 1) | 미충족 (Blocking 1) |
| AC 2: JOB 13d/3a/3b/3c `fetch` 및 성능 서버 실행 시간 회복 | `design.md` 로컬 release 실측에서 3a/3b/3c `fetch` 와 `instructions:u` 감소 확인; 성능 서버 실행 시간은 미측정(PR Remarks 및 JIRA 댓글에 명시), 13d 는 로컬 플랜 차이로 미확인 | 부분 |
| AC 3: 60초 래치 경합 스모크 -836 0건 (4K 페이지) | PR 본문 실측 0건; TLA+ C1/C2/C5/C6/C7 모델/trace 검증 통과 | 충족 |
| `design.md` 1: `fixed_scan_xasl` 확장 및 `keep_heap_page` 리네임 | `query_executor.c`, `scan_manager.h`, `scan_manager.c`, `px_scan_index_leaf_slot_walker.hpp` 구현 완료 | 충족 |
| `design.md` 2: `scan_next_index_scan` `S_BEFORE` 에서 `cache_last_fix_page` 설정 | `S_BEFORE` 구현, 단 `scan_index_nl_batch_keep_first` 의 `S_ON` 진입 경로 누락(Blocking 1) | 부분 (Blocking 1) |
| `design.md` 3: 놓는 자리 5곳(`call_get_next_index_oidset`, `scan_handle_single_scan`, `scan_end_scan`, `scan_reset_scan_block` assert, `scan_next_index_lookup_heap`) | 모두 구현, `scan_reset_scan_block` 호출처 6곳 전수 점검에서 `page_watcher.pgptr == NULL` 성립 확인 | 충족 |
| `design.md` 4: 병렬 워커 `open_inner_scan` / `px_scan_task.cpp` (`BITMAP_HEAP_SCAN` 가드) | `px_scan_pre_execution_info.cpp`, `px_scan_task.cpp` 구현, `ok_walker_real` trace 확인 | 충족 |

연관 이슈: `CBRD-28426`(병렬 워커가 키를 넘어 힙 페이지를 쥐어 생기던 래치 순환 수정)이 만든 `fetch` 증가를 해소하며, 키를 넘어 쥐는 동작으로 되돌아가지 않습니다. 판정: **미충족** (Blocking 1 수정 필요, AC 2 성능 서버 측정은 작성자 확인 필요).

## TC PRs

기준: PR 검증 표와 `test.md` 시나리오가 `test.md` 또는 TC PR 에 모두 반영되고, 변경 파일의 실행 근거와 본문 주장이 일치하면 통과.

| 시나리오 | 근거 | 판정 |
|---|---|---|
| T1 병렬 조인(`parallel workers >= 2`, `(lookup`, 결과 일치) | `test.md` T1, `#5467` Case 1 | 통과 |
| T2 병렬 조인 `fetch` 절감 >= 480,000 (비교 질의 대비) | `test.md` T2, `#5467` Case 2 (base NOK / head OK) | 통과 |
| T3 trace `fetch` 합 vs `data_page_fetches` 0.8~1.25배 | `test.md` T3, `#5467` Case 3 | 통과 |
| T4 직렬 조인 `fetch` 절감 >= 480,000 | `test.md` T4, `#5467` Case 4 (base NOK / head OK) | 통과 |
| T5 파티션 안쪽 테이블(`tp`) `fetch` 절감 및 결과 일치 | `test.md` T5, `#5467` Case 5 (base NOK / head OK) | 통과 |
| T6 EXISTS / NOT EXISTS / `ROWNUM <= 15` | `test.md` T6, `#5467` Case 6 | 통과 |
| T7 OID 묶음 중간 0 나눗셈 오류 및 후속 스캔 | `test.md` T7, `#5467` Case 7 | 통과 |
| T8 `SELECT ... FOR UPDATE` 잠금 유지 | `test.md` T8, `#5467` Case 8 | 통과 |
| T9 서버 PID 유지, core 0, assertion 0 | `test.md` T9, `#5467` Case 9 | 통과 |

TC 파일 검토: `cubrid-testcases-private-ex#5467`(`shell/_40_guava/cbrd_28627/cases/cbrd_28627.sh`)은 `test.md` T1~T9 를 모두 검증하며 `soheejung-cs` 가 `2ebe2f561a` 에서 승인했습니다(사소한 셸 정리 코멘트 3건 존재). `cubrid-testcases#4738` 은 TEMP 커밋 1건(`cbrd_28239.answer`)만 들어 있어 머지 전 되돌리고 닫아야 합니다. 판정: `#5467` **통과**, `#4738` **정리 필요(Blocking 2)**.

## TLA+ Verification

TLA+ 검증: 실패 -- `.claude/review/PR-8960/tla/inner-lookup-keep-page/`
- 속성:
  - C1 safety (deadlock freedom): TLC 통과 (main 1,526,393 / scale 24,271,885 상태), 출처 JIRA Description & AC 3
  - C2 safety (`ScanLeafNoHeap`): TLC 통과, IndInv 귀납성 Apalache 통과, trace 통과, 출처 `design.md` 1
  - C3 safety (`FixBound`): 모델 TLC/Apalache 통과, **코드 trace 실패 (`witness-trace-keep-first`, depth 4)**, 출처 JIRA Spec 1 & AC 1
  - C4 equivalence (`SameRows`): TLC 통과, IndInv 귀납성 Apalache 통과, 출처 `design.md` 2
  - C5 safety (`EndNoPage`): TLC 통과, IndInv 귀납성 Apalache 통과, trace 통과, 출처 `design.md` 3
  - C6 safety (`NestedNoHeap`): TLC 통과, IndInv 귀납성 Apalache 통과, trace 통과, 출처 JIRA Spec 3
  - C7 safety (`WalkerLeafNoHeap`): TLC 통과, IndInv 귀납성 Apalache 통과, trace 통과, 출처 `design.md` 4
- 결함: H1 (`scan_index_nl_batch_keep_first` 가 `cache_last_fix_page` 를 켜지 않음) 코드 trace cfg `InnerLookupKeepPageTrace.witness-trace-keep-first.cfg` 실패(`seq=4 a=PassStart keep=1 cache=0 held=0 from=keep_first`), CS optdebug 런타임 재현(`libcubrid.so.11.5` sha256 `2bcdfb2178ba...`, `fetch: 160,122 == 160,122`).
- mutant: 모델 9종 모두 기대 위반/데드락 검출(살아남은 mutant 없음); 계측 빌드 `CUBRID_TLA_MUTANT` 5종(`per_row`, `keep_across`, `no_end_release`, `keep_when_waits`, `walker_keeps`) + 순서 변조 1종 모두 trace 거부 확인(`no_end_release` 는 optdebug assert 도 발화).
- 경계: main `HWs={"h1"}, IWs={"w1"}, WFs={"f1"}, WHs={"u1"}, NOuter=2, MaxW=1, MaxFault=1`, scale `IWs={"w1","w2"}`; IndInv 귀납성은 동일 sha256 (`66946f09...`/`784fdf1b...`)의 기존 Apalache 실행(`.git_ignored_dir/scratch/tla/CBRD-28627-20261204-194401-2169872`, 41/41 PASS, `Next` 44개 전이 전체) 재사용. TLAPS 요청 없음.
- trace validation: 계측 optdebug 빌드(`44a7729dd9`, `libcubrid.so.11.5` sha256 `771b781a6f64...`) 수용 6건 통과(`keep`, `multiset`, `waits`, `early`, `err`, `walker`), 거부 6건 통과, 코드 결함 1건(`witness-trace-keep-first`) 실패.
- 반례: 1건 -- H1 코드 불일치(런타임 재현 완료, Blocking 1).
- 최종 결과:
  - `RESULT: PARTIAL (--only InnerLookupKeepPage; 0 failed)` (run `inner-lookup-keep-page-20261206-180222-284250`, depth=58)
  - `RESULT: PARTIAL (--only InnerLookupKeepPage.*; 0 failed)` (run `inner-lookup-keep-page-20261206-180334-284249`, scale depth=63)
  - `RESULT: FAILED (1 failed: InnerLookupKeepPageTrace.witness-trace-keep-first)` (run `inner-lookup-keep-page-20261206-180103-282830`)

## Runtime Verification

- CI (`44a7729dd9`, gha-ci):
  - run `47335081404`: `test_medium` 통과(975/975), github-checks(`code-style`, `cppcheck`, `license`, `memory`, `pr-style`) 통과
  - run `47495176740`: `test_shell` 통과(`tc_sha=2ebe2f561a`, `cbrd_28627.sh` 포함), `test_medium` 통과
  - run `47507039019`: `test_sql` 통과(17,994/17,994), `test_sql_by_cci` 통과(17,994/17,994, `tc_sha=6e69841261` TEMP `cbrd_28239.answer` 포함)
- 로컬 컨테이너 CTP `shell _40_guava/cbrd_28627` (`PR=8960`, `tc_sha=2ebe2f561a`, CI optdebug tarball):
  - merge-base `9506a1b8e2` (`libcubrid.so.11.5` sha256 `a808d7d21c90...`): **NOK** (Case 2/4/5 `saved 0 < 480000`)
  - PR head `44a7729dd9` (`libcubrid.so.11.5` sha256 `2bcdfb2178ba...`): **PASSED** (fail=0, total=1, Case 1~9 모두 통과)
  - origin/develop `7ccb5bc867` (`libcubrid.so.11.5` sha256 `2036fefc74a1...`): **NOK** (Case 2/4/5 `saved 0`, develop drift `eb4b7a67`/`9fddbdc0`/`7b1239e7` 충돌 없음)
- 로컬 CS optdebug 프로브 (`44a7729dd9` vs `9506a1b8e2`, `index_scan_oid_buffer_size=16K`, `parallelism=4`, `data_buffer_size=512M`):
  - Probe 1 (H1 재현, 10,000행 키): 단건 `o_skew1 x t_big` base `fetch: 160,122` vs head `fetch: 160,122`(0 절감); 2행 `o_skew2 x t_big` base `160,146` vs head `120,542`(39,604 절감)
  - Probe 2 (엣지 9종: `LEFT OUTER JOIN` 전원 필터 탈락, 파티션 SEMI/ANTI 직렬/병렬, 병렬 INDEX 스캔 구동 조인, `ONLY_MIN_MAX_SCAN` 역방향, 파티션 바깥+`ROWNUM`, overflow/relocated 행, 상관 부질의+`LIMIT 1`, 0 나눗셈 오류 후속 스캔): base 대비 결과 diff 0줄, assertion 0건
  - Probe 3 (메모리 검사, head `use_system_malloc=yes` + `MALLOC_CHECK_=3 MALLOC_PERTURB_=165` 로 Probe 2 재실행): 결과 diff 0줄, crash/abort/assertion 0건
