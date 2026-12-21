# PR #9333 코드 리뷰 보고서

**PR:** [CUBRID/cubrid#9333](https://github.com/CUBRID/cubrid/pull/9333)
**제목:** [CBRD-29150] Leave NULL elements out of the common type of an IN list
**작성자:** soheejung-cs
**HEAD SHA:** `557e26c03b` (develop merge-base `b474721aa0`)
**JIRA:** CBRD-29150 (Correct Error, Open, 담당 soheejung) / 연관: 없음
**TC PR:** CUBRID/cubrid-testcases#5200 (`tc/pr-9333` `2cfacfec8`, 빈 draft) / CUBRID/cubrid-testcases-private-ex#5945 (`6fe560cc7`, 빈 draft)
**리뷰 일시:** 2026-12-21
**리뷰 결정:** 엔진 PR Comment (게시: review 6435958865 @ 557e26c03b; TC 가 올라오면 Approve) / TC PR 둘 다 변경 없음, 리뷰 없음

> **TL;DR** (Non-blocking): 엔진 변경은 맞습니다. JIRA 재현과 우리 JIRA 댓글(4781844)의 표 7행이 head optdebug 에서 SA·CS 모두 기대값으로 나오고, 제안한 조건은 IN 경로에만 좁혀 들어갔습니다. 다만 기존 TC `cbrd_28283` 의 플랜 출력이 바뀌어 답안 갱신이 `tc/pr-9333` 에 필요하고, TC 는 아직 비어 있습니다.

## Summary

- **변경 요약**: IN 목록의 공통 형 계산에서 NULL 원소를 빼고(72393bfb9), 원소에서 만든 숫자 형으로 목록을 캐스트할 때 호스트 변수·호스트 변수 식·NULL 은 캐스트하지 않음(557e26c03, `from_members`)
- **주요 이슈**: 기존 TC `_13_issues/_26_2h/cbrd_28283` Case 17 이 head 에서 NOK(플랜 출력의 OR 항 순서만 다름)
- **확인 필요 사항**: 본문의 "밖에서 보이는 동작 변화 없음"에 빠진 세 가지, `from_members` 를 `true` 로 넘기는 함수 이름

---

## Findings

### Non-blocking (should consider)
- TC `sql/_13_issues/_26_2h/answers/cbrd_28283.answer:607,609` — Case 17 `cb in (1, null, 9)` 의 key range 를 develop 은 `(cb= ?:? ) or (cb= ?:? ) or (cb=null)` 로, head 는 쓴 순서대로 `(cb= ?:? ) or (cb=null) or (cb= ?:? )` 로 찍음. MIN/MAX 결과(1, 9)는 같음. 답안을 갱신하지 않으면 CI `test_sql`·`test_sql_by_cci` 에서 NOK (이 케이스는 `.answer_cci` 없음). 작성자의 435개 비교는 `csql -S` 라서 SHOW TRACE 가 NULL 이 되어 이 차이를 보지 못함.
- PR 본문 "밖에서 보이는 동작 변화: 위 결함이 고쳐지는 것 말고는 없습니다" — 세 가지가 더 바뀜. (1) 위 플랜 출력 순서. (2) ENUM 원소 + INT 열 `i IN (e, ?)` 에 3.4 바인드: develop 은 바인드를 INT 로 캐스트해 1, 2, 3 / head 는 1, 2 (`i = ?` 0행, `i IN (1, ?)` 1 과 같아짐). 정밀도가 아니라 INT 캐스트의 반올림이라 본문의 "정밀도·스케일" 설명 밖. (3) `c0 IN (e, ?)` 에 `'abc'`: 오류 문구가 `Cannot coerce host var to type numeric` -> `... type double` (`c0 IN (1, ?)` 와 같은 문구).
- PR 본문 Implementation 둘째 항목과 JIRA 댓글이 `from_members` 를 `true` 로 넘기는 곳을 `pt_coerce_expression_argument ()` 의 IN 경로라고 적음. 코드는 `pt_coerce_range_expr_arguments ()` (`type_checking.c:5991`) 에서 `true`, `pt_coerce_expression_argument ()` (`type_checking.c:5331`) 에서 `false`.

## 문제 판정

**실제 문제.** develop merge-base `b474721aa0` CI 빌드(gha run 50167883897)에서 JIRA 재현 `c0 IN (NULL, ?)` (NUMERIC(19,10) 3열 PK, 바인드 1.5): optdebug SA `btree.c:6091` assert, release `Query execution failure` (-28449). 리터럴 판 `IN (NULL, 1.5)` 는 `'a'`. 분할 테이블 `c0 IN (NULL, c0 + ?)` 는 optdebug SA 에서 `query_executor.c:17824` assert. 다른 엔진 비교는 실제 문제라 생략.

## JIRA -> Engine PR

기준: Expected Result 가 재현 조건에서 성립하고, design.md 변경과 미정 항목이 처리되어야 한다(JIRA 첨부 없음).

| 항목 | PR 상태 | 판정 |
|---|---|---|
| Acceptance: 재현이 debug SA·서버에서 assert 없이, release 와 함께 리터럴 판과 같은 행 | head optdebug SA·CS `'a'`. release 는 작성자 표(557e26c03 SA release) 재사용 | 충족 |
| JIRA 댓글 4781844 표 7행(NULL 섞인 목록 5행, ENUM 2행) | head optdebug SA·CS 7행 모두 기대값 | 충족 |
| 제안 조건(실행 때 형이 정해지는 원소·NULL 은 숫자 캐스트에서 건너뜀) | `from_members` 로 IN 경로에만 적용. 다른 두 호출은 `false` | 충족 |
| DoD: TC 등록 | TC PR 둘 다 빈 draft | 미충족 |

연관 이슈 없음. 판정: 엔진 PR 은 충족, TC 는 아래 표.

## develop 대비 달라지는 것

| 형태 | develop | head | 문제 해결에 필요한가 |
|---|---|---|---|
| `c0 IN (NULL, ?)` 3열 PK (JIRA 재현) | debug assert / release -28449 | `'a'` | 예 (이슈) |
| `c0 IN (NULL, 1, ?)`·`(NULL, 1, c0 + ?)`·`i IN (NULL, i + ?)`·`= ANY {NULL, i + ?}` | 틀린 행 | 기대값 | 예 (같은 결함) |
| 분할 테이블 `c0 IN (NULL, c0 + ?)` | debug assert | 2행 | 예 |
| `c0 IN (e, ?)` 27.5 / `'27.5'`, `c0 IN (e, c0 + ?)` | 1 / 1 / 1, 3 | 1, 27.5 / 1, 27.5 / 1, 3, 27.5 | 예 (ENUM 원소, 제안 조건) |
| `i IN (e, ?)` 3.4 | 1, 2, 3 | 1, 2 | 예 (같은 캐스트의 INT 반올림) |
| `c0 IN (e, ?)` `'abc'` | 오류 `... type numeric` | 오류 `... type double` | 아니오, 비용 없음 (Finding 2) |
| `cb in (1, null, 9)` 플랜 출력 | NULL 항이 끝 | 쓴 순서 | 아니오, 비용 없음 (Finding 1) |
| 나머지 탐색 33건 (NULL 없는 `IN (?, 1.5)`·`IN ('1', ?)` 다중 열 PK, 문자열 바인드 등) | - | 같음 | - |

## TC PRs

기준: 시나리오는 PR 검증표 행과 JIRA test.md(없음). TC PR 본문이나 변경 파일에 나와야 통과.

| 시나리오 | 근거 | 판정 |
|---|---|---|
| NUMERIC 다중 열 키 `IN (NULL, ?)` (Case 1~8 예정) | 본문의 `cbrd_29150.sql` 계획만, 브랜치에 없음 | 미충족 |
| BIT 키, `= ANY {NULL, ?}`, NULL·리터럴·호스트 변수 혼합 | 같음 | 미충족 |
| JIRA 댓글 표(ENUM 포함) | 본문: 캠페인 뒤 추가 예정 | 미충족 |
| 기존 `cbrd_28283` 답안 갱신 | 없음 | 미충족 (Finding 1) |

판정: TC 미충족. TC PR 둘 다 변경이 없어 리뷰할 파일이 없다. TC 가 비어 있다는 점은 beyondykk9 리뷰(6434984023)가 이미 적음.

## TLA+ Verification

해당 없음: diff 는 `src/parser/type_checking.c` 의 `pt_get_common_collection_type ()`, `pt_wrap_collection_with_cast_op ()` 와 그 호출 3곳, `parser.h` 원형뿐이다. 컴파일 시점의 형 결정만 바뀌고 스레드·트랜잭션이 나누는 상태는 없다.

## Runtime Verification

- 빌드: base = develop CI `b474721aa0` optdebug (libcubridsa sha256 `778c2d4e`) / release (`851da6ff`), gha run 50167883897. head = 로컬 `just build optdebug` `557e26c03b` (`/home/cubrid/optdebug/CUBRID-pr9333`, libcubridsa `9207bd5c`, libcubridcs `dc946c1c`). head release 는 빌드하지 않음.
- SA 탐색 44건(`evidence/probe-cases.txt`): base optdebug·release, head optdebug. 차이 11건 모두 위 표의 행(바뀐 결과 10건, 오류 문구 1건), 나머지 33건 같음.
- CS 탐색: head optdebug install 복사본, 포트 1700(작업 후 해제), 44건 결과가 head SA 와 같음. 서버 오류 로그는 의도한 PREPARE 실패의 -995 두 줄뿐, assert·core 없음.
- 표적 CTP: IN 목록에 호스트 변수·NULL·ENUM 을 쓰는 sql 케이스 565개, `tc/pr-9333` `2cfacfec8`, `just ctp sql` 4 shard. base optdebug 565/565 통과, head optdebug 564/565 (실패 `cbrd_28283`, diff 4줄 `evidence/ctp-head-cbrd_28283.diff`). head 실행은 install 의 campaign conf, base 는 factory conf (둘 다 pin: data_buffer_size=512M, parallelism=4). 전체 sql/medium 은 돌리지 않음.
- head 에 gha-ci 실행 없음 (P40 에 따라 판정 근거로 쓰지 않음).

## Existing Comments

| 작성자 | 내용 | 상태 |
|---|---|---|
| beyondykk9 (COMMENTED, 557e26c03b) | 코드 읽기, 막을 문제 없음, TC 올라오면 함께 보겠다 | 답 없음, 되풀이하지 않음 |
