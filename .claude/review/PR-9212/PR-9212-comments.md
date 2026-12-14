# PR-9212 post-ready comments

## CUBRID/cubrid#9212 (head 58ab6799a90f5fac25529845278b67f03a18b4e6)

event: APPROVE

### top-level

정렬된 list를 순서에 기대는 블록이 읽을 때 그 scan을 직렬로 묶고, 키 없는 분석 정렬을 직렬로 돌리는 변경으로 읽었습니다. JIRA 재현 Q1~Q5를 develop(e0cedd82) debug 빌드와 이 PR debug 빌드(CS, 10만 행)에서 3번씩 돌렸는데, develop은 Q1~Q5가 모두 NOK, 이 PR은 모두 OK입니다. COUNT 아래 통과 뷰가 정렬된 뷰를 읽는 scan은 이 PR에서도 `parallel workers: 3 ... gather: buildvalue` 줄이 남습니다.

### inline src/query/parallel/px_scan/px_scan_checker.cpp:1472 (RIGHT)

정렬된 list를 순서에 기대는 블록이 읽으면 여기서 그 spec에 `ACCESS_SPEC_FLAG_NO_PARALLEL_SCAN`을 거는 것으로 이해하고 있습니다. 그런데 같은 블록이 hash join을 구동하면 아래에서 `XASL_HASH_PROBE_EXCHANGE_ELIGIBLE`이 그대로 걸리고, `hjoin_px_exchange_maybe_setup ()`은 probe stage spec의 플래그만 보기 때문에 직렬로 읽은 행을 probe 단계에서 워커에 나눠 줍니다.
```sql
insert into r (a, b) select /*+ ORDERED USE_HASH(t2) */ x.a, x.b from (select distinct a, id, b from t order by a, id) x, t2 where x.id = t2.id;
```
JIRA 재현 테이블 `t`(10만 행)와 같은 id를 가진 `t2`(10만 행)로 돌리면 이 PR debug 빌드에서 3번 모두 AUTO_INCREMENT 서명이 직렬 정답과 다르고, trace에는 `SCAN (hash_probe: #1) (parallel workers: 2, ... input: exchange queue)`가 찍힙니다. `PARALLEL(1)`이나 `USE_NL`이면 맞고, develop(e0cedd82)도 같은 질의가 틀립니다. 이 조건에서는 승격 플래그도 걸지 않을지, 별도 이슈로 넘길지 궁금합니다.

### existing threads (not re-posted)

- greptile 4909659882, 4909659900: 작성자가 각 스레드에서 답할 항목. 리뷰어 쪽 실행 결과(직접 형태 `sum(@s := @s + x.a)`는 이 PR 빌드 3/3 직렬 값과 같음, 한 번 참조한 CTE 통과 본문은 parallel 유지)는 보고서에만 둔다.

## CUBRID/cubrid-testcases#5040 (head 83cea9e9baecb1bdacca077f1d5b37fced9678b9)

event: APPROVE

### top-level

Case 1~7이 직렬 쌍둥이나 `row_number() over (order by a, id)`와 같은 서명(13333692393720)을 내고, Case 9·10 trace가 정렬된 list scan은 직렬, COUNT 아래 통과 뷰의 scan은 병렬로 남는 경계를 보여 줍니다. JIRA 재현 Q1~Q5의 형태가 모두 들어 있고, gha-ci 런 49213805873(엔진 58ab6799, `tc/pr-9212` 83cea9e9)에서 `cbrd_28710.sql`이 ok입니다.

## CUBRID/cubrid-testcases-private-ex#5790

리뷰 없음: draft, develop 대비 변경 파일 0개.
