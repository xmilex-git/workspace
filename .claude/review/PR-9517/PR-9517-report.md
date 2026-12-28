# PR #9517 코드 리뷰 보고서

**PR:** [CUBRID/cubrid#9517](https://github.com/CUBRID/cubrid/pull/9517)
**제목:** [CBRD-29401] Commit each class of an auto-commit UPDATE STATISTICS over many classes
**작성자:** soheejung-cs
**HEAD SHA:** `533f8f4515` (develop merge-base `61f306a8cf`)
**JIRA:** CBRD-29401 (Sub-task, Open) / 연관: CBRD-29298 (부모)
**TC PR:** CUBRID/cubrid-testcases-private-ex#6198 (`tc/pr-9517` `3d6458d01f`) / CUBRID/cubrid-testcases#5429 (변경 없는 draft)
**리뷰 일시:** 2026-12-28
**리뷰 결정:** 엔진 PR Request changes / TC PR #6198 Comment

> **TL;DR** (Blocking): 테이블마다 하는 커밋이 서버의 취소 표시를 지웁니다. 그래서 `KILL QUERY` 나 `Statement.cancel ()` 을 받은 문장이 남은 테이블을 모두 돌고 성공으로 끝나는 경우가 있습니다. 끝난 테이블의 DDL 과 vacuum 은 PR 설명대로 기다리지 않습니다.

## Summary

- **변경 요약**: 자동 커밋인 `UPDATE STATISTICS` 가 테이블 하나를 마칠 때마다 복제 로그를 쓰고 커밋합니다
- **주요 이슈**: 취소 유실(Blocking), `ON ALL CLASSES` 의 복제본 통계가 오래된 데이터로 만들어짐, 작은 테이블이 많으면 문장이 길어짐
- **확인 필요 사항**: PR 설명의 시간 측정(빈 테이블 3,000개, 9.7초와 9.9초)이 이 head 의 값인지

---

## Findings

### Blocking (must fix)

1. `src/query/execute_statement.c:5417` `do_end_updated_class ()` — 중간의 `tran_commit (false)` 이 `logtb_clear_tdes ()` (트랜잭션 상태 초기화)에서 `tdes->interrupt` 를 지웁니다. 테이블의 마지막 확인과 커밋 사이에 온 취소가 사라지고, 문장은 남은 테이블을 모두 돈 뒤 성공으로 끝납니다. develop 은 문장 안에 커밋이 없어 표시가 다음 확인까지 남습니다.
   - CI debug 한 쌍, 작은 테이블 700개: 접수된 `KILL QUERY` 뒤 0.2초 넘게 더 돌다 성공한 경우가 develop 45번 중 0번, PR 31번 중 6번.
   - 같은 빌드, JDBC `Statement.cancel ()`: develop 40번 중 6번, PR 18번 중 12번이 사라졌습니다. develop 도 일부를 놓치므로 차이만 근거로 씁니다.
   - 계측 빌드, 테이블 338개: 25번 중 11번에서 커밋이 표시를 지움. 그 뒤 107~302개 테이블을 더 돌았습니다.
   - 표시를 커밋 뒤에 남기기만 한 시험은 부족했습니다. 14번 중 11번이 여전히 끝까지 돌았습니다. `stats_log_update_progress ()` 의 `heap_get_class_name ()` 이 표시를 읽고 오류를 버립니다. 이 틈은 develop 에도 있습니다.

### Non-blocking (should consider)

2. `src/query/execute_statement.c:5410` — `ON ALL CLASSES` 의 문장 로그가 첫 커밋과 함께 나갑니다. 문장이 도는 동안 들어온 행이 복제본 통계에 빠집니다. 두 노드에서 테이블 8개를 500행에서 1,000행으로 늘렸을 때 복제본의 `#objects` 가 develop 1000, PR 500 입니다. 결과가 틀리는 일은 아닙니다.
3. `src/query/execute_statement.c:5417` — 테이블마다 커밋해서, 작은 테이블이 많으면 문장이 길어집니다. 빈 테이블 1,000개에서 중앙값이 develop 1.5초, PR 10.8초입니다. PR 설명은 차이가 있다고 보기 어렵다고 적었습니다. 커밋마다 로그를 내리는 시간으로 보이지만, 따로 가려내지는 않았습니다.
4. TC `cbrd_29401.sh` — 살아 있는 문장을 `KILL QUERY` 로 멈추는 경우가 없습니다.
5. TC `cbrd_29401.sh` — `t_first` 가 `t_last` 보다 먼저 처리된다고 가정합니다. PR #9557 과 함께 넣으면 순서가 반대가 되어 1 a 와 3 이 실패합니다.

## 문제 판정

**실제 문제**입니다. CI debug 빌드 develop `6a31cab` 에서 이미 끝난 테이블의 `ALTER TABLE` 과 `DROP TABLE` 이 lock timeout 으로 실패합니다.

## JIRA -> Engine PR

| 항목 | PR 상태 | 판정 |
|---|---|---|
| 끝난 테이블의 DDL 과 SELECT 가 기다리지 않음 | `ALTER`, `DROP` 바로 성공 (기본, `NO HISTOGRAM`, 목록) | 충족 |
| 도중에 지운 행을 vacuum 이 치움 | 문장이 도는 중에 지운 50,000행이 8초 뒤 develop 50,000행(5번 모두), PR 1,748~6,088행 | 충족 |
| 자동 커밋이 아니면 ROLLBACK 이 되돌림 | csql, JDBC 모두 되돌림 | 충족 |

`design.md` 는 없습니다. 연관 이슈 중 같은 결함을 적은 것은 없습니다.

## develop 대비 달라지는 것

| 형태 | develop | head | 문제 해결에 필요한가 |
|---|---|---|---|
| 도는 중에 취소 | 멈춤 | 일부가 사라짐 | **필요 없음 (Finding 1)** |
| `ON ALL CLASSES` 도중에 들어온 행, 복제본 통계 | 들어감 | 빠짐 | **필요 없음 (Finding 2)** |
| 도중 실패 뒤 끝난 테이블의 히스토그램 | 되돌아감 | 남음 | 필요, PR 에 적힘 |
| 목록 문장 중 뒤 테이블 `DROP` | DROP 이 lock timeout | DROP 성공, 문장은 `Accessing deleted object` | 필요, PR 에 적힘 |
| 목록 문장 중 뒤 테이블 `RENAME`, `ALTER` | lock timeout | 둘 다 성공 | 필요 |
| 순서가 반대인 목록을 세 세션이 함께 실행 | 96건 중 50건 교착 | 618건 모두 성공 | 필요, 좋아짐 |
| `cubrid tranlist` 의 문장과 시간 | 보임 | 첫 커밋 뒤 사라짐 | 필요 없음. beyondykk9 가 이미 적음 |
| 문장 시간 | 빈 테이블 1,000개 1.5초, `NO HISTOGRAM` 0.5초 | 10.8초, 6.2초 | 커밋은 필요, 테이블마다 할 필요는 없음 (Finding 3) |

두 빌드가 같은 것: autocommit off, savepoint, `;autocommit off` 뒤 실행, 한 줄에 두 문장, 커밋 트리거, REPEATABLE READ, holdable 커서, prepared 를 autocommit on 과 off 로 번갈아 실행, `ON ALL CLASSES` 세 세션 동시 실행(오류 0건). `optimizedb` 는 새 인자로 NULL 을 넘겨 전처럼 한 번 커밋합니다.

## TC PRs

| 시나리오 | 근거 | 판정 |
|---|---|---|
| ALL CLASSES, 목록: 히스토그램이 보이고 ALTER 성공 | `cbrd_29401` 1, 2 | 통과 |
| 클라이언트가 죽어도 남음 | 3 | 통과 |
| 자동 커밋이 아니면 되돌아감 | 4 | 통과 |
| `KILL QUERY` | TC 에 없음 | Finding 4 |

debug 빌드에서 `just ctp shell` 로 돌린 결과입니다(`cbrd_29345` 는 PR #9557 의 TC).

| 빌드 | `cbrd_29401` | `cbrd_28653` | `cbrd_28234` | `cbrd_29345` |
|---|---|---|---|---|
| develop `6a31cab` | OK 5, NOK 5 | OK 5 | OK 7 | OK 3, NOK 4 |
| PR 머지 `2ce6714465` | OK 10 | OK 5 | OK 7 | OK 3, NOK 4 |
| #9517 + #9557 `91d37f8a2c` | OK 8, NOK 2 (Finding 5) | OK 5 | OK 7 | OK 7 |

## TLA+ Verification

```
TLA+ 검증: 실패 — 모델은 게시 뒤 삭제(P75)
- 속성: C1 끝난 테이블의 락, C2 MVCCID, C3 자동 커밋이 아니면 원자적, C4 커밋한 히스토그램에 복제 로그가 있음, C5 DROP 뒤에 그 테이블을 적은 로그가 없음, C6 행 로그 없음, C7 앞 문장, C8 트리거 1회 커밋: safety, TLC 통과, IndInv 귀납성 Apalache
         C9 문장 안의 커밋이 취소를 지우지 않음: TLC 실패 (출처: develop 의 동작)
- 결함: H1 = Finding 1. 계측 빌드에서 재현, 후보 수정(커밋이 표시를 남기고 진행 기록이 읽지 않음) cfg 통과
- mutant: 9개 모두 위반 검출
- 경계: 테이블 3, scale 5, 귀납 4; 취소 1번. TLAPS 요청 없음
- trace validation: 수용 7건(HA 두 노드 4건, 취소 3건), 거부 3건
- 반례: H1 하나, 재현됨
RESULT: FAILED (1)
```

코드 mutant: 로그를 문장 끝에만 쓰면 도중 실패 뒤 복제본에 히스토그램이 없고, DROP 뒤에 `Unknown class "dba.t_first"` 로 적용이 실패합니다. PR 의 로그 위치가 필요하다는 것이 확인됩니다.

## Runtime Verification

- CI debug 한 쌍: develop `6a31cab` 와 PR 머지 `2ce6714465`(run 51698184363). DDL, 트랜잭션 모드, 동시 실행, JDBC, `KILL QUERY`, HA 두 노드.
- 계측 optdebug 빌드 `533f8f4515`: 취소 25번, HA 두 노드와 코드 mutant 2개.
- Ctrl-C 측정은 develop 에서도 일부 놓쳐(53번 중 5번, 60번 중 17번) 근거로 쓰지 않았습니다.
- vacuum: 테이블 700개, 문장의 클라이언트를 도중에 `SIGSTOP` 으로 세워 긴 문장을 흉내 냈습니다. 빌드마다 5번.
- 시간: release 한 쌍, `bench-env` node 0 CPU 4개, 번갈아 7번, load 48~112. 빈 테이블 develop 1.2~3.0초, PR 8.1~26.2초. 1행 테이블 중앙값 1.4초와 8.4초, `NO HISTOGRAM` 0.6초와 5.9초. fsync 를 끄고 비교하는 시험은 스크립트 오류로 끝내지 못했습니다.
- CI shell 실패 2건: `_06_partition_extend` 는 최근 400개 run 중 172개, `bug_bts_8907` 은 #9545, #9534, #9580 에서도 실패합니다. 이 PR 의 것이 아닙니다.
- PR #9557 과 함께: `git merge-tree` 충돌 없음. develop `6626f31b3b` 에 두 PR 을 합친 optdebug 빌드 `91d37f8a2c`. 다른 세션의 DROP, CREATE, RENAME 을 기다리는 경우 16개와 뒤 테이블 DDL, lock timeout 14개에서 오류나 틀린 통계가 없습니다(목록의 `DROP` 은 표에 적은 `Accessing deleted object`). 처리 순서만 바뀝니다: 이벤트 로그가 PR 단독은 `t_first`, `t_last`, 합치면 `t_last`, `t_first` 입니다. #9557 의 뒤 커밋 `2dbcbcab45` 는 선언 한 줄만 지웁니다.

## Existing Comments

| 작성자 | 내용 | 상태 |
|---|---|---|
| beyondykk9 (inline 5069413634) | 첫 커밋 뒤 `tranlist` 에 문장이 안 보임 | 답변 없음. 중복 게시 안 함 |
| beyondykk9 (review 6524821619) | 목록의 지워진 테이블을 OID 로만 알림 | 답변 없음. 중복 게시 안 함 |
