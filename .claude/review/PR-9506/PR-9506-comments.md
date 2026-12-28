## CUBRID/cubrid#9506 (event: COMMENT)

### body
8만 행에서 질의 84개를 debug 빌드로 돌려 직렬 실행과 비교했습니다. 정렬된 뷰를 바로 읽는 ROWNUM 과 LIMIT 은 아래 두 번째 형태만 빼고 모두 직렬과 같습니다. 새로 찾은 막을 문제는 없습니다.

최상위 SELECT 의 행 순서는 shparkcubrid 님 요청과 같은 결과를 봤습니다. UNION ALL 뷰와 DISTINCT 파생 테이블에서 이 PR 은 3곳, develop(60f8fbe)은 0곳이 뒤바뀝니다. 힌트 없는 페이징(`select … from (select rownum rn, … where rownum <= 60000) y where rn > 100`)은 바깥 블록이 병합되어 이 PR 에서도 0곳입니다. 이 건의 방향이 정해지면 다시 보겠습니다.

Remarks 의 "순서를 보장하지 않는 형태"에 두 가지를 더 적는 것은 어떨까요?
- 자체 ORDER BY 가 없는 `GROUP_CONCAT`, `JSON_ARRAYAGG` 와 `over ()` 의 `first_value`, `last_value`, `lag`: `select group_concat(x.a) from (select distinct a, id, b from px_ord order by a, id) x` 가 develop 에서는 매번 `1,3,5,…` 로 시작하고, 이 PR 에서는 `6367,…` 이나 `12446,…` 로도 시작합니다.
- 뷰를 바로 읽더라도 `row_number() over (partition by c)` 처럼 키가 있는 분석 함수와 함께 쓴 ROWNUM: 실행마다 다릅니다. develop 에서도 그렇습니다.

greptile 이 적은 `GROUP BY k ORDER BY k` + `over ()` 는 5회 모두 정렬되어 나왔습니다. `mq_rewrite_aggregate_as_derived ()` 가 GROUP BY 를 안쪽 블록으로 내리고, ORDER BY 는 분석 함수 뒤에 따로 정렬합니다.

## CUBRID/cubrid-testcases#5418 (event: COMMENT)

### body
`cbrd_28710` 을 debug 빌드에서 돌렸습니다. 이 PR 의 엔진에서는 답안과 모두 같고, develop(60f8fbe)에서는 6줄이 다릅니다. Case 5 의 값과 Case 5, 13, 26 의 trace 이고, 본문 설명과 같습니다.

최상위 SELECT 가 정렬된 뷰를 그대로 돌려주는 형태는 케이스에 없습니다. CUBRID/cubrid#9506 에서 그 순서를 지키기로 하면, 그 list scan 이 직렬인지 보는 trace 를 하나 넣는 것은 어떨까요? `INSERT … SELECT` 도 함께 직렬이 되면 Case 13 의 trace 도 바뀝니다.
