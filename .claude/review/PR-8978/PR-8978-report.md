# PR #8978 코드 리뷰 보고서

**PR:** [CUBRID/cubrid#8978](https://github.com/CUBRID/cubrid/pull/8978)
**제목:** [CBRD-28634] Batch hash build leaks the compression buffer of each long VARCHAR build value
**작성자:** xmilex-git
**HEAD SHA:** `054270d6fd077f924ea84fe42b7baed7da3162f2` (develop merge-base `8af5558c64ae102e2148f75e33bfb8a44797ff01`)
**JIRA:** CBRD-28634 (Correct Error, Develop) / 연관: CBRD-28345 (Resolved, Fixed)
**TC PR:** CUBRID/cubrid-testcases#4757 (`tc/pr-8978` `12f99a7070`, TEMP 커밋 1건, draft) / CUBRID/cubrid-testcases-private-ex#5485 (`tc/pr-8978` `e4def5c8f4`, 변경 없음, draft)
**리뷰 일시:** 2026-12-06
**리뷰 결정:** 엔진 PR Approve 권장 / `cubrid-testcases#4757` TEMP 커밋 되돌린 뒤 머지 없이 닫기 / `cubrid-testcases-private-ex#5485` 머지 없이 닫기 (grill 전 초안, 로컬 리포트 전용)

> **TL;DR** (Non-blocking): 엔진 변경은 `var_vals[]` 초기화, 다음 행 직전 조건부 해제, `cleanup:` 일괄 해제의 수명과 오류 경로가 모두 맞고 release A/B(회당 +256 MB -> 0 MB)와 optdebug 메모리 검사에서 누수·크래시 없이 통과합니다. 다만 `cubrid-testcases#4757`에 `cbrd_28239.answer` TEMP 커밋이 남아 있어 엔진 PR 머지 전 되돌리고 닫아야 하며, 255바이트 이상 build 열의 실행 경로를 CI에서 밟아 두는 소규모 SQL TC 추가를 검토할 수 있습니다.

## Summary

- **변경 요약**: batch HASHBUILD(heap 스캔 배치에서 해시 조인 build tuple을 직접 생성하는 경로)의 `var_vals[]`가 255바이트 이상 `CHAR`/`VARCHAR` 값에 붙은 압축 버퍼를 행마다 덮어 잃던 누수를 `hjoin_batch_build_consume()`과 `hjoin_vec_row_measure()`에서 정리하도록 고침 (`src/query/query_hash_join.c` 1파일 +18줄).
- **주요 이슈**: 엔진 코드 Blocking 결함 없음; Non-blocking 1건(255바이트 이상 build 열 실행 경로를 CI optdebug에서 밟는 SQL TC 부재).
- **확인 필요 사항**: `cubrid-testcases#4757`의 `[TEMP, revert before merge]` 커밋(`12f99a7070`, `cubrid-testcases#4755` 미머지 임시 우회)을 `#8978` 머지 전 되돌리고 닫을 것.

---

## Findings

### Non-blocking (should consider)

1. `src/query/query_hash_join.c:5059-5062`, `5563-5566` -- 기존 `cbrd_28345` TC(`cubrid-testcases#4605` Case 8)의 build 열은 40바이트라 255바이트 이상 문자열 압축 및 `pr_clear_compressed_string()` 경로를 밟지 않습니다. SQL TC로 `VmRSS` 누수를 직접 판정할 수는 없어도, 400바이트 `VARCHAR`/`CHAR`와 NULL 교차 행을 포함한 소규모 SQL 케이스를 두면 CI `optdebug`(assert 활성 빌드)가 향후 변경마다 새 해제 경로와 `cleanup:`을 계속 검증합니다.

```c
/* src/query/query_hash_join.c:5059-5062 */
if (TP_IS_CHAR_TYPE (DB_VALUE_DOMAIN_TYPE (&var_vals[i])) && var_vals[i].data.ch.info.compressed_need_clear)
  {
    pr_clear_compressed_string (&var_vals[i]);
  }
```

## JIRA -> Engine PR

CBRD-28634의 Expected Result, 첨부 분석(`cbrd28634_develop_20261204-1503.html`), PR 구현 일치 여부를 검증했습니다.

| 항목 | PR 상태 | 판정 |
|---|---|---|
| Expected Result 1: 400B VARCHAR 60만 행 병렬(4) build 5회 실행 시 `VmRSS`가 증가하지 않고 멈춤 | merge-base(`8af5558c64`) release `582 -> 1,909 MB`(+256 MB/회) -> PR HEAD(`054270d6fd`) release `583 -> 629 MB`(run2 이후 +0 MB) 실측 확인 | 충족 |
| Expected Result 2: 결과 행 `600000 / 600000 / 'xxx...99999'` 일치 | base vs head 결과 diff 0줄 확인 (`lbc3`, `lbchar`, `lbs`, `lbc_null`, `lbc_wide`) | 충족 |
| 대조군: 200B VARCHAR(압축 문턱 미만)에서 메모리·명령어 회귀 없음 | release `VmRSS` base `845 MB` vs head `846 MB`, 2차 커밋(`054270d6fd`)의 `TP_IS_CHAR_TYPE && compressed_need_clear` 가드로 비압축 열 외선 호출 제거 확인 | 충족 |
| `CHAR(400)` build 열(JIRA 미확인 항목) 및 32열 초과(`HJOIN_STACK_COLS`, 스택 배열 한도) heap `var_vals[]` 경로 | `lbchar` release `583 -> 1,907 MB` -> `583 -> 627 MB`, 36열 `lbc_wide` `583 -> 947 MB` -> `583 -> 637 MB` 및 optdebug `use_system_malloc=yes` 통과 확인 | 충족 |
| `qfile_tuple_size_add_value()` 다른 호출처 누수 없음 주장 | `qfile_tuple_size_from_values`, `qexec_defer_update_row`, `qdata_collect_tuple_values` 전수 확인: OID/NULL 전용이거나 소유자가 `pr_clear_value()`로 정리 | 충족 |
| 수정 범위: `var_vals[]` NULL 초기화 + 다음 행 직전 해제 + `cleanup:` 해제 (OOM/오류 경로 포함) | `n_var_vals = col_cnt`가 `malloc` 성공 뒤에만 설정되어 OOM 시 안전, `hjoin_vec_row_measure` 중도 실패·`fill` 실패 모두 `cleanup:` 경유 확인 | 충족 |

연관 이슈: `CBRD-28345`(Resolved/Fixed, batch HASHBUILD 도입 원본 이슈)의 회귀 결함을 수정하며, 동일 결함을 기술하는 중복 오픈 이슈는 없습니다.
판정: **충족** (CBRD-28634 요구사항과 구현·검증 일치).

## TC PRs

시나리오 목록은 JIRA 재현 조건(`lbc3` 400B VARCHAR, `lbs` 200B 대조)과 PR 검증표(`CHAR(400)`, 병렬/직렬) 기준입니다.

| 시나리오 | 근거 | 판정 |
|---|---|---|
| 400B VARCHAR / `CHAR(400)` 병렬(4) `VmRSS` 누수 해소 | CTP 결과로 `VmRSS` 판정 불가(PR·JIRA 명시); 본 리뷰 Step 3c A/B 실측으로 검증 | 수동 검증(TC 미추가) |
| 200B VARCHAR 비압축 대조군 및 결과 정합성 | gha-ci `47481567937` + rerun `47495807368`/`47507055605` 전 스위트 통과 + Step 3c A/B diff 0줄 | 충족 |
| 255B 이상 build 열의 `pr_clear_compressed_string()` CI 실행 커버리지 | `cubrid-testcases#4757`, `private-ex#5485` 모두 CBRD-28634 TC 없음 (Non-blocking #1) | 부분 |

TC 파일 검토:
- `CUBRID/cubrid-testcases#4757` (`tc/pr-8978`, head `12f99a7070`, draft): 변경 파일 1건(`sql/_13_issues/_26_2h/answers/cbrd_28239.answer`)은 `CBRD-28634`와 무관한 `[TEMP, revert before merge]` 커밋으로, 미머지 PR `cubrid-testcases#4755`의 답안을 CI 통과용으로 임시 반영한 것입니다. 엔진 PR `#8978` 머지 전 해당 커밋을 되돌리고 PR을 닫아야 하며 그대로 머지하면 안 됩니다.
- `CUBRID/cubrid-testcases-private-ex#5485` (`tc/pr-8978`, head `e4def5c8f4`, draft): 변경 파일 0건(빈 draft). 엔진 PR 머지 전 닫기 대상입니다.
- `sql_by_cci` 포함 전 스위트 확인 완료(run `47507055605`에서 `sql`, `sql_by_cci`, `medium`, `shell` 모두 pass).

판정: **조건부 통과** (`#4757` TEMP 커밋 원복 후 `#4757`/`#5485` 머지 없이 닫기 필요).

## TLA+ Verification

- **판정:** 해당 없음
- **근거(diff 사실):** 변경은 `src/query/query_hash_join.c` (`hjoin_vec_row_measure`, `hjoin_batch_build_consume`) 내부의 함수 지역 배열 `var_vals[]`를 `db_make_null()`로 초기화하고, `qfile_tuple_size_add_value()` -> `pr_do_db_value_string_compression()`이 `db_private_alloc(NULL, ...)`(호출 스레드 전용 private heap 할당)으로 붙인 압축 버퍼를 같은 스레드·같은 함수 호출 안에서 `pr_clear_compressed_string()`으로 해제하는 것뿐입니다. 스레드·프로세스·트랜잭션 간 공유 상태나 락·래치·원자 연산·동기화 순서를 바꾸지 않으므로 ADR 0082(P39)상 TLA+ 검증 대상이 아닙니다.

## Runtime Verification

### 1. CI 증거 재사용 (PR HEAD `054270d6fd`, `SERVER_MODE`/`SA_MODE` 전 스위트)

- `gha-ci` run `47481567937` (`/run all`, `tc/pr-8978` `35845992bf` / `e4def5c8f4`): `build (debug)`(optdebug)·`build (release)`·`test_medium`(975) PASS; `test_sql`/`test_sql_by_cci` 2건 실패(`cbrd_28177.sql`, `cbrd_28239.sql`), `test_shell` 1건 실패(`cbrd_23842_cdc/.../view03.sh`).
- `gha-ci` run `47495807368` (`/run rerun 47481567937`, `tc/pr-8978` `bf8443fb43` / `e4def5c8f4`): `test_shell` 1/1 PASS(`view03.sh` flake 해소), `cbrd_28177.sql` PASS, `cbrd_28239.sql`만 남음(develop skew, `cubrid-testcases#4755` 오픈 상태).
- `gha-ci` run `47507055605` (`/run rerun 47495807368`, `tc/pr-8978` `12f99a7070` TEMP 답안): `test_sql`, `test_sql_by_cci`, `test_medium`, `test_shell` 전체 PASS.
- develop drift 확인(`8af5558c64..develop`): 3커밋(`7c02f03bcb`, `4c95cb736c`, `7ccb5bc867`, `src/parser/view_transform.c` 및 `src/storage/{file_manager.c,page_buffer.[ch]}`)으로 `src/query/` 변경 없음.

### 2. 신규 로컬 실행 검증 (CI 타볼, CS 모드, `parallelism=4`, `max_hash_list_scan_size=64K`)

- **빌드 fingerprint (`lib/libcubrid.so` SHA-256):**
  - merge-base `8af5558c64` release: `50e5e4badcb78eb40ab484e8ed885373bc3f30117e71a6a03890fa9f92206ba8`
  - PR HEAD `054270d6fd` release: `c446c1f64e0fb06d8f7fc9b400ae4e3967681dc29da48c2889f363cbe51feedf`
  - merge-base `8af5558c64` optdebug: `44ef6d663e6827006dafe72735b06d74de303776798e6c17011dd08cb824d486`
  - PR HEAD `054270d6fd` optdebug: `6ac7ab81ddd3b3d130f0943666a44640b5f776a1376c86340d669581e33916e96`
- **경로 활성화 증거 (`SHOW TRACE`):** `lbc3`와 36열 `lbc_wide` 모두 `HASH BUILD #1 (..., method: hybrid)` + `(parallel workers: 4)` 실행 확인.
- **Release A/B `VmRSS` (kB, 서버 기동 직후 -> 1회 -> 5회, 60만 행 `lbc3`/`lbchar`/`lbs`, 5만 행 36열 `lbc_wide`):**

| 테이블 | merge-base `8af5558c64` release | PR HEAD `054270d6fd` release | 결과 diff |
|---|---|---|---|
| `lbc3` (VARCHAR 400B) | `582,156 -> 880,888 -> 1,909,496` (+256 MB/회) | `582,660 -> 625,480 -> 629,064` (run2 이후 +0) | 0줄 |
| `lbchar` (CHAR 400) | `582,664 -> 882,184 -> 1,907,208` (+256 MB/회) | `582,664 -> 626,696 -> 626,696` (run1 이후 +0) | 0줄 |
| `lbs` (VARCHAR 200B 대조) | `582,660 -> 793,576 -> 844,792` | `582,656 -> 794,140 -> 846,352` | 0줄 |
| `lbc_wide` (36열 > `HJOIN_STACK_COLS` 32, 다중 340~380B + MD5 비압축 + NULL 교차) | `582,660 -> 697,348 -> 946,692` (+62.5 MB/회) | `582,660 -> 635,052 -> 636,548` (고정) | 0줄 |

- **Optdebug CS 메모리 안전성 검사 (`head-dbg`, `use_system_malloc=yes` + `MALLOC_CHECK_=3 MALLOC_PERTURB_=165`):** `lbc3`, `lbchar`, `lbs`, `lbc_null`(NULL/빈문자열/400B 교차 10만 행), `lbc_wide`(36열 heap `var_vals[]`)를 병렬(4) 및 직렬(`parallelism=1, max_parallel_workers=1`)로 실행. `VmRSS` 5회 반복 유지(`lbc3` `2,823 -> 2,826 MB`, `lbc_wide` `2,823 -> 2,825 MB`), `base-dbg` 대비 결과 diff 0줄, assert·코어·glibc abort·서버 오류 로그 0건.
