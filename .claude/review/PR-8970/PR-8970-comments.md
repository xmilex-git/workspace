# PR #8970 post-ready comments

## CUBRID/cubrid#8970 (engine)

- review event: APPROVE
- commit_id: `3c37a5287e586502b0109a58ea528b47500580e4`

### top-level

merge-base `46a1e782fb` 와 이 PR `3c37a5287e` 의 CI debug 빌드에서 이슈의 세 꼴과 긴 접힌 문자열 값을 가진 문장들을 SA, CS csql, JDBC 로 돌려 봤습니다. 결과가 달라지는 것은 갈래 셋 꼴(0행 -> -181) 하나이고, 상수 'A'/'B' 꼴, 호스트 변수 바인드, WHERE 의 자동 매개변수화 꼴은 두 빌드 결과가 같습니다. 상수만 다른 두 문장은 이 PR 에서 plan cache 에 키 두 개로 따로 올라갑니다. 숫자 값은 develop 에서도 접힌 식 텍스트를 길이와 상관없이 키에 찍으니, 문자열 값도 같은 규칙을 따르게 된 것으로 이해했습니다.

`cbrd_28019` 커버리지는 CUBRID/cubrid-testcases#4748 에 따로 남겼습니다.

### inline: `src/parser/parse_tree_cl.c` line 17899 (RIGHT)

문자열 리터럴의 `info.value.text` 는 따옴표까지 든 텍스트(`pt_print_quoted_value_text ()`)라 바이트 수보다 두 자 이상 길어서, 254~255바이트 리터럴은 develop 에서는 키에서 빠지고 이 PR 에서는 찍혀 준비됩니다. 비트열 리터럴은 `data_value.str` 이 16진 숫자 문자열이라 `r1->length` 가 자리 수이고, 253~255자리만 바뀝니다.
debug 빌드 CS 에서 `select 'yy...'`(254바이트)와 `select X'CC...'`(254자리)는 이 PR 에서만 plan cache 에 올라가고, `select X'ABAB...'`(300자리, 150바이트)는 두 빌드 모두 올라가지 않습니다. 결과 행은 두 빌드가 같습니다.
이 주석(아래 VARCHAR 갈래도 같습니다)의 "judged as before" 와 PR Remarks 의 "`X'...'` 16진 128바이트 이상 256바이트 미만" 을 이 동작에 맞춰 고치는 것은 어떨까요?

## CUBRID/cubrid-testcases#4748 (TC)

- review event: REQUEST_CHANGES
- commit_id: `247cc16e3b9306945949956f9bca8c42515faaf0`

### top-level

`cbrd_28637` 은 merge-base 빌드에서 Case 1 이 0행으로 NOK, CUBRID/cubrid#8970 빌드에서 OK 인 것을 확인했습니다. `cbrd_28019` 쪽 한 군데를 인라인으로 남겼습니다.

### inline: `sql/_13_issues/_26_2h/cases/cbrd_28019.sql` line 88 (RIGHT)

CBRD-28019 는 준비되지 않은 집합 연산이 실행 때 값으로 다시 타입 검사되며 값으로 접히던 결함이고, Case 1~5·20·31 은 접힌 CASE 텍스트가 256자를 넘어 그 경로를 탔습니다. CUBRID/cubrid#8970 이후에는 이 문장들이 준비되어 그 경로를 지나지 않습니다.
CBRD-28019 직전 develop `85d4b5876a` 에 CUBRID/cubrid#8970 diff 만 얹은 debug 빌드에서 이 파일은 Case 6 이후만 어긋나고 Case 1~5·20·31 은 답지와 같습니다. 그 빌드에서 Case 1 꼴은 JDBC 로도 0행이고 plan cache 에 올라갑니다.
열두 군데 CASE 의 둘째 갈래를 256바이트 리터럴(`when t.c0 then 'yyyy...'`)로 바꾸면 접힌 값의 데이터가 길어 계속 준비되지 않습니다. 그 파일은 같은 빌드에서 Case 1·3·5·20·31 이 `-10012` 로 어긋나고, CUBRID/cubrid#8970 head 빌드에서는 지금 답지 그대로 OK 입니다. 이렇게 바꾸고 이 주석과 헤더 설명도 맞춰 고치는 것은 어떨까요?

## CUBRID/cubrid-testcases-private-ex#5477

변경 파일이 없는 draft 라 리뷰를 남기지 않습니다.
