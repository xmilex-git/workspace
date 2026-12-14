---
status: accepted
date: 2026-12-11
issue: CBRD-28841
---

# 다중 노드 키 조건은 마지막에 붙는 테이블의 idx-join 키가 되고, 게이트 없이 항상 켜진다

세 개 이상의 테이블을 읽는 조건이 한 테이블 X의 인덱스 key range가 될 수 있으면(GLOSSARY "다중 노드 키 조건"), 옵티마이저는 나머지 테이블이 모두 조인된 뒤 X를 붙이는 조인에서 그 조건을 X 인덱스의 key range로 쓰는 idx-join을 후보로 만든다. 예: `... FROM p LEFT JOIN c ON p.id = c.p_id LEFT JOIN u ON p.owner = u.id OR c.user_id = u.id` 는 `u.id range (p.owner = or c.user_id =)` 로 u의 기본키를 탐색한다(사용자 결정 2026-12-11, CBRD-28841 Q1~Q5).

develop에서는 값이 한 테이블에서 오면(`c.p_id = u.id OR c.user_id = u.id`) idx-join이 되지만, 두 테이블에서 오면 LEFT JOIN은 u를 바깥 행마다 전체 스캔하고, INNER JOIN은 u를 별도 partition으로 떼어 cross join 뒤에 거른다.

규칙:

1. **대상**: 인덱스 key range가 되는 조건만. 인덱스를 못 쓰는 세 테이블 조건은 develop과 같은 계획으로 둔다. OR 전용이 아니라 같은 모양(`=`, `IN`, `BETWEEN`, 산술식 값)이면 대상이다.
2. **INNER JOIN의 partition**: X를 뺀 테이블들이 이미 두 테이블 조인 조건으로 한 partition일 때만 X의 partition을 그 partition에 합치는 후보를 만든다. 예: `FROM p, c, u WHERE u.id = p.a OR u.id = c.b` 처럼 p와 c 사이에 조건이 없으면 develop 계획 그대로다. 합친 partition이 옵티마이저가 계획하는 최대 크기(64비트 27개)나 `join_info` 용량을 넘으면 합치지 않는다: 넘기면 cost 기반 최적화를 건너뛰는데 develop은 두 partition을 따로 계획했다(2026-12-11 tc-author 코드 읽기에서 찾고 실측, 27개 테이블 + u). 합칠 수 있는 질의에서는 `qo_planner_search()`가 합치지 않은 partition 구성(develop 모양)과 합친 partition 구성을 모두 계획한 뒤 `qo_plan_cmp()`로 더 싼 쪽을 한 번만 고른다(2026-12-14 결정, PR #9188 리뷰 jihyekim-0; B 방식). 옵티마이저는 partition 안에서 cross join을 만들지 않으므로, 무조건 합치면 develop이 X의 partition을 따로 계획해 cross join하던 계획이 후보에서 빠져 느려질 수 있고(예: R1 `... JOIN u ON u.id BETWEEN p.owner AND c.user_id JOIN g ON g.tagger = u.id WHERE g.id = 12`는 develop 0.05초, 무조건 합침 5.8~6.1초 → B에서 비병합 선택 0.05초; R7 `u.name = 'u77'`도 비병합 선택 0.04~0.05초), 반대로 X가 다른 테이블과 이어져 있어도 합친 쪽이 더 싼 경우(R3 `WHERE g.id = 12` 없음: develop 1.50~1.59초 → B에서 병합 선택 0.11~0.12초)에는 병합 계획을 유지한다. 합칠 후보가 없는 질의(LEFT JOIN 포함)는 기존처럼 플래너를 한 번만 돈다.
3. **방향**: 그 조건은 X가 마지막으로 붙을 때만(나머지 테이블을 모두 방문한 뒤) 조인 간선으로 쓴다. u와 c 뒤에 p를 붙이는 순서의 간선으로는 쓰지 않는다.
4. **게이트 없음**: 저장소 규칙("A new engine path is env-gated default OFF unless a ticket records a feature-specific exception")의 예외다. 계획 선택 개선이라 기본 OFF면 이슈가 고쳐지지 않고, CTP는 기본 설정으로 돌아 꺼 둔 경로를 검증하지 않는다(전례 ADR 0038, 0043, 0066). 되돌리기 수단은 PR이다.

## Considered Options

- **모든 세 테이블 이상 조건을 hyper-edge로 일반화**(PostgreSQL의 join clause처럼): 기각. 계획이 바뀌는 범위가 이 이슈 모양보다 넓다. 이 티켓의 일이 아니다.
- **LEFT JOIN만 고침**: 기각. 이슈 본문이 INNER JOIN의 cross join(예상 5억 행)도 적고 있다.
- **env 게이트 default OFF**: 기각. 위 4.

## Consequences

- 계획이 바뀌는 질의는 이 모양에 국한된다. 확인은 옵티마이저 계획을 출력하는 sql 디렉터리의 CTP answer 중 계획 줄이 달라진 항목 수로 한다.
- LEFT JOIN의 NULL 채움 결과(맞는 u가 없는 바깥 행, `p.owner`·`c.user_id`가 NULL인 행)는 develop과 같아야 한다.
