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

## r2 2026-12-14: reply on 4910638489 (event unchanged, APPROVE 6327628545 stands)

reply id 4911146451 (GitHub wraps it in COMMENTED review 6328253643), head 58ab6799a9 unchanged.

이 PR 에서 막는 쪽을 권하고 싶습니다. 순서를 섞는 것은 이 PR 의 list scan 이 아니라 CBRD-28345 에서 들어간 probe exchange 이고, exchange 승격 조건이 이 PR 이 정렬된 list 를 직렬로 묶는 조건을 모르기 때문입니다.
고칠 자리는 `hjoin_px_exchange_maybe_setup ()` 보다 `process_xasl_node_recursive ()` 에서 `XASL_HASH_PROBE_EXCHANGE_ELIGIBLE` 을 거는 조건 쪽입니다. 구동 spec 의 `ACCESS_SPEC_FLAG_NO_PARALLEL_SCAN` 은 `NO_PARALLEL_SCAN` 힌트(`plan_generation.c`)와 system class(`px_scan.cpp`)에서도 걸려서, setup 에서 그 플래그를 보면 순서와 상관없는 구동 scan 의 exchange 까지 꺼집니다. 승격은 spec 이 하나인 블록에서만 서니(`spec_list->next == nullptr`) 아래 조건 하나를 더하면 됩니다.
```cpp
	    && !(block_ordered_list && arg->spec_list->type == TARGET_LIST
		 && is_ordered_list_source (arg->spec_list->s.list_node.xasl_node))
```
고친 뒤에는 위 insert 를 세 번 돌려 AUTO_INCREMENT 서명이 `PARALLEL(1)` 직렬 정답과 같은지, trace 의 `SCAN (hash_probe: #1)` 줄에서 `input: exchange queue` 가 빠지는지 보면 되고, heap 이 구동하는 같은 hash join 에는 그 줄이 남아야 합니다. 이 insert 를 #5040 에 Case 로 더해 두는 것도 어떨까요? 어느 쪽으로 할지는 판단에 맡기겠습니다.

## r3 2026-12-15: CUBRID/cubrid#9212 (head 68d67c9b2f0a2a8f115827a180eeea1cb340c8d9) -- posted APPROVE 6345002091

event: APPROVE

### top-level

ec2cc94a4, 68d67c9b2 두 커밋을 다시 읽고 이 PR debug 빌드(68d67c9b2, CS, 10만 행)에서 세 번씩 돌렸습니다. 정렬된 뷰가 구동하는 hash join INSERT, 같은 조인 위 `rownum`과 `row_number() over ()`가 모두 `row_number() over (order by a, id)`와 같은 서명(333340552025067)을 내고, INSERT trace의 `SCAN (hash_probe: #1)` 줄에는 병렬 줄이 없습니다.
같은 INSERT 끝에 `order by x.a, x.id`를 붙이면 probe 줄이 `parallel workers: 2 ... input: exchange queue`로 남고 서명도 같아서, 자기 ORDER BY로 출력을 정하는 블록에 exchange를 남기는 것도 확인했습니다. COUNT, SUM이 같은 조인을 읽으면 정렬된 list scan은 `parallel workers: 4 ... gather: buildvalue`로 병렬 그대로입니다.
두 번 참조한 CTE 본문을 직렬로 두는 판단도 공유 결과를 순서에 기대는 다른 독자가 읽을 수 있으니 맞다고 봅니다.

## r3 2026-12-15: CUBRID/cubrid-testcases#5040 (head 1b6057d05bd69d04f3595ce8665f6ad6ea9c07f2) -- posted APPROVE 6345002286

event: APPROVE

### top-level

추가된 Case 11~15를 읽었습니다. Case 11, 12는 `PARALLEL(1)` 쌍둥이, Case 13은 `NO_PARALLEL_SCAN` 쌍둥이와 같은 값을 내고, Case 14, 15 trace가 probe 줄의 exchange 부재와 `skip order by: true`를 답안에 고정합니다. gha-ci 런 49441563253(엔진 68d67c9b2, `tc/pr-9212` 1b6057d0)에서 `cbrd_28710.sql`이 ok입니다.

## CUBRID/cubrid-testcases-private-ex#5790 (r3)

리뷰 없음: draft, develop 대비 변경 파일 0개.
