# PR #9482 코드 리뷰 보고서 (3차, 증분)

**PR:** [CUBRID/cubrid#9482](https://github.com/CUBRID/cubrid/pull/9482)
**제목:** [CBRD-29335] Reuse the unpacked partition expression of a partitioned table
**작성자:** soheejung-cs
**HEAD SHA:** `1adb818718` (2차 승인은 `412505acbe`)
**JIRA:** CBRD-29335
**TC PR:** CUBRID/cubrid-testcases-private-ex#6147 (`e0c0c4597a`) / CUBRID/cubrid-testcases#5386 (빈 draft)
**리뷰 일시:** 2026-12-24
**리뷰 결정:** 엔진 PR Approve (6496012117) / #6147 Approve (6496012334)

> **TL;DR** (Non-blocking): 문장이 부른 저장 함수가 트랜잭션을 abort 하면 식을 돌려놓지 않고 해제한다. hornetmj 의 재현과, 작성자가 코드로만 확인한 다시 잠그는 경우가 모두 실행에서 맞다. 남은 지적은 없다.

## Summary

- **`1adb818718`**: 꺼낼 때 트랜잭션 번호를 적어 두고, 번호가 같고 잠금도 있을 때만 캐시 항목에 돌려놓는다
- **TC**: 객체 경로 식과 `read_only=yes` 서버의 abort 질의를 더했다
- **주요 이슈**: 없음

---

## Findings

없음

## 문제 판정

**실제 문제** (비용). 1차 리뷰와 같다.

## JIRA -> Engine PR

| 항목 | PR 상태 | 판정 |
|---|---|---|
| 1행 SELECT 비용이 준다 | 새 확인은 release 에서 문장당 명령어 약 270개(75,916 -> 76,181, 5회 중앙값)를 더한다. PR 이 아끼는 양은 약 4,700개 | 충족 |
| 분할 정의를 바꾼 뒤 새 식을 쓴다 | 41개 문장 사이에 파티션 DDL 을 넣어도 틀린 결과 없음 | 충족 |

## develop 대비 달라지는 것

| 형태 | develop | head | 문제 해결에 필요한가 |
|---|---|---|---|
| 함수가 abort 하고 오류를 낸다 | 문장 오류, 서버 정상 | 같음 | - |
| 함수가 오류를 잡고 계속한다 | 질의가 끝까지 간다 | 같음 | - |
| 함수가 오류를 잡고 같은 테이블을 다시 읽는다, 그 사이 다른 세션이 분할을 바꾼다 | 질의가 끝까지 간다 | 같음 | - |

## TC PRs

| 시나리오 | 근거 | 판정 |
|---|---|---|
| 준비문 4회 (ODKU, MERGE, 객체 경로) | #6147: head debug, release OK | 통과 |
| `read_only=yes` 에서 함수가 abort | head debug, release OK. `412505acb` debug 는 코어를 남긴다 | 통과 |

## TLA+ Verification

```
TLA+ 검증: 통과 - .claude/review/PR-9482/tla/pred-slots
- 바뀐 것: 콜백의 abort(S_abort), 다시 잠그기(S_relock), 돌려놓기 전 확인(S_ret)을 넣었다. 2차 모델은 잠금이 문장 끝까지 남는다고 두었다.
- 속성: C1 한 번에 한 곳만 사용, C2 해제된 항목에 닿지 않음, C3 새 정의 사용, C4 앞 문장의 값이 없음, C5 누수 없음, C6 혼자 도는 문장은 다시 풀지 않음, C7 보관 개수가 실제와 같음
- mutant: 13개 모두 위반 검출. 확인이 없으면(412505acb) C2 가 깨지고, 잠금만 확인해도(hornetmj 제안) C2 가 깨진다
- 없어도 되는 조건: 번호만 확인해도 모든 속성이 성립한다(trid-only). 잠금 확인은 방어용이다
- 경계: 문맥 3, DDL 1, 문맥마다 abort 1; scale DDL 2; 귀납성(Apalache)은 DDL, abort, 상한 횟수 제한 없음
- trace validation: 수용 3건(53, 77, 260 사건), 거부 4건. TLAPS 요청 없음
RESULT: OK
```

## Runtime Verification

- 빌드: gha-ci tarball. head `1f29cc3178`(`1adb81871` 을 develop 에 머지), 이전 head `c82a0b588f`(`412505acb`), base `6249fbd06d`. testcase ref `tc/pr-9482` `e0c0c4597a`.
- `read_only=yes` debug 서버, `select /*+ ORDERED USE_NL(p) NO_PARALLEL_QUERY */ a.k, 함수 (p.x) from a, p where p.k = a.k`:

| 함수 | base | `412505acb` | head |
|---|---|---|---|
| 오류를 그대로 낸다 | 문장 오류 | 서버 종료 | 문장 오류 |
| 오류를 잡는다 | 3행 | 서버 종료 | 3행 |
| 오류를 잡고, 다른 세션의 DDL 뒤 `p` 를 다시 읽는다 | 정상 | assert 는 지나가고 해제된 항목의 자리에 식을 넣는다(uprobe) | 식을 해제한다. DDL 뒤 보관 개수 0 |

- 콜백이 교착 희생자일 때: abort 는 문장이 식을 돌려놓은 뒤에 일어난다(`Held`, `Put`, `Abort` 순서).
- 병렬 작업자: `PARALLEL_ENABLE` 함수는 서버를 부르는 문장을 담을 수 없어 이 abort 가 없다. SA 모드: 같은 질의 정상.
- 부분 롤백: 번호와 잠금이 남고, 트랜잭션이 고친 클래스는 캐시에서 읽지 않는다. 함수 안의 `alter table p` 는 "Cannot perform DDL inside a query" 로 거부된다.
- 메모리: `use_system_malloc=yes MALLOC_CHECK_=3 MALLOC_PERTURB_=165` 로 head debug 에서 abort 질의와 다시 잠그는 질의를 돌렸고 서버가 살아 있다.
- 41개 준비문 4회: head debug 에서 멈춤 0. 2차와 다른 줄은 `max(k)` 부질의 둘이며, NULL 이 4 로 맞아졌다. 이 PR 의 새 커밋은 돌려놓는 자리만 고치므로, 함께 머지된 develop 커밋(CBRD-29073 으로 추정, 따로 확인하지 않음)의 효과로 본다.
- 돌리지 못한 것: HA 대기 노드에서 `applylogdb` 의 DDL. 대신 `--write-on-standby` 세션의 DDL 로 같은 순서를 만들었다.

## Existing Comments

- hornetmj 의 discussion_r5045362320: 해결. 제안한 잠금 확인에 트랜잭션 번호를 더한 것이 필요하다.
