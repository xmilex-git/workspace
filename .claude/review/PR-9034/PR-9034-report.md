# PR #9034 코드 리뷰 보고서

**PR:** [CUBRID/cubrid#9034](https://github.com/CUBRID/cubrid/pull/9034)
**제목:** [CBRD-28113] Compiling a query on a wide table takes time in proportion to its column count (1,000 columns: 70-270 ms against 1-3 ms on 11.4)
**작성자:** soheejung-cs
**HEAD SHA:** `2b1303dad3` (develop merge-base `dd84074ab8`, 현재 develop tip과 같음)
**JIRA:** CBRD-28113 (Correct Error, Confirmed, 담당 soheejung) / 연관: CBRD-28318 (VARCHAR 조인 히스토그램 비용, Resolved, 다른 결함), CUBRIDQA-1714 / 1733 (측정 출처)
**TC PR:** CUBRID/cubrid-testcases#4834 (`tc/pr-9034` `fcc6b9d3a7`, 빈 draft) / CUBRID/cubrid-testcases-private-ex#5564 (`47735e50f3`, 빈 draft)
**리뷰 일시:** 2026-12-10
**리뷰 결정:** 엔진 PR APPROVE (review 6277760614, inline 4870659935 / 4870659950, 2026-12-10 게시) / TC PR #4834, #5564 빈 draft라 리뷰 없음

> **TL;DR** (Non-blocking): 통계 없는 넓은 테이블의 재컴파일은 develop 23.5~31.9 ms -> head 0.40~0.59 ms (release, 1,000열)로 줄었고 JIRA Expected Result를 충족한다. 다만 "히스토그램을 쓰는 경로는 모두 통계 시각을 바꾼다"는 전제는 클라이언트가 행 수 0인 통계의 시각을 0으로 지우는 경우에 깨진다. 그래서 내용이 있는 히스토그램을 시각 0으로 캐시한 세션은 다른 세션이 히스토그램을 지우거나 다시 써도 옛 값을 계속 쓴다.

## Summary

- **변경 요약**: 시각 0 통계에서 카탈로그로 읽은 히스토그램 캐시(`from_catalog`)를 유지하고, 시각 0 클래스는 `_db_histogram` 항목 수를 한 요청으로 먼저 세어 0이면 열별 조회를 건너뛴다
- **주요 이슈**: 비운 테이블을 `WITH NO HISTOGRAM` 으로 분석한 뒤 다른 세션이 히스토그램을 지우거나 다시 쓰면, 캐시를 쥔 세션은 옛 선택도(`sel 0.990099`)를 계속 쓴다 (develop과 새 세션은 `sel 0.001`)
- **확인 필요 사항**: 없음

---

## Findings

### Non-blocking (should consider)

1. `src/object/schema_manager.c:4136-4146`, `src/optimizer/histogram/histogram_cl.cpp:3834` -- 카탈로그에서 읽은 캐시는 내용이 있어도 시각 0이면 유지된다. 클라이언트 `stats_client_unpack_statistics ()` 는 `heap_num_objects == 0` 인 통계의 시각을 0으로 지운다 (`class_stats_p->time_stamp = 0;`). 그래서 서버가 시각을 바꿔도 클라이언트 쪽 비교는 0 == 0 으로 같고, 주석의 "every path that writes a histogram changes the time stamp" 는 이 경우에 성립하지 않는다.
   - 재현 (CS optdebug, 세션 A가 `;plan detail` 로 `k = 1` 을 2초 간격 재컴파일): `t` 에 2,020행 -> `UPDATE STATISTICS ON t WITH FULLSCAN` -> `DELETE FROM t` -> `UPDATE STATISTICS ON t WITH NO HISTOGRAM`. 그 뒤 세션 B가 `UPDATE STATISTICS ON t WITH DROP HISTOGRAM` 또는 `UPDATE STATISTICS ON t`.
   - 세션 A 세 번째 컴파일: head `sel 0.990099`, base `sel 0.001`, 새 세션 C `sel 0.001` (두 변형 모두).
   - 영향: 통계 행 수가 0인 동안만 생기므로 이번 재현에서 card 는 양쪽 다 0이다. plan dump 의 sel 과 세션마다 다른 추정이 남는다. 클래스가 decache 되거나 행이 있는 통계가 갱신될 때까지 유지된다.
   - 제안: 시각 0에서 유지하는 캐시를 "항목이 하나도 없던 캐시"로 좁힌다 (`hist->from_catalog = (n_entries == 0);` 를 세기 뒤로). JIRA 재현(통계 없는 테이블)은 `n_entries == 0` 이라 이득이 그대로 남는다. 이 수정은 빌드로 확인하지 않았다.
2. `src/object/object_accessor.c:4054`, `:4058` -- `free (keys)`, `free (btids)` 가 `free_and_init ()` 이 아니다 (reference.md Memory Management). 같은 함수의 `found_oids` 는 `free_and_init ()` 을 쓴다.

## JIRA -> Engine PR

JIRA에 `design.md` / `test.md` 첨부가 없다. 행은 Expected Result와 두 분석 댓글(ryoo 4780145, shpark 4780624)의 수정 방향이다.

| 항목 | PR 상태 | 판정 |
|---|---|---|
| ER: 1,000열 RECOMPILE `count(1)` 2~3 ms (11.4) | release head 첫 실행 5.4~5.6 ms, 그 뒤 0.40~0.59 ms (develop 23.5~31.9 ms) | 충족 |
| ER: `select c0001 ... limit 1` 0~1 ms | head 첫 8.9 ms, 그 뒤 0.8~1.3 ms (develop 28.5~33.4 ms) | 충족 |
| ER: 최적화 수준 2 `count(1)` 0~1 ms | head 0.31~0.39 ms (develop 28.7~31.6 ms) | 충족 |
| 수정 방향: 시각 0 + 카탈로그에서 읽은 캐시 유지, CREATE TABLE 빈 캐시는 한 번 읽기 | `from_catalog` 로 구현 | 부분 (Non-blocking 1) |
| 수정 방향(보조): `btree_find_multi_uniques ()` 묶음 조회 | 시각 0 클래스에만 묶음 세기, 0이면 생략 | 충족 (시각 있는 클래스는 PR Remarks에 이유) |

통계를 갱신한 1,000열 테이블의 세션 첫 컴파일은 양쪽 모두 61~73 ms로 같다. JIRA 재현(통계 없음)의 범위 밖이고 PR이 "남는 비용"으로 적었다. 같은 결함을 적은 연관 이슈는 없다 (CBRD-28318은 VARCHAR 조인 히스토그램의 다른 결함).

판정: 충족 (Non-blocking 1은 시각 0 + 내용 있는 히스토그램이라는 좁은 경우).

## TC PRs

두 TC PR 모두 변경이 없다 (`compare develop...tc/pr-9034` files 0). PR 본문은 "바뀌는 것이 서버 요청 수와 컴파일 시간뿐"이라 TC를 넣지 않았다고 적었다.

| 시나리오 | 근거 | 판정 |
|---|---|---|
| 통계 없는 넓은 테이블 재컴파일 시간 | PR 측정표, 이 리뷰의 release 측정 | TC 없음 (시간만 바뀜) |
| 다른 세션의 UPDATE STATISTICS 뒤 캐시 갱신 | PR Remarks 수동 확인 | TC 없음 |

판정: TC 미충족이나 성능 변경이라 CTP 결과로 드러날 항목이 없다. 빈 draft 두 개는 따로 리뷰하지 않는다.

## TLA+ Verification

해당 없음. diff는 공유 상태를 쓰지 않는다. 바뀌는 것은 클라이언트 프로세스마다 따로 있는 워크스페이스 캐시(`SM_CLASS::histogram`)를 언제 버리는지와, 카탈로그를 읽는 요청의 개수다. 서버의 lock, latch, MVCC 경로와 공유 캐시는 바뀌지 않는다 (`btree_find_multi_uniques ()` 는 기존 함수를 그대로 쓴다). 다른 세션의 쓰기에 대한 캐시 신선도는 Runtime Verification의 두 세션 재현으로 확인했다.

## Runtime Verification

- 빌드: gha-ci 타르볼. head `2b1303dad3` optdebug (run 48503665419, libcubrid `c40984b0f7bacd62`) / release (`380cf3d795a7d633`). base develop `dd84074ab8` optdebug (run 48481944310, `c60f52df7ac57ed7`) / release (`103c6c9b66ebb7f1`).
- 시간 측정: release, CS 서버, `csql ;time on`, JIRA 재현 테이블(1,000 INT 열, 8행), 6회 연속 RECOMPILE을 2회 반복. 호스트 1분 부하 28.3~28.6. 숫자는 위 JIRA 표.
- 캐시 신선도: CS optdebug, 두 세션. TRUNCATE 뒤 재분석은 head와 base 모두 `0.990099 -> 0.001` 로 같다 (TRUNCATE는 통계 시각을 남김). `WITH NO HISTOGRAM` 뒤 DROP HISTOGRAM과 재분석은 head만 `0.990099` 에 머문다 (Finding 1).
- 메모리: head optdebug CS 서버와 csql에 `MALLOC_CHECK_=3 MALLOC_PERTURB_=165`. 재현 질의 17개 rc=0, 에러 0, assert와 core 없음. `use_system_malloc` 은 켜지 않았다 (새 코드는 클라이언트 `malloc`).
- CI는 판정 근거로 쓰지 않았다 (리뷰 시점 test_medium fail, sql/shell 진행 중).
- 증거: `.git_ignored_dir/scratch/pr9034/evidence/`
