# PR #9274 코드 리뷰 보고서

**PR:** [CUBRID/cubrid#9274](https://github.com/CUBRID/cubrid/pull/9274)
**제목:** [CBRD-28753] Stop sorting a heap scan's sector list at every statement
**작성자:** soheejung-cs
**HEAD SHA:** `80371d1220` (develop merge-base `b05ad28650`; CI 는 develop `075eb7beb7` 와 병합한 `25f142c71f` 를 시험, 로컬 `git merge-tree` 충돌 없음)
**JIRA:** CBRD-28753 (Sub-task, Confirmed, 담당 sohee jung) / 연관: 부모 CBRD-28748(PR #9170 머지 `6c2db3e6a3`, 이 정렬 제거를 그 리뷰에서 제안)
**TC PR:** CUBRID/cubrid-testcases#5131 (`tc/pr-9274` `e3d3356f27`, 변경 없음) / CUBRID/cubrid-testcases-private-ex#5882 (`b603b6757c`, 변경 없음)
**리뷰 일시:** 2026-12-18
**리뷰 결정:** 엔진 PR Approve 게시 6404434170 (`80371d1220`, 본문 코멘트 1건, 인라인 없음) / TC PR 두 건 리뷰 없음(변경 없음, 엔진 PR 머지 때 봇이 닫음) -- review session judgment (P41)

> **TL;DR** (Non-blocking): 정렬을 뺀 페이지 비트맵을 읽는 곳은 모두 앞에서부터 차례로 읽고 순서에 기대지 않는다. develop 대비 release `LIMIT 1` 1,000회 명령어 수가 섹터를 다시 받은 3,000섹터 힙에서 -35.8%, 단조 힙에서 -2.4% 이고 행 집합은 같다. 바뀌는 것은 일부 힙에서 `ORDER BY` 없는 스캔의 행 순서뿐이다.

## Summary

- **변경 요약**: 순차 스캔이 문장마다 페이지 비트맵(스캔이 open 에서 모으는 데이터 섹터 배열)을 VSID(볼륨, 섹터 번호) 순으로 정렬하던 `scan_heap_scan_sort_sectors ()` 를 지우고, 힙 스캔만 `file_collect_data_sectors ()` 가 full table(꽉 찬 섹터 표)을 partial table(덜 찬 섹터 표)보다 먼저 모으게 함.
- **주요 이슈**: 없음
- **확인 필요 사항**: JIRA Specification Changes 칸이 "None" 이라, 일부 힙의 `ORDER BY` 없는 행 순서 변화를 한 줄 적어 달라는 요청(P11)만 본문 코멘트에 둔다.

---

## Findings

없음

- 리더 점검: 비트맵을 읽는 곳은 `scan_heap_next_listed_page ()`(직렬)와 `input_handler_heap::init_on_main ()`(병렬, `ftab_set::split ()` 의 연속 구간 또는 granule) 둘이고 둘 다 0 번부터 선형으로 읽는다. 이 배열을 `bsearch` 하는 곳은 없다(`file_collect_data_sectors ()` 의 `bsearch` 는 따로 `qsort` 한 ftab 페이지 목록, `heap_bsmap`·`heap_file_order_cache`·`scan_bitmap_marks` 는 자기 사본을 정렬, 셋 다 `full_first=false` 로 순서 불변).
- 오류 경로: 두 표 순회를 하나의 루프로 합친 뒤에도 실패 시 헤더 unfix, 두 collector 해제, `ER_FAILED` 반환이 develop 과 같다. 임시 파일은 full table 차례를 `continue` 로 건너뛴다.
- Sanity scan(파일:라인 주석, 라이선스, include 순서, 매직 넘버, 프로토타입 순서): 해당 없음. `file_get_all_data_sectors ()` 주석의 `hfid (in)` 은 develop 주석을 옮긴 것이라 제외.

## 문제 판정

실제 문제. develop release `075eb7beb7` 는 비트맵을 읽는 쪽이 쓰지 않는 정렬(또는 정렬 확인)을 문장마다 한다. 섹터를 다시 받은 힙 `t`(2,880,000행, 3,000 full 섹터)에서 `select id from t limit 1` 1,000회가 develop 3.099G / head 1.989G `instructions:u` 로, develop 이 문장당 약 111만 명령어를 정렬에 쓴다. 성능 전용 변경이라 다른 엔진 비교는 하지 않았다.

## JIRA -> Engine PR

기준: Expected Result 가 JIRA 조건에서 성립하고, 설계 변경이 구현되고, 미정 항목이 닫힐 것. `design.md`/`test.md` 첨부 없음(Sub-task). 이 PR 이 맡은 것은 본문 표 "D-7 후속" 행과 Acceptance Criteria 3개다.

| 항목 | PR 상태 | 판정 |
|---|---|---|
| D-7 후속: FULL_FTAB -> PART_FTAB 순 수집, `scan_heap_scan_sort_sectors ()` 호출 제거 | `full_first` 인자 + `file_get_all_data_sectors_full_first ()`, 힙 스캔만 사용. 정렬 함수 삭제 | 충족 |
| AC1 전후 측정값 기록 | PR 본문 표(4개 힙), JIRA 12-16 댓글. 이 리뷰 재측정이 같은 방향(-2.4% / -35.8%) | 충족 |
| AC2 수정 전후 질의 결과 같음(행 집합 대조) | `m` 1,850,000행, `t` 2,880,000행 정렬 후 diff 0줄, 집계 동일. optdebug CS `PARALLEL(4)`/직렬 집계 동일 | 충족 |
| AC3 CTP sql/medium/shell 새 실패 없음 | run 49751605144: sql·medium 통과. shell NOK 2·sql_by_cci NOK 57 은 다른 PR 런에서도 같은 케이스 실패 | 충족 |
| Specification Changes "None" | PR Remarks 에 부수 변화(일부 힙의 행 순서) 기재, JIRA 스펙 칸에는 없음 | 충족 (스펙 칸 기록 요청, P11) |

연관 이슈 중 같은 결함을 다루는 것은 부모 CBRD-28748 의 D-7(PR #9170, 정렬 결과를 develop 과 같게 둔 채 비용만 줄임)이고, 이 PR 이 그 남은 부분을 닫는다.

## develop 대비 달라지는 것

| 형태 | develop | head | 문제 해결에 필요한가 |
|---|---|---|---|
| 섹터를 다시 받은 힙 `t` 의 `ORDER BY` 없는 순차 스캔 행 순서 | VSID 순, 첫 행 id 2007576 | 파일 표 순, 첫 행 id 1. 1,894,950줄 다름, 정렬 후 0줄 | 필요(정렬을 안 하면 모은 순서가 곧 읽는 순서). SQL 표준과 CUBRID 매뉴얼은 이 순서를 약속하지 않음(P58 settled) |
| 단조 힙 `m`(1,928섹터)·`s`(7섹터) 행 순서 | VSID 순 | 같음(1,850,000줄 diff 0줄) | - |
| `t` 를 읽는 디스크 순서 | 오름차순 1구간 | 오름차순 2구간(full table 구성요소마다 1구간, `cubrid diagdb -d 1`) | 필요. 구성요소 안은 VSID 순이라 구간 수는 ftab 페이지 수를 넘지 않음 |
| 병렬 스캔의 worker 분할 | 정렬 배열의 연속 구간 | 파일 표 순 배열의 연속 구간 | 필요. optdebug CS `parallel workers: 4` 집계 동일 |
| 문장당 명령어(`LIMIT 1`) | 기준 | `t` -1.11M, `m` -45K, `s` +8K(3회 범위 겹침) | 목적 |
| 다른 `file_get_all_data_sectors ()` 호출자 10곳, `file_probe_heap_sectors ()` | partial -> full | 그대로(`full_first=false`) | - |

## TC PRs

기준: 시나리오는 PR 검증 표 행과 JIRA `test.md` 시나리오이고, `test.md` 에 있거나 TC PR 이 언급하면 통과한다. 두 TC PR 은 봇 초기화 커밋뿐이고 변경 파일 0개다.

| 시나리오 | 근거 | 판정 |
|---|---|---|
| PR 측정 표 4행(명령어 수) | 성능 수치라 CTP 답안으로 판별 불가. 이 리뷰 release 재측정 | TC 대상 아님 |
| 단조 힙 행 순서 유지 | 기존 sql 18,223 / medium 답안이 CI 에서 통과(run 49751605144) | 기존 TC 로 덮임 |

판정: 추가 TC 불필요(결과 집합 불변, 성능 전용). 빈 TC PR 두 건은 리뷰하지 않는다(P19: 누락 TC 요청은 게시하지 않음).

## TLA+ Verification

판정: 해당 없음. `file_collect_data_sectors ()` 는 같은 파일 헤더 read latch 아래에서 같은 두 `file_extdata_apply_funcs ()` 순회를 순서만 바꿔 돈다. 그 순회는 다음 ftab 페이지를 fix 하기 전에 앞 페이지를 unfix 하므로(한 번에 한 페이지) 헤더 -> ftab 페이지 latch 순서가 그대로다. 비트맵은 스캔을 여는 스레드가 만들고 그 뒤에는 읽기만 한다. GLOSSARY "동시성에 닿는 변경" 밖.

## Runtime Verification

- **CI 재사용** (gha-ci run 49751605144, 엔진 `25f142c71f` = head + develop `075eb7beb7`, `tc/pr-9274`): build debug/release 통과, `sql` 18,223건, `medium` 975건 모두 통과. `shell` NOK 2(`check_option.sh`, `cbrd_27923.sh`)와 `sql_by_cci` NOK 57(shard 06 i18n·euckr·BINARY charset 54건 등)은 다른 PR 런 50208187232(`83f77acb9b`), 50203735032(`76192e6d27`), 50192304991(`bd4e875441`)에서도 같은 케이스가 실패(무관).
- **빌드**: CI release tarball `075eb7beb7`(develop, `libcubrid.so` `1c65342e...`) / `25f142c71f`(head, `1080cf08...`), CI optdebug `25f142c71f`(`f9e9e16b...`). head 에만 `file_get_all_data_sectors_full_first` 심볼.
- **DB**: 16 KB 페이지, 행 928 B. `s` 6,000행(7섹터), `m` 1,850,000행(1,928섹터, 먼저 적재), `f` 960,000행 적재 -> `t` 1,920,000행 적재 -> `drop table f` -> `t` 960,000행 추가(3,000 full 섹터, full table 구성요소 1,008 + 1,992).
- **명령어 수** (release SA `csql -S`, `select id from <t> limit 1` 1,000회, `perf stat -e instructions:u`, dev/head 3회 교대 중앙값): `s` 1.630G / 1.638G, `m` 1.905G / 1.861G (-2.4%), `t` 3.099G / 1.989G (-35.8%). 작성자 표(-0.2% / -2.9% / -36.5%)와 같은 방향.
- **행 집합** (release SA): `t` count 2,880,000, sum 4,147,201,440,000, min 1, max 2,880,000 두 빌드 동일. 전체 id 정렬 후 diff 0줄(`m`, `t`).
- **디스크 순서** (`cubrid diagdb -d 1`): `t` head 순서는 `2|470`..`4|456`(1,008) 다음 `0|2023`..`6|439`(1,992) 의 오름차순 2구간, 구성요소마다 정렬됨. `m`, `s` 는 1구간(develop 과 같음).
- **optdebug CS** (포트 1700 claim/release, `data_buffer_size=512M`): `t` `PARALLEL(4)`(trace `parallel workers: 4`)·`NO_PARALLEL_SCAN`·`LIMIT 1`(첫 행 1), `m` `PARALLEL(4)` 집계가 develop 과 같음. 서버 로그 assert/오류 0건, 코어 0. 서버와 master 정지.
- 메모리 점검(`use_system_malloc`)은 하지 않음: diff 가 할당·해제를 바꾸지 않는다.
