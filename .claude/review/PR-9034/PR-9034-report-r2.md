# PR #9034 코드 리뷰 보고서 (r2, 증분)

**PR:** [CUBRID/cubrid#9034](https://github.com/CUBRID/cubrid/pull/9034)
**제목:** [CBRD-28113] Compiling a query on a wide table takes time in proportion to its column count (1,000 columns: 70-270 ms against 1-3 ms on 11.4)
**작성자:** soheejung-cs
**HEAD SHA:** `a5e319a904` (r1 head `2b1303dad3` 뒤 `a0f2f9ec41` + develop merge)
**JIRA:** CBRD-28113
**TC PR:** CUBRID/cubrid-testcases#4834 (`b291ded410`, 빈 draft) / CUBRID/cubrid-testcases-private-ex#5564 (`20c5f2eeb4`, 빈 draft)
**리뷰 일시:** 2026-12-11
**리뷰 결정:** 엔진 PR r1 APPROVE (6277760614) 유지, 새 리뷰 없이 두 스레드에 확인 답글 / TC PR 두 개는 빈 draft라 리뷰 없음

> **TL;DR** (Non-blocking): `a0f2f9ec41` 은 r1의 두 항목을 제안대로 고쳤다. r1 재현(시각 0 통계에 내용 있는 히스토그램, 다른 세션의 DROP HISTOGRAM / 재분석)에서 캐시를 쥔 세션의 선택도가 `0.990099 -> 0.001` 로 따라오고, 통계 없는 1,000열 테이블의 재컴파일은 release에서 0.55~1.0 ms로 남는다. 새 발견 사항은 없다.

## Summary

- **변경 요약**: 시각 0에서 항목 수를 센 뒤 `hist->from_catalog = (n_entries <= 0)` 로 두어, 항목을 찾은 캐시는 통계를 다시 받을 때마다 다시 읽는다. `keys`, `btids` 는 `free_and_init ()` 으로 바꿨다. 주석 두 곳(`statistics.h`, `sm_get_class_with_statistics ()`)을 같은 뜻으로 고쳤다
- **주요 이슈**: 없음
- **확인 필요 사항**: 없음

---

## Findings

없음

r1 항목의 상태:

| r1 항목 | a0f2f9ec41 | 판정 |
|---|---|---|
| 1. 시각 0 + 내용 있는 히스토그램 캐시가 남음 (inline 4870659935) | `src/optimizer/histogram/histogram_cl.cpp:3906` `hist->from_catalog = (n_entries <= 0);` | 해결 (아래 s1, s3) |
| 2. `free (keys)`, `free (btids)` (inline 4870659950) | `src/object/object_accessor.c:4054`, `:4058` `free_and_init ()` | 해결 |

시각이 있는 통계는 세지 않아 `n_entries` 가 -1 이고 `from_catalog` 는 true 로 남는다. 그 캐시는 시각 비교(`class_stats_time_stamp != STATS_CLASS_TIME_STAMP ()`)로 버려지므로 r1 때와 같다.

## JIRA -> Engine PR

| 항목 | PR 상태 | 판정 |
|---|---|---|
| ER: 1,000열 RECOMPILE `count(1)` 2~3 ms (11.4) | release head `a5e319a904` 첫 실행 7.4~7.7 ms, 그 뒤 0.55~1.0 ms (6회 x 2, 호스트 1분 부하 96; develop `dd84074ab8` 23.5~31.9 ms 는 r1 측정) | 충족 |
| 수정 방향: 시각 0 + 카탈로그에서 읽은 캐시 유지 | 항목이 없던 캐시만 유지 | 충족 (r1 부분 -> 충족) |
| 나머지 행 | r1 보고서와 같음 (증분이 건드리지 않음) | 충족 |

판정: 충족.

## TC PRs

두 TC PR 모두 변경이 없다 (changedFiles 0). r1과 같다: 바뀌는 것이 요청 수와 컴파일 시간이라 CTP 결과로 드러날 항목이 없다.

## TLA+ Verification

해당 없음. 증분은 클라이언트 프로세스마다 따로 있는 워크스페이스 캐시(`SM_CLASS::histogram`)를 버리는 조건 한 줄과 `free` 두 줄, 주석만 바꾼다. 스레드나 트랜잭션이 함께 쓰는 상태는 바뀌지 않는다.

## Runtime Verification

- 빌드: gha-ci 타르볼 head `a5e319a904` (run 48702380895). optdebug libcubrid `9bdd6ce1fd3ca1ad`, release `7e638f7103afcc9d`. base 는 다시 돌리지 않고 r1 측정(develop `dd84074ab8`)을 쓴다.
- 두 세션 재현 (CS, 세션 A가 `select /*+ recompile */ count(*) from t where k = 1` 을 0초, 2초, 8초에 컴파일, 세션 B가 4초에 실행, 새 세션 C):

| 시나리오 | 준비 | 세션 B | A (optdebug) | C |
|---|---|---|---|---|
| s1 | 2,020행 FULLSCAN 분석 -> DELETE -> `WITH NO HISTOGRAM` | `update statistics on t with drop histogram` | 0.990099, 0.990099, 0.001 | 0.001 |
| s3 | s1과 같음 | `update statistics on t` | 0.990099, 0.990099, 0.001 | 0.001 |
| s4 | 빈 테이블, 분석 없음 | `update statistics on t with fullscan` (항목 2개 생김, 시각 0 유지) | 0.001, 0.001, 0.001 | 0.001 |
| s5 | 빈 테이블, 분석 없음 | 2,020행 INSERT 뒤 `update statistics on t with fullscan` | 0.001, 0.001, 0.990099 | 0.990099 |

  r1 head 는 s1, s3 에서 A 가 `0.990099` 에 머물렀다. s1 은 release 에서도 `0.990099, 0.990099, 0.001`. s4 는 A 가 "항목 없음" 캐시를 유지하는 경우인데, 빈 테이블의 히스토그램이라 새 세션과 선택도가 같다.
- 메모리: 같은 네 시나리오와 1,000열 재컴파일을 optdebug 에서 `use_system_malloc=yes` (install conf) + `MALLOC_CHECK_=3 MALLOC_PERTURB_=165` (서버와 csql)로 한 번 더 돌렸다. 선택도는 위 표와 같고 rc=0, 출력의 error/assert 0건, core 0개.
- CI 는 판정 근거로 쓰지 않았다 (리뷰 시점 run 48702380895 진행 중).
- 증거: `.claude/review/PR-9034/evidence-r2/`
