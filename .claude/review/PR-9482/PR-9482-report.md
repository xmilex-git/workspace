# PR #9482 코드 리뷰 보고서

**PR:** [CUBRID/cubrid#9482](https://github.com/CUBRID/cubrid/pull/9482)
**제목:** [CBRD-29335] Reuse the unpacked partition expression of a partitioned table
**작성자:** soheejung-cs
**HEAD SHA:** `819db0fec9` (develop merge-base `6249fbd06d`)
**JIRA:** CBRD-29335 (Sub-task, Open) / 연관: CBRD-29298 (상위)
**TC PR:** CUBRID/cubrid-testcases#5386 (`tc/pr-9482` `f68d1a8103`, 빈 draft) / CUBRID/cubrid-testcases-private-ex#6147 (`dc7a341ec2`, 빈 draft)
**리뷰 일시:** 2026-12-24
**리뷰 결정:** 엔진 PR Comment / TC PR 두 개는 변경이 없어 리뷰하지 않음

> **TL;DR** (Non-blocking): 식을 빌리고 돌려놓는 절차에서 결함을 찾지 못했습니다. 다만 보관한 식이 테이블마다 약 330KB 남고 상한이 없습니다. 이 점은 PR 설명에 없습니다.

## Summary

- **변경 요약**: 풀어 놓은 분할 식을 분할 캐시 항목의 자리 32개에 두고, 잠금을 쥔 문장이 꺼내 쓴 뒤 돌려놓는다
- **주요 이슈**: `partition.c:125` 보관하는 식의 메모리에 상한이 없음
- **확인 필요 사항**: 테이블이 많은 DB 에서 이 메모리를 받아들일지

---

## Findings

### Non-blocking (should consider)

1. `src/query/partition.c:125` - 캐시 항목마다 식을 32개까지 쥐고, DDL 이나 서버 종료 때만 놓는다.
   ```c
   #define PARTITION_PRED_SLOTS 32
   #define PARTITION_PRED_SLOTS_PER_THREAD 2
   ```
   식 하나는 `XASL_UNPACK_INFO` (식을 푼 메모리 덩어리의 머리)만 4,152바이트다. 이 가운데 4,096바이트는 푸는 동안에만 쓰는 배열이다. 파티션 2개인 테이블 320개를 쓰면 서버 메모리가 develop 은 28MB, 이 PR 은 131MB 늘었다. 필터 조건 캐시는 `max_filter_pred_cache_entries` (기본 1000)로 개수를 제한한다.

## 문제 판정

**실제 문제** (비용). develop debug 빌드(`6249fbd06d`)에서 `stx_map_stream_to_func_pred ()` 호출을 uprobe 로 셌다. 기본 키 SELECT 20번에 20번, UPDATE 20번에 40번이다. 이슈의 설명과 같다.

## JIRA -> Engine PR

| 항목 | PR 상태 | 판정 |
|---|---|---|
| 1행 SELECT, UPDATE 비용이 준다 | 식을 푸는 횟수가 20 -> 0, 40 -> 0. 명령어 수(-6.3%, -4.2%)는 작성자 측정이고 다시 재지 않음 | 충족 |
| 분할 정의를 바꾼 뒤 새 식을 쓴다 | COALESCE, REORGANIZE, 다른 식으로 다시 분할한 뒤 결과가 develop 과 같음. TLA+ C3 | 충족 |
| 상수가 든 식도 되풀이해 맞다 | `to_char(d,'YYYY-MM')`, `substr(s,1,1)` 분할에서 준비문 반복 결과가 develop 과 같음 | 충족 |

판정: 충족. 첨부 문서는 없다.

## develop 대비 달라지는 것

| 형태 | develop | head | 문제 해결에 필요한가 |
|---|---|---|---|
| 분할 식의 수명 | 문장이 끝나면 해제 | 캐시 항목이 사라질 때까지 보관 | 필요. 양은 Findings 1 |
| 잠금을 쥔 문장의 SELECT, INSERT, UPDATE, DELETE, 집계 | 매번 푼다 | 자리에서 꺼낸다 | 필요 |
| 외래 키 검사, 파티션을 지정한 DML | 매번 푼다 | 같음 | - |
| 결과, 오류, 플랜 | - | 비교 SQL 출력의 다른 줄 0 | - |

## TC PRs

| 시나리오 | 근거 | 판정 |
|---|---|---|
| 기존 파티션 케이스 | CI run 51359046324 `sql` 18,313건 실패 0 | 통과 |
| DDL 과 DML 동시 실행 | 작성자 실행, 이 리뷰의 45초 실행 | 통과 |

두 TC PR 은 빈 draft 다. 결과가 바뀌지 않으므로 새 케이스가 없어도 된다고 판단했다.

## TLA+ Verification

```
TLA+ 검증: 통과 - .claude/review/PR-9482/tla/pred-slots
- 속성: C1 한 번에 한 곳만 사용, C2 해제된 항목에 닿지 않음, C3 새 정의 사용, C4 앞 문장의 값이 없음, C5 누수 없음, C6 혼자 도는 문장은 다시 풀지 않음
  모두 safety, TLC 통과, IndInv 귀납성 Apalache 통과, TLAPS 요청 없음 (출처: PR 설명, JIRA)
- 결함: 없음
- mutant: 9개 모두 위반 검출 / 살아남은 mutant: 없음
- 경계: 맥락 3, DDL 1; scale DDL 3; 귀납성은 DDL 횟수 제한 없음(맥락 3, 식 5 고정)
- trace validation: 수용 2건(82, 195 사건), 거부 2건. CI debug 빌드에 uprobe
- 반례: 귀납 불변식이 약해 나온 1건, 도달할 수 없는 상태라 보강
- 기록에 없는 분기: 식 풀기 실패(malloc 실패), 캐시에 늦게 넣은 쪽
RESULT: OK
```

## Runtime Verification

- 빌드: gha-ci debug(optdebug) tarball. head 는 `c167b2a32d` (PR head 를 develop `6249fbd` 에 머지), base 는 develop `6249fbd06d`. release 는 돌리지 않았다.
- 비교 SQL(`evidence/func.sql`): 여러 번 겹친 조인, MERGE, REPLACE, 중첩 트리거, PL/CSQL 함수, 파티션 DDL, 시간대 변경. 다른 줄 0. 플랜 캐시를 끈 실행(`max_plan_cache_entries=-1`, `use_system_malloc=yes`, `MALLOC_PERTURB_=165`)도 0.
- 병렬: `parallel workers: 4` 인 질의 3개의 결과가 두 빌드에서 같다.
- 동시 실행 45초(DML 세션 4개, 온라인 인덱스 성공과 실패, REORGANIZE, 세션 강제 종료): 두 서버 모두 살아 있고 잘못 들어간 행 0.
- 메모리(`evidence/mem2.sh`, 빌드마다 1회): RssAnon develop 494,056 -> 522,728 kB, head 491,840 -> 625,984 kB.
- CI shell 실패 2건은 이 PR 과 무관하다. `_06_partition_extend` 는 최근 다른 run 60여 개에서도 실패했다. `bug_bts_17534` 의 core 는 장애 주입 함수 `fi_handler_random_exit` 가 일부러 낸 것이다.
