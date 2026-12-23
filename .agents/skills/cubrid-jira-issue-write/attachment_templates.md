# Fixed templates of design.md and test.md

Both files are Korean Markdown. Do not change the names or the order of the sections. Write `N/A` into a section that does not apply; do not delete it. Write only the points that a decision needs, and repeat nothing of the JIRA body. Mark what is not decided with `미정:`.

## design.md: the design for developers

The code-level detail that the body must not have: call paths, data structures, changes by function and file.

```markdown
# <TICKET_KEY> Design

## 배경
<본문 Description을 반복하지 말고, 설계 판단에 필요한 기술적 배경만 1~2문단>

## 설계 요약
<핵심 설계 결정과 그 이유를 3줄 이내로>

## 상세 설계
<모듈/함수/자료구조 수준의 변경 내용. 필요 시 하위 소제목, 코드 블록, 호출 경로 사용>

## 대안 검토
<검토했으나 채택하지 않은 대안과 기각 사유. 없으면 N/A>

## 영향 범위
<영향받는 컴포넌트, 호환성, 성능, 알려진 한계. 없으면 N/A>
```

Only `상세 설계` has no length limit.

## test.md: how QA writes the TC

It tells QA what to put into `cubrid-testcases` (sql) or `cubrid-testcases-private-ex` (shell). Do not mention our internal verification (measurement campaigns, diagnostic builds, sanitizers).

**Write the recipe with real values and real statements**: DB parameters, setup SQL, test SQL. "적당히 큰 데이터" or "관련 파라미터 조정" is not permitted. When the development had a working repro, copy it.

```markdown
# <TICKET_KEY> Test

## 검증 포인트
<이 변경이 지켜야 할 관찰 가능한 행동을 항목별로. 재발 시 TC가 잡아야 할 결함 포함>

## TC 배치
<권장 리포와 경로. csql 스크립트+answer로 판정 가능하면 cubrid-testcases(sql),
파라미터 변경·서버 제어·트레이스 판독·외부 프로그램이 필요하면 cubrid-testcases-private-ex(shell)>

## 실행 레시피

### DB 파라미터
<cubrid.conf 값 블록. 각 파라미터가 왜 필요한지 한 줄 주석. 서버 재기동 필요 여부와
SET SYSTEM PARAMETERS 대체 가능 여부 명시. 기본값으로 충분하면 N/A>

### 셋업 SQL
<테이블 생성과 데이터 적재를 복사-실행 가능한 실제 SQL로. 데이터 규모가 판정 조건이면
그 규모가 왜 필요한지(문턱 등) 한 줄>

### 실행 SQL
<판정 대상 SQL과, 비교 기준이 필요하면 기준(직렬 등) SQL을 실제 문장으로>

## 시나리오

| ID | 시나리오 | 파라미터/데이터 조건 | 판정 기준 |
| --- | --- | --- | --- |
| T1 | <무엇을 유도> | <실행 레시피의 어느 조합인지> | <관찰 가능한 판정> |

## 주의사항
<결정성 함정, 선재하는 비결정성, 버전 의존 등. 없으면 N/A>
```

- `판정 기준` is a form that a script can judge: a compared result, a trace line that is there or not, a normal end.
- Put what must not be used for the verdict (nondeterministic output) into `주의사항`.
- Only an item whose recipe cannot be settled has `미정:`. A test.md with scenarios but without setup and test SQL fails.
