# PR #9496 코드 리뷰 보고서

**PR:** [CUBRID/cubrid#9496](https://github.com/CUBRID/cubrid/pull/9496)
**제목:** [CBRD-29363] Make the key buffer of a covered index scan with the first key that goes to its list
**작성자:** soheejung-cs
**HEAD SHA:** `3bd0860046` (develop merge-base `2d59fee350`)
**JIRA:** CBRD-29363 (Sub-task, Open) / 연관: CBRD-29298 (부모), CBRD-25632
**TC PR:** CUBRID/cubrid-testcases#5403 (`tc/pr-9496` `c2f019e6c6`) / cubrid-testcases-private-ex#6167 (변경 없음)
**리뷰 일시:** 2026-12-28
**리뷰 결정:** 엔진 PR Approve / TC PR #5403 Approve

> **TL;DR** (Non-blocking): 커버링 점 조회가 키 버퍼를 더는 꺼내지 않고, 네 빌드에서 돌린 결과가 develop 과 같습니다. 버퍼를 못 만들면 문장만 `-3` 으로 끝나고 서버는 계속 답합니다. 남는 것은 쓰는 곳이 없는 인자 하나입니다.

## Summary

- **변경 요약**: 커버링 인덱스 스캔의 키 버퍼(기본 20페이지, 320KB)를 첫 키를 넣을 때 만든다
- **주요 이슈**: 없음
- **확인 필요 사항**: 없음

---

## Findings

### Non-blocking (should consider)
- `src/query/list_file.c` `qfile_make_deferred_file ()` - `flag` 인자를 넘기는 곳이 `btree_dump_curr_key ()` 하나이고 값은 늘 `QFILE_FLAG_USE_KEY_BUFFER` 다. 주석의 `0 for the usual memory buffer` 는 쓰는 곳이 없다. NIT.
- PR 본문의 TC 경로가 `sql/_13_issues/_26_2h/cases/cbrd_29363.sql` 인데 실제 파일은 `sql/_36_guava/cbrd_29363/cases/cbrd_29363.sql` 이다.

## 문제 판정

**실제 문제.** develop `90f034edb3` release 에서 커버링 점 조회 100번이 키 버퍼 파일을 100번 꺼낸다(uprobe, `qmgr_create_new_temp_file`). 그 버퍼에 들어가는 키는 없다.

## JIRA -> Engine PR

| 항목 | PR 상태 | 판정 |
|---|---|---|
| 커버링 점 조회가 키 버퍼를 만들지 않는다 | 100번 -> 0번. 1행 조회와 없는 값 조회 모두 | 충족 |
| 여러 구간, 파티션, 되풀이되는 안쪽 스캔의 결과가 그대로다 | 질의 약 100개, debug 와 release, 버퍼 0/1/20페이지에서 결과 행 차이 0 | 충족 |

`design.md` 는 티켓에 없다.

## develop 대비 달라지는 것

| 형태 | develop | head | 문제 해결에 필요한가 |
|---|---|---|---|
| 키를 넣지 않는 커버링 스캔 | 버퍼를 꺼내고 돌려준다 | 꺼내지 않는다 | 예 |
| 메모리가 모자랄 때 그 스캔 | `-3` 으로 실패 | 답을 낸다 | 결과로 따라옴 |
| 메모리가 모자랄 때 키를 넣는 스캔 | 열 때 `-3` | 첫 키에서 `-3` | 예 |
| 큰 목록을 보통 버퍼로 바꾼 뒤 스캔을 다시 열 때 한 번에 읽는 키 | `temp_file_memory_size_in_pages` 로 계산 | `index_scan_key_buffer_pages` 로 계산 | 부수 효과. 결과는 같다 |
| 버퍼를 만드는 시점 | 페이지를 쥐지 않음 | 잎 페이지를 쥔 채 | 예. 버퍼를 넘친 목록이 임시 파일을 만드는 것은 develop 도 같은 자리다 |

`tfile_vfid` 가 NULL 인 목록을 보는 곳:

| 자리 | 안전한 이유 |
|---|---|
| `scan_empty_indx_cov_list ()` (되감기, 다음 구간) | NULL 을 먼저 묻고 `qfile_truncate_list ()` 로 간다 |
| `qfile_truncate_list ()`, `qfile_destroy_list ()` | 둘 다 NULL 을 묻는다 |
| `qfile_open_list_scan ()` 복사본 | `tuple_cnt` 0 이면 `qfile_scan_next ()` 가 페이지를 읽지 않고 `S_END` |
| `scan_init_indx_coverage ()` 재진입(파티션) | `type_list.domp` 로 열린 목록을 안다. 컬럼 0개인 목록은 파일이 생기지 않는다 |
| `qexec_clear_access_spec_list ()`, 병렬 스캔 전환 | close 는 `last_pgptr` 를, destroy 는 파일을 묻는다 |
| CONNECT BY 의 목록 교체 | destroy 뒤 보통 파일로 연다. develop 과 같다 |
| 여러 구간 최적화(MRO) | 행을 목록이 아니라 `multi_range_opt.tplrec` 에서 읽는다 |

이 목록은 스캔 밖으로 복사되거나 다른 목록에 붙지 않는다. 결과 목록이 아니어서 커밋 뒤 커서도 보지 않는다.

## TC PRs

| 시나리오 | 근거 | 판정 |
|---|---|---|
| 행, 없는 값, 개수 | #5403 Case 1 | 통과 |
| 빈 구간이 섞인 여러 구간 | Case 2 | 통과 |
| 키가 없던 안쪽 스캔의 되감기 | Case 3, 4 | 통과 |
| 내림차순, 큰 키, 파티션, DML, CONNECT BY | Case 5-8 | 통과 |
| 커버링 경로 증거 | Case 9 트레이스 `covered: true` | 통과 |

답안은 CI(optdebug)와 맞는다. develop 과 head 에서 같은 SQL 의 출력도 같다. 머리 주석에 `;` 가 없다. 판정: 충족.

## TLA+ Verification

해당 없음. 공유 상태(임시 파일 목록, 질의 항목)와 그 뮤텍스를 다루는 코드는 그대로다. 새로 생긴 순서는 잎 latch 다음에 두 뮤텍스를 잡는 것 하나다. `query_manager.c` 에서 두 뮤텍스를 쥔 구간은 페이지를 fix 하지 않으므로 고리가 생기지 않는다.

## Runtime Verification

- 빌드: gha-ci 의 `51a8925d21`(head + develop `90f034edb3`)과 develop `90f034edb3`, optdebug 와 release. 직접 빌드 없음. 이후 develop `6626f31b3b` 와는 텍스트 충돌이 없고, 합친 소스의 빌드는 하지 않았다.
- 결과 비교: 세미/안티/외부 조인, 상관 서브쿼리, 건너뛰기 스캔, 느슨한 스캔, MRO, 병렬(4), 해시/머지 조인, 파티션, DML, CONNECT BY. 결과 행 차이 0. 트레이스 차이는 병렬 일꾼의 몫과 fetch 수, 정렬 페이지 수다. 병렬 `readkeys` 48061/48062 는 develop 에서도 12번 중 2-3번 갈린다.
- 목록이 100페이지를 넘어 교체되는 경로(`max_pages_in_temp_file_cache=100`): 두 빌드가 만든 파일 수가 같다.
- 버퍼 할당 실패 주입: head 는 6문장이 `-3` 으로 끝나고, 실패를 풀면 다음 실행이 모두 정상이다. 서버 유지, 코어와 assert 없음.
- 강제 중단 3번 뒤 정상. `MALLOC_CHECK_=3 MALLOC_PERTURB_=165` 에서 오류 없음.
- 명령어 수(release, 4,000문장, 세 번의 중앙값, 문장당): 1행 78,079 -> 77,251 (-1.1%), 없는 값 76,324 -> 75,478 (-1.1%), 기본 키 조회 +0.02%, 버퍼를 쓰는 조인 +0.06%.
- CI run 51558027439: sql, medium, sql_by_cci 통과. shell 3건 실패 중 `_06_partition_extend`(최근 90개 실행 중 30개)와 `check_option`(4개)은 다른 PR 에서도 난다. `view03` 은 head 빌드에서 로컬 CTP 로 통과(view 디렉터리 3/3).
- 돌리지 않은 것: 접속이 많은 경우의 이득, 임시 공간이 바닥나는 경우(고치지 않은 코드).
