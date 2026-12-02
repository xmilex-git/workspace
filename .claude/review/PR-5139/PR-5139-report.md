# PR #5139 코드 리뷰 보고서

**PR:** [CUBRID/cubrid-testcases-private-ex#5139](https://github.com/CUBRID/cubrid-testcases-private-ex/pull/5139)
**제목:** [CBRD-27071] Extend testcase for loaddb --no-logging-index builds
**작성자:** ssihil
**HEAD SHA:** `afbb85f36` (develop merge-base `d177af826`)
**JIRA:** CBRD-27071 (Improve Function/Performance, Test, Fixed) / 연관: CBRD-27298 (#8119, Resolved), CBRD-27592, CBRD-27516, CBRD-27197
**TC PR:** 이 PR 자체가 후속 TC PR (엔진 PR #7504·#8119는 develop 머지 완료, 기존 TC #4511·#4333)
**리뷰 일시:** 2026-11-26
**리뷰 결정:** private-ex#5139 Approve (인라인 제안 1건: `cbrd_27071_shapes.sh:222` `cubrid tranlist -f`), 엔진 PR 리뷰 없음(머지 완료)

> **TL;DR** (Non-blocking): 로컬 컨테이너 CTP(`develop` `f582823` `optdebug`(assert를 켠 디버그 빌드)·`release`)에서 4개 스크립트 모두 통과했고(optdebug 66/66 OK, release 64/64 OK, 코어 0개), 새로 추가한 시나리오가 각각의 엔진 경로를 밟는다. 다만 `cbrd_27071_shapes.sh:222`의 `cubrid tranlist`가 `-f` 옵션 없이 실행돼 질의 문자열 31바이트 잘림 경계에 1바이트 차이로 걸려 있어 `-f` 추가를 권한다.

## Summary

- **변경 요약**: `shell/_40_guava/cbrd_27071/` 4개 스크립트 중 3개에 7개 검사를 더하고(`shapes` 22->27, `build` 19->20, `restore` 12->13), 4개 공통으로 룰북 형식(`exit 1`, 헤더 2행 시작)을 정리
- **주요 이슈**: `cbrd_27071_shapes.sh:222` `cubrid tranlist`의 31바이트 문자열 잘림 경계 (Non-blocking 1건)
- **확인 필요 사항**: `test.md` T7(빌드 도중 `kill -9`)·T12(`shell_perf`)·`-1377` 미포함 처리 수용 여부 및 리뷰 이벤트(`Approve` / `Comment`) 결정

---

## Findings

### Non-blocking (should consider)
- `shell/_40_guava/cbrd_27071/cbrd_27071_shapes/cases/cbrd_27071_shapes.sh:222` -- `start_holder`가 `-f` 없이 `cubrid tranlist ${dbname}` 출력을 `"select sleep(600) from db_root"`(30자)로 검사한다. `src/executables/util_cs.c:1723-1725`(`print_tran_entry`)에서 `-f` 없는 `tranlist`는 `query_stmt`를 31바이트에서 자르므로(`tmp_query_buf[31] = '\0'`), 향후 질의 문자열이 2바이트 이상 늘어나면 `wait_until`이 60초 뒤 타임아웃으로 `abort_test`를 탄다(`cubrid tranlist -f ${dbname}` 사용 시 해소).
  ```bash
  wait_until 60 eval 'cubrid tranlist ${dbname} 2>&1 | grep -q "select sleep(600) from db_root"'
  ```

## JIRA -> Engine PR

엔진 PR #7504(CBRD-27071)와 #8119(CBRD-27298)는 이미 `develop`에 머지됐고, 이 PR은 TC만 고치는 후속 PR이다.

| 항목 (CBRD-27071 AC / `test.md`) | 상태 (`develop` `f582823` + PR #5139) | 판정 |
|---|---|---|
| AC 1 / T1 발화, `checkdb`(데이터·인덱스 정합성 검사 도구) | `build` 1-2·18-19, `shapes` 1-7·9·11-12·19·21·23-26 OK (`optdebug`/`release`) | 충족 |
| AC 2 / T2-T6 비발화·강등(`compat`, 무옵션, `csql`, `SA`, 단일키/빈 테이블) | `build` 3-17, `shapes` 8·10·13-18·20·22 OK | 충족 |
| AC 3 / T7-T8 크래시 전후 복구 (`crash` 1-6) | `crash` 1-6 OK; T7은 빌드 완료·커밋 전 `kill -9`로 대체 | 부분 (T7) |
| AC 4 / T9-T11 미디어 복구 (`backupdb -S` 오프라인 백업 포함) | `restore` 1-13(release 1-11) OK, Case 3 `backupdb -S` + `checkdb` 신규 추가 | 충족 |
| AC 5 / T12 400만 행 splitter 편중 성능 비율 | 시간 비율 판정으로 `shell/`에서 제외(본문 명시, `shell_perf` 대상) | 제외 명시 |
| `test.md` 제외 항목: `ER_BT_LOAD_NOTIFY_VACUUM_LIMIT`(-1377) | `test.md`가 제외 지정; `shapes` 25가 64MB 한도 내 30000건 통지 경로 검증 | 충족 |

## TC PRs

| 시나리오 | 근거 | 판정 |
|---|---|---|
| `shapes` 21 `collation_equal_keys_fire` (`utf8_en_ci`, 10000그룹/30000행) | `counts='1 1 1 0'`, logged 쌍둥이 `'0 0 65 0'`, `distinct_keys` `10000/10000` | 통과 |
| `shapes` 22 `collation_unique_rejected` (병렬 진입 후 UNIQUE 오류) | `px construct`(병렬 인덱스 구축 진입 디버그 로그) +1(`3->4`), `counts='0 0 0 0'`, 인덱스 0, 원본 20000행 | 통과 |
| `shapes` 23 `numeric_date_keys_fire` (음수 포함 복합키 2건) | `counts='2 2 2 0'`, 인덱스/풀스캔 각 30000행 동일 (`cmp -s`) | 통과 |
| `shapes` 24 `moved_rows_fire` (700B SHA-512 hex UPDATE 후 PK) | `counts='1 1 1 0'`, 헤더 `30000 0 30000`, `Num_relocated_recs`(다른 페이지로 옮겨진 레코드 수) 14123(`optdebug`)/14125(`release`) >= 7500 | 통과 |
| `shapes` 25 `vacuum_notices_of_deleted_rows` (열린 트랜잭션 아래 삭제 3000행) | `RVBT_MVCC_NOTIFY_VACUUM`(MVCC(다중 버전 동시성 제어) vacuum 통지 로그 레코드) 30000건(쌍둥이 동일), `vacuumdb -S`(오프라인 vacuum) 전/후 distinct keys `30000->27000`, `checkdb` OK | 통과 |
| `build` 18 `unload_reload_one_run` (`unloaddb -C`(스키마·데이터·인덱스 추출 도구) -> `loaddb -s -d -i`) | `_indexes` 인덱스 문장 1건 동적 계수, `counts='1 1 910'`(`optdebug`)/`'1 1 847'`(`release`), 60000객체·4개 인덱스 각 30000행 | 통과 |
| `restore` 3 `restore_offline_backup_after_loaddb` (`test.md` T9) | `backupdb -S` 복원 200000행, `checkdb -S` OK | 통과 |

TC 파일 검토:
- 변경된 4개 `.sh` 모두 `bash -n` 통과, 판정 줄 수와 `write_ok`/`write_nok` 호출 일치(`build` 20, `crash` 6, `restore` optdebug 13 / release 11, `shapes` 27).
- 룰북(`shell/rules/writing-rules.md`) 확인: 2행 설명 블록 시작, 중단 경로 `exit 1`, `do_cleanup` 정리(`u_classes`, `unl`, `hold.sql`, `bk_off`), `restore.sh` `sleep 2` 사유 주석 반영.
- PR #4511에서 문제였던 `log_btree_operations=yes` 에러 로그 크기(`error_log_size` 512MB): `ciu` 추가 뒤에도 `optdebug` `db27071s` `.err` 최대 `145,089,537` bytes(`release` `90,873,995` bytes)로 순환 없음.

## TLA+ Verification

- 판정: 면제 (TC 전용 PR로 엔진 실행 구문 변경 없음; 사용자 요청으로 TLA+ 단계 스킵)

## Runtime Verification

- 로컬 컨테이너 CTP (`just ctp shell _40_guava/cbrd_27071`, `TC_REF=refs/pull/5139/head` `afbb85f3605b`, pin `data_buffer_size=512M,parallelism=4,max_parallel_workers=100`):
  - `optdebug` (`11.5.0.3091-f582823`, `libcubrid.so` sha256 `a694332baa28e1d1`): **4/4 PASSED**, 코어 0개 (`build` 20/20 OK 117.9s, `crash` 6/6 OK 31.6s, `restore` 13/13 OK 167.8s, `shapes` 27/27 OK 254.6s; 전체 582.8s).
  - `release` (`11.5.0.3091-f582823`, `libcubrid.so` sha256 `6f86a753a1b34b41`): **4/4 PASSED**, 코어 0개 (`build` 20/20 OK 91.7s, `crash` 6/6 OK 21.3s, `restore` 11/11 OK 96.9s, `shapes` 27/27 OK 89.9s; 전체 308.5s).
- 작성자 검증(PR 본문): `11.5.0.3038-8e052e9` (`cubridci/cubridci:test_rl8.10`) release·debug 4/4 통과, #8119 이전 빌드(`2997`) 대조 결과 기재.
