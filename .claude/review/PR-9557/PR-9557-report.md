# PR #9557 코드 리뷰 보고서

**PR:** [CUBRID/cubrid#9557](https://github.com/CUBRID/cubrid/pull/9557)
**제목:** [CBRD-29345] Keep a table with an open DROP in UPDATE STATISTICS ON ALL CLASSES, and stop at one that cannot be read
**작성자:** soheejung-cs
**HEAD SHA:** `3667a22080` (develop merge-base `531e34d0c7`)
**JIRA:** CBRD-29345, CBRD-29351 (둘 다 Correct Error, Open) / 연관: CBRD-28234, CBRD-27549
**TC PR:** CUBRID/cubrid-testcases-private-ex#6237 (`tc/pr-9557` `2c1c9b3cef`) / CUBRID/cubrid-testcases#5469 (변경 없는 draft)
**리뷰 일시:** 2026-12-28
**리뷰 결정:** 엔진 PR Approve / TC PR #6237 Approve

> **TL;DR** (Non-blocking): 두 이슈의 결함이 모두 고쳐졌습니다. 다만 커밋하지 않은 `CREATE` 의 테이블은 이제 목록에서 빠져, develop 이 만들던 통계가 만들어지지 않습니다. 결과가 틀리는 일은 아니므로 스펙 변화에 적어 달라고 제안합니다.

## Summary

- **변경 요약**: 테이블 목록을 루트 클래스 힙 대신 `_db_class` 질의(스냅숏)로 만들고, 차례에서 읽지 못한 테이블은 지워진 것만 건너뜁니다
- **주요 이슈**: 커밋하지 않은 `CREATE` 의 테이블이 표시 없이 빠집니다
- **확인 필요 사항**: 이 변화가 의도한 것인지

---

## Findings

### Non-blocking (should consider)

1. `network_interface_cl.c` `stats_get_top_level_classes ()` — 한 트랜잭션이 `DROP TABLE ta; CREATE TABLE ta ...; INSERT` 를 하고 문장이 도는 중에 커밋하면, 새 `ta` 는 통계를 얻지 못합니다. 기본과 `WITH FULLSCAN` 에서 `#objects` 가 develop 700, head 0 입니다. 커밋하지 않은 `CREATE` 만 있어도 같습니다. PR 의 스펙 변화에는 없습니다.
2. TC `cbrd_29345.sh:153` — `WITH NO HISTOGRAM` 에서 DROP 이 커밋되는 경우가 없습니다. 지워진 테이블만 건너뛰는 분기가 `stats_update_all_statistics ()` 에 새로 생겼습니다.

게시하지 않는 것: `optimization_level=2` 로 `optimizedb` 를 돌리면 develop 은 갱신하고 head 는 아무것도 하지 않은 채 0 으로 끝납니다. 내부 질의가 실행되지 않기 때문입니다. 매뉴얼은 2 를 질의를 실행하지 않는 수준으로 설명하고, csql 에서는 두 빌드 모두 문장을 실행하지 않습니다. 현장에서 안 쓰는 형태입니다.

## 문제 판정

**실제 문제**입니다. CI debug 빌드 develop `4dbae440b4` 에서 두 이슈가 재현됩니다. DROP 이 롤백된 테이블의 통계가 1 로 남고, `WITH NO HISTOGRAM` 은 lock timeout 앞에 성공 요약을 냅니다.

## JIRA -> Engine PR

| 항목 | PR 상태 | 판정 |
|---|---|---|
| CBRD-29345: DROP 이 롤백된 `ta` 의 통계가 501 | 기본, FULLSCAN, NO HISTOGRAM 모두 501 | 충족 |
| CBRD-29351: 요약 없이 lock timeout 오류만 | NO HISTOGRAM 도 오류만 | 충족 |

두 이슈에 `design.md` 는 없습니다. 이 PR 이 두 이슈를 모두 해결합니다.

## develop 대비 달라지는 것

| 형태 | develop | head | 문제 해결에 필요한가 |
|---|---|---|---|
| DROP 미커밋, ROLLBACK | 통계 1 | 501 (파티션 테이블도 같음) | 필요 |
| DROP 미커밋, NO HISTOGRAM | 기다리지 않음 | 기다림 | 필요, PR 에 적힘 |
| DROP 미커밋, NO HISTOGRAM, lock timeout 1초 | 성공 | 오류 | 기다림의 결과. `ON ta` 와 같은 방식 |
| ALTER 미커밋, NO HISTOGRAM, lock timeout | 요약 뒤 오류, 뒤 테이블 갱신 | 오류만, 뒤 테이블은 갱신 안 함 | 필요, PR 에 적힘 |
| DROP 한 세션이 앞서 끝난 테이블을 또 DROP, NO HISTOGRAM | 교착 없음 | 그 세션이 교착 희생자 | 기다림의 결과 |
| CREATE 또는 DROP+CREATE 미커밋, COMMIT | 통계 700 | 0 | **필요 없음 (Finding 1)** |
| REPEATABLE READ, 스냅숏 뒤에 커밋된 테이블 | 갱신 | 빠짐 | 필요 없음 (Finding 1 과 같은 원인) |
| `SET TRACE ON` 뒤 `SHOW TRACE` | NULL | 내부 질의의 trace | 표시만 다름 |

중간에 멈춘 뒤: 앞에서 끝난 테이블은 새 통계를 유지합니다. 그 트랜잭션은 계속 쓸 수 있고 앞뒤 `INSERT` 도 남습니다. 두 빌드가 같습니다. 자동 커밋이 아니면 잡은 락은 커밋이나 롤백까지 남습니다. 이것도 develop 과 같습니다.

## TC PRs

| 시나리오 | 근거 | 판정 |
|---|---|---|
| DROP 롤백 (기본, FULLSCAN, NO HISTOGRAM) | `cbrd_29345` 1a, 1b, 1c | 통과 |
| DROP 커밋 (기본) | 2 | 통과 |
| DROP 커밋 (NO HISTOGRAM) | TC 에 없음. 직접 돌려 성공 확인 | Finding 2 |
| lock timeout (기본, NO HISTOGRAM) | 3a, 3b | 통과 |
| 요약의 테이블 수 | 4 | 통과 |

PR 본문의 "develop NOK 4 (1a, 1b, 1c, 3b), OK 3 / PR OK 7" 은 debug 빌드에서 그대로 나옵니다.

## TLA+ Verification

해당 없음. diff 는 클라이언트 파일 `network_interface_cl.c` 하나이고, 락 종류, latch, 서버 코드, 공유 상태를 바꾸지 않습니다. 목록을 읽는 기존 방법을 다른 기존 방법으로 바꿉니다. DROP, COMMIT, ROLLBACK 과의 순서는 두 세션 실행으로 확인했습니다.

## Runtime Verification

- CI debug 빌드 한 쌍: develop `4dbae440b4` 와 PR 머지 `6e9a30fe35`. 두 세션 실행, 결과는 `evidence/4dbae-pair/`.
- `just ctp shell`, TC `2c1c9b3cef`, 같은 한 쌍: `cbrd_29345` 는 develop NOK 4 / OK 3, PR OK 7. PR 에서 `cbrd_28234`, `cbrd_28653`, `cbrd_27663`, `cbrd_27549_lock` 도 통과(5건 중 5건).
- 오늘 develop `418ad73eb6` 과 합친 optdebug 빌드 `e9641b9942`: range, hash, list 파티션 테이블에서 `ON ALL CLASSES` 와 `ON <테이블>` 의 통계와 히스토그램이 세 옵션 모두 같습니다(다른 줄 0). #9490 과 맞습니다.
- 오늘 develop `418ad73eb6`(CI debug)과 합친 빌드로 두 세션 실행(기본, NO HISTOGRAM)을 다시 돌렸고, 위 표와 결과가 같습니다. 앞선 한 번은 옛 서버가 섞여 버렸습니다.
- 테이블 3,040개(사용자 클래스 5,103개, 파티션 2,100개 포함), CI release 한 쌍, 3회. bench-env 없이 쟀고 매번 develop 을 먼저 돌렸습니다. 값은 `evidence/scale-3040.txt`. 느려지지 않았습니다.
- CI shell 실패 3건(`check_option`, `_06_partition_extend`, `cbrd_28802`)은 읽은 604개 실행 중 164, 285, 62개에서도 실패합니다. 이 PR 의 것이 아닙니다.

## Existing Comments

| 작성자 | 내용 | 상태 |
|---|---|---|
| beyondykk9 (review 6524941441, Comment) | 목록을 못 만들면 `ER_FAILED` 를 돌려줌, TC 의 `wait_blocked` 반환값을 안 봄 | 막을 문제 아니라고 적음. 중복 게시 안 함 |

## 증분 리뷰 (2dbcbcab45, 2026-12-28)

- 차이는 커밋 하나입니다. `network_interface_cl.c` 에서 `is_top_level_class ()` 선언 1줄을 지웁니다. head 소스에 이 이름은 남지 않았습니다. 빌드와 실행은 하지 않았습니다.
- Finding 1 해결: PR 본문의 스펙 변화에 커밋하지 않은 `CREATE` 와 `repeatable read` 가 적혔습니다. 동작은 그대로 둡니다.
- Finding 2 는 답이 없습니다. TC PR head 는 `2c1c9b3cef` 그대로입니다. 막지 않으므로 다시 적지 않았습니다.
- PR 9517 의 `KILL QUERY` 문제는 여기에 없습니다. 이 PR 에는 `do_end_updated_class ()` 도, 테이블마다 하는 커밋도 없습니다.
- 결정: Approve, 리뷰 6528184458.
