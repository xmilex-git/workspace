# PR #9283 코드 리뷰 보고서

**PR:** [CUBRID/cubrid#9283](https://github.com/CUBRID/cubrid/pull/9283)
**제목:** [CBRD-28926] Remove the loaddb --no-logging-index option
**작성자:** lht1199
**HEAD SHA:** `49d1ad99ea` (develop merge-base `5ec2446b1c`, develop 끝과 같음)
**JIRA:** CBRD-28926 (Internal Management, Develop, 담당 lht1199) / 연관: CBRD-27071, CBRD-28021
**TC PR:** CUBRID/cubrid-testcases#5141 (`tc/pr-9283` `3cec9da5a8`, 변경 없음) / CUBRID/cubrid-testcases-private-ex#5891 (`52a51ebd5b`, shell 16파일)
**리뷰 일시:** 2026-12-16
**리뷰 결정:** 엔진 PR Approve / private-ex #5891 Approve / testcases #5141 리뷰 없음(변경 없음)

> **TL;DR** (Non-blocking): 옵션, no-redo build 경로, backup 상호 배제, restore 거부 판정을 남김없이 지웠고, 남는 경로는 develop에서 옵션 없는 build가 이미 타던 경로 그대로다. head에서 옵션은 SA·CS 모두 `unrecognized option`(rc=1)으로 거부되고, 바뀐 shell TC 7개와 `cbrd_28021_shard_put`은 head optdebug CTP에서 8/8 통과(check 119 OK, NOK 0).

## Summary

- **변경 요약**: `loaddb --no-logging-index`와 no-redo index build(CBRD-27071), 그 뒤에 붙은 backup 상호 배제, commit 전 flush 게이트, restore 거부 판정(CBRD-27298, 28328, 28265)을 지운다.
- **주요 이슈**: 없음
- **확인 필요 사항**: 없음

---

## Findings

없음

## 문제 판정

- 판정: 실제 문제. 릴리스된 적 없는 숨김 옵션이 build 뒤 full backup을 새로 받게 강제하고(그 전 backup으로는 build 시점을 지나 복구할 수 없음), CBRD-28328에서 남긴 경우(active log 없는 restore 등)에는 restoredb가 DB를 덮어쓴 뒤에야 거부한다. 이 제약을 지키는 코드(약 1,600줄)와 결함 수정 7건이 유지 비용으로 남아 있다.
- develop 재현: develop `5ec2446b1c` CI optdebug에서 `cubrid loaddb -S -u dba --no-logging-index -i idx.sql` -> rc=0, `Total 1 statements executed`(옵션을 받아들임).
- 성능 이득: 같은 병렬도에서 1.01-1.33배(TPC-H SF4 lineitem, 작성자 측정). 다시 재지 않았다. 숨김·미릴리스 옵션이라 이 수치가 판정을 바꾸지 않는다.
- 다른 엔진: 엔진 사이 동작 문제가 아니라 돌리지 않았다.

## JIRA -> Engine PR

기준: Expected Result가 JIRA 조건에서 성립하고, design.md의 변경을 모두 구현했으며, 미정 항목을 해결했는가. CBRD-28926에는 첨부(design.md, test.md)가 없어 본문의 Acceptance Criteria와 Implementation을 기준으로 삼았다.

| 항목 | PR 상태 | 판정 |
|---|---|---|
| AC1 loaddb가 `--no-logging-index`를 받지 않음 | head optdebug SA·CS 모두 `unrecognized option`, rc=1 | 충족 |
| AC2 CS `loaddb -i` index build 무회귀(index 순서 스캔, checkdb) | `cbrd_27381_server` 5, `cbrd_27236_merge` 6, `cbrd_28055` 2·3, `cbrd_28021_shard_put` 1-15 head optdebug OK, serial 메모 없음 | 충족 |
| AC3 관련 TC 정리(private-ex shell 15개) | #5891: 삭제 8, 수정 7(주석만 3 포함) | 충족 |
| Impl: 옵션, 요청 flag, `BT_LOAD_LOG_NO_REDO` 제거 | `util_admin.c`, `network_interface_cl.c`, `network_interface_sr.cpp`, `btree_load.c/.h`, `btree_sort.c` | 충족 |
| Impl: write-through, 전체 flush, barrier, 전용 병렬도 규칙 제거 | `bt_load_log_page`, `xbtree_load_index`, `btsort_compute_parallel_degree`, `pgbuf_flush_all_and_wait_ongoing_writes` | 충족 |
| Impl: backup 상호 배제, restore 거부 판정, 오류 코드, FI 코드 제거 | `logpb_backup` 대기 루프는 1aa79a03b8^ 모양으로 복귀, `logpb_restore_check_no_logging_index`와 `log_rv_no_logging_index_*` 제거, -1404/-1426 `not used`, FI 300002/300003 제거 | 충족 |
| Impl: CBRD-28021(shard put, leader logging), CBRD-28047 유지 | `page_log_mode = BT_LOAD_LOG_INLINE`, `shard_put = PRM_ID_INDEX_BUILD_PARALLEL_LEAF`, `logpb_mark_restore_incomplete` 남음 | 충족 |
| Impl: backup header `start_log_end_lsa` 제거, version 2 | `file_io_backup.h/.c` | 충족 |
| Impl: recovery index 133, 134 비움 | `RV_NOT_USED_133/134`, 함수 NULL (redo 디스패치가 NULL을 건너뜀, `log_recovery_redo.hpp` `if (redofunc != nullptr)`) | 충족 |

연관 이슈 CBRD-27071은 이 PR이 되돌리는 기능이고, CBRD-28021은 남기는 기능이다. 같은 결함을 적은 다른 이슈는 없다.

## develop 대비 달라지는 것

| 형태 | develop | head | 문제 해결에 필요한가 |
|---|---|---|---|
| `loaddb -S/-C --no-logging-index -i` | 받아들임(SA는 무시, CS는 no-redo build) | `unrecognized option`, 사용법 출력, rc=1 | 필요(AC1) |
| `loaddb -C -i`(옵션 없음), `CREATE INDEX` | `page_log_mode` INLINE, shard put은 `index_build_parallel_leaf`, 병렬도는 page threshold 규칙 | 같음(코드 경로 동일, TC로 확인) | 해당 없음(무변화) |
| online `backupdb` 중 index build | backup이 등록된 no-logging build만 기다림(옵션 없으면 등록 없음) | 대기 코드 없음 | 필요(상호 배제 제거) |
| `restoredb` 시작 | DB를 덮어쓰기 전에 top level의 `start_log_end_lsa`부터 로그를 읽어 barrier를 찾음 | 읽지 않음 | 필요(거부 판정 제거) |
| backup header | version 3, `start_log_end_lsa` 기록 | version 2(11.4와 같은 배치) | 필요. develop이 쓴 v3 backup, 133/134 레코드가 든 develop 로그를 head가 읽는 경우는 미릴리스 형식이라 판정하지 않는다(P55) |

## TC PRs

기준: 시나리오가 JIRA test.md에 있거나 TC PR이 다루면 통과. test.md가 없어 JIRA AC와 엔진 PR 검증 표를 시나리오로 삼았다.

| 시나리오 | 근거 | 판정 |
|---|---|---|
| 옵션 거부 | 엔진 PR 검증 표 "`--no-logging-index` 거부 (SA, CS)", 이 리뷰의 probe | 통과 |
| 옵션 없는 `loaddb -i` build(index 순서, checkdb) | #5891 `cbrd_27381_server` 검사 5, `cbrd_27236_merge` 검사 6, `cbrd_28055` 검사 2·3 | 통과 |
| build 전 backup -> build -> restoredb 복구 | `cbrd_28021_shard_put` 검사 14, 15(그대로), `cbrd_28047` 검사 7 이후 | 통과 |
| 끝나지 않은 restore 뒤 server start 금지(CBRD-28047 유지) | #5891 `cbrd_28047` 검사 5, 6을 restore 거부 대신 replay 중 `kill -9`로 | 통과 |
| index 적재 요청 packet에서 flag 제거 | #5891 `cbrd_27697.c` | 통과 |

파일 검토: 삭제 8개는 지운 기능만 시험하던 TC이고, `tc/pr-9283`에 지운 TC나 옵션을 가리키는 곳(`shell/config` 포함)이 남지 않았다. 바뀐 case에는 answer 파일이 없는 shell이라 answer 대조 항목은 없고, 헤더 주석에 `;`는 shell TC라 해당 없다. PR 본문의 결과 표(075eb7beb 위)는 이 리뷰의 head optdebug 실행과 일치한다(각 TC의 OK 수가 본문 표와 같음). testcases #5141은 변경이 없어 따로 리뷰하지 않는다.

## TLA+ Verification

해당 없음. 이 PR이 지우는 공유 상태(`logpb_No_logging_index_mutex`와 backup 플래그 두 개, `log_Rcv_is_media_crash`, `pgbuf_flush_all_and_wait_ongoing_writes`, FI write hold)는 `--no-logging-index` build에서만 읽고 썼고 그 코드와 함께 지워진다. 남는 경로(shard put + leader logging, `logpb_backup` 대기 루프)는 develop에서 옵션 없는 build가 타던 그대로이고, 대기 루프는 1aa79a03b8^와 같으며 page_buffer.c에서 지운 147줄은 36a9038ef7이 넣은 147줄과 같다.

## Runtime Verification

- CI: gha-ci 실행 없음(`/run` 전). code-style, cppcheck, license, pr-style 통과.
- 빌드: head `49d1ad99ea` optdebug 녹색(`libcubrid.so` sha256 `1ff2b500cdd3`), release 녹색(`libcubrid.so` sha256 `f29151fb4287`, `--no-logging-index` SA·CS rc=1).
- develop `5ec2446b1c` CI optdebug(`libcubrid.so` sha256 `8975eb464bcf`): `loaddb -S --no-logging-index -i` rc=0.
- head optdebug: `loaddb -S/-C --no-logging-index` rc=1 `unrecognized option`. 옵션 없는 `loaddb -S -i` rc=0, index 스캔 1000행.
- CTP shell(head optdebug, `PR=9283` -> `tc/pr-9283` `52a51ebd5b`): `cbrd_28047`, `cbrd_27697`, `cbrd_27166`, `cbrd_27236_merge`, `cbrd_27381_server`, `cbrd_27784_server`, `cbrd_28055`, `cbrd_28021_shard_put` -> 8/8 PASSED, check 119 OK / 0 NOK(`cbrd_27697` 58, `cbrd_28021_shard_put` 15, `cbrd_28047` 11, `cbrd_27381_server` 10, `cbrd_27236_merge` 9, `cbrd_27166` 9, `cbrd_27784_server` 4, `cbrd_28055` 3), core 0. 증거 `/home/cubrid/ctp-run-out/workspace/shell-20261216T103739Z-2517324`.
- 돌리지 않은 것: 성능 재측정, sql/medium 전체(`/run all`이 돌릴 범위), memory check(지우기만 한 변경).
