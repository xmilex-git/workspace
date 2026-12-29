# PR #9517 코드 리뷰 보고서 (2차, 증분)

**PR:** [CUBRID/cubrid#9517](https://github.com/CUBRID/cubrid/pull/9517)
**제목:** [CBRD-29401] Commit each class of an auto-commit UPDATE STATISTICS over many classes
**작성자:** soheejung-cs
**HEAD SHA:** `d5a0c88978` (develop merge-base `b03938100f`), 1차는 `533f8f4515`
**JIRA:** CBRD-29401 (Sub-task, Confirmed) / 연관: CBRD-29298 (부모)
**TC PR:** CUBRID/cubrid-testcases-private-ex#6198 (`tc/pr-9517` `203c1759f0`) / CUBRID/cubrid-testcases#5429 (변경 없음)
**리뷰 일시:** 2026-12-29
**리뷰 결정:** 엔진 PR Request changes (review 6540965175) / TC PR #6198 Approve (review 6540965339)

> **TL;DR** (Blocking): 1차에서 막은 취소 유실은 고쳐졌습니다. 새로 막는 것은 하나입니다. `ON ALL CLASSES` 의 마지막 순서 테이블이 도중에 DROP 되면, 끝 커밋이 로그를 쓰지 않아 HA 문장 로그가 빠지고 방금 커밋한 통계도 서버 강제 종료로 사라질 수 있습니다.

## Summary

- **변경 요약**: 테이블 사이의 커밋을 따로 두어 취소와 문장 정보를 남기고, 디스크 쓰기는 끝 커밋이 한 번만 기다립니다
- **주요 이슈**: 끝 커밋의 트랜잭션에 로그가 없으면(`tail_lsa` NULL) 문장 로그도, 디스크 대기도 없음
- **확인 필요 사항**: 없음

---

## Findings

### Blocking (must fix)

1. `src/communication/network_interface_cl.c:6983` (6831 도 같음) — 마지막 테이블은 끝 커밋에 맡기는데, 그 테이블이 도중에 지워지면 `continue` 로 건너뜁니다. 끝 커밋에는 로그가 없어 `log_commit_local ()` 이 `repl_records` 를 버리고 `logpb_flush_pages ()` 도 부르지 않습니다.
   - HA 노드 하나, debug: 문장은 성공. develop 로그에는 `update statistics on all classes` 가 있고 PR 에는 없음.
   - HA 없음, debug, 문장이 끝난 직후 `kill -9`: 테이블 20개의 40행 중 38행만 남은 경우가 6번 중 3번. 활성 로그 쓰기를 200ms 늦추면 2번 모두 30행. 마지막 커밋이 정상이면 같은 조건에서 모두 남음.
   - 계측 빌드의 기록: PR `LastCommit logged=0 repl=1`, 시험 수정 `logged=1 repl=1` 뒤 디스크 대기.
   - 시험 수정: 중간에 커밋한 문장이면 끝 커밋 전에 `log_append_empty_record ()`. 문장 로그가 남고 40행도 모두 남음(2번 모두).

### 1차 지적의 결과

| 1차 | 지금 |
|---|---|
| 취소 유실 | 고쳐짐. `KILL QUERY` 유실 PR 40번 중 0, develop 40번 중 0. JDBC 취소 PR 0, develop 1 |
| `ON ALL CLASSES` 의 문장 로그가 첫 커밋과 함께 나감 | 고쳐짐. 문장 끝에 씀 |
| 빈 테이블 1,000개 10.8초 | 고쳐짐. 중앙값 develop 1,216ms, PR 938ms. `NO HISTOGRAM` 342ms, 256ms |
| TC 에 `KILL QUERY` 없음, 처리 순서 가정 | 고쳐짐 |

## 문제 판정

**실제 문제** (1차와 같음). develop `0eb135064b` 에서 `cbrd_29401` 1 b, 2 b 의 `ALTER TABLE` 이 lock timeout 으로 실패합니다.

## JIRA -> Engine PR

| 항목 | PR 상태 | 판정 |
|---|---|---|
| 끝난 테이블의 DDL 과 SELECT 가 기다리지 않음 | `cbrd_29401` 1, 2, 6 통과 | 충족 |
| 도중에 지운 행을 vacuum 이 치움 | 1차에서 확인, 커밋 시점은 같음 | 충족 |
| 자동 커밋이 아니면 ROLLBACK 이 되돌림 | `cbrd_29401` 4 통과 | 충족 |

## develop 대비 달라지는 것

| 형태 | develop | head | 문제 해결에 필요한가 |
|---|---|---|---|
| 마지막 테이블이 도중에 DROP 된 `ON ALL CLASSES` | 문장 로그 있음 | 없음, 커밋도 안 기다림 | **필요 없음 (Finding 1)** |
| 중간 커밋의 디스크 대기 | 문장당 한 번 | 중간은 안 기다리고 끝에 한 번 | 필요 |
| 목록의 뒤 테이블이 지워짐 | DROP 이 기다림 | `Unknown class "dba.t"` | 필요, PR 에 적힘 |
| 도중 실패 뒤 끝난 테이블의 히스토그램 | 되돌아감 | 남음 | 필요, PR 에 적힘 |

- 디스크를 기다리지 않는 커밋은 이 문장의 중간 커밋뿐입니다. `log_change_tran_as_completed ()` 의 다른 호출자는 `is_statement_going_on` 이 꺼져 있어 전과 같습니다.
- 도는 중에 서버를 12번 `kill -9`: 복구 뒤 행 수가 죽기 전에 다른 세션이 본 수보다 적은 적이 없고, 일부만 남은 테이블도 없음. checkdb rc=0.
- `file_map_pages ()` 가 취소를 오류로 돌려주는 변경: 조건부 latch 로 부르는 곳은 `catalog_find_optimal_page ()` 하나이고, 그때 쥔 페이지가 없습니다.

## TC PRs

| 빌드 (debug) | `cbrd_29401` | `cbrd_28653` | `cbrd_28234` |
|---|---|---|---|
| develop `0eb135064b` | NOK 6 (1 a, 1 b, 2 a, 2 b, 3, 5 b) | - | - |
| 앞 head 의 머지 `2ce6714465` | NOK 2 (5 a, 6) | - | - |
| 지금 head 의 머지 `3c935c3e4b` | 모두 OK | OK | OK |

Finding 1 의 경우는 TC 에 없습니다. HA 구성이 필요해 요청하지 않았습니다.

## TLA+ Verification

```
TLA+ 검증: 실패 — 모델은 게시 뒤 삭제(P75)
- 속성: C1 성공한 문장의 커밋은 모두 디스크에 있음, C3 ON ALL CLASSES 는 문장 로그 하나: safety, TLC 실패 (출처: PR 설명)
         C4 문장 로그는 끝에, C5 목록은 테이블마다 로그, C6 취소를 지우지 않음, C7 행 로그 없음, C8 락은 하나: safety, TLC 통과 (출처: PR 설명, JIRA)
         후보 수정을 넣으면 C1~C8 모두 TLC 통과, IndInv 귀납성 Apalache
- 결함: H1 = Finding 1. CI debug 빌드에서 재현, 후보 수정 cfg 통과
- mutant: 7개 모두 위반 검출
- 경계: 테이블 3, scale 4, 귀납 3, liveness 2; 취소 1번. TLAPS 요청 없음
- trace validation: 수용 7건, 거부 4건 (HA 노드 하나, 계측 optdebug d5a0c88978)
- 반례: H1 하나, 재현됨. 클라이언트가 죽는 경우는 기록에 없음
RESULT: FAILED (1)
```

## Runtime Verification

- CI 빌드: develop `0eb135064b`, PR 머지 `3c935c3e4b`(run 52457448285), debug 와 release. 다른 세션의 빌드와 함께 돈 장비입니다.
- 시간: release, 번갈아 11번. 메모리: `use_system_malloc=yes MALLOC_CHECK_=3 MALLOC_PERTURB_=165`, 성공, lock timeout, 취소, 도중 DROP 에서 이상 없음.
- HA 는 노드 하나에서 `cubrid diagdb -d 8` 로 로그를 읽었습니다. 이번에는 두 노드로 돌리지 않았습니다.
