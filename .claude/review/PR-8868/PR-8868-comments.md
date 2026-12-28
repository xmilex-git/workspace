# PR #8868 post-ready comments

## CUBRID/cubrid#8868 (commit_id bcb153670b898425a66e42205f089f94ed426cad)

event: APPROVE
inline: 없음 (네 항목 모두 본문, JIRA 서술이라 top-level 본문에 둠)

body:

cached scan 이 떠 둔 페이지 복사본에서 청크를 만들고 행을 모으면 페이지를 놓는 흐름과, 미리 계산된 부질의 값을 leaf 상수로 읽는 부분을 확인했습니다. c18bdd3fd debug 빌드에서 test.md Q1~Q6 과 hornetmj 님이 주신 형태를 포함한 16개 질의의 결과가 merge-base 1b7415b8ff 와 같았습니다. `use_system_malloc=yes` 와 `MALLOC_CHECK_=3` 으로 병렬 스캔 질의까지 다시 돌렸을 때도 결과가 같았고 assert 나 코어는 없었습니다. develop merge 에서 `EXPR_RUNS_LINKED_QUERY` 도 `expr_block_runs_before_scans ()` 를 거치도록 합쳐져 있어, 스캔 전에 실행된 부질의는 값만 읽습니다.

본문과 JIRA 쪽은 확인 부탁드립니다.

1. merge 한 헤드에서 본문 표를 다시 재 주시면 좋겠습니다. CBRD-28426 이 들어간 develop 9bbc50d325 debug 에서는 `b > (select max (w) - 5 from s)` 집계 블록의 t 스캔이 fixed 로 열리고, trace 가 `batch: no (a filter term runs another query while the page is held)` 입니다. 그러면 bcb153670b 에서 표의 앞 세 줄은 페이지 복사본이 아니라 fixed 스캔 위의 상수 leaf 로 묶음이 되지 않나요? 지금 표의 기준은 develop 6dc6a97eb 입니다.
2. 74ef49ad0 뒤에는 복사본을 읽는 스캔도 `eb_build_filter ()` 에서 INDEX_CARDINALITY 가 든 항을 LIMIT 유무와 관계없이 거절합니다. 그래서 표 4번째 줄(`a < index_cardinality (...) + 10000000`)과 Purpose 의 INDEX_CARDINALITY 블록은 행 단위로 남습니다. 그 줄을 "그대로 행 단위로 남는 것" 쪽으로 옮기는 것은 어떨까요?
3. Remarks 의 "상관 부질의가 조건에 있는 블록도 cached scan 이라 이제 묶음으로 돕니다" 는 merge-base 와 같은 동작입니다. `a > (select min (k) from s where s.w = t.b - 990)` 조건 블록은 merge-base 1b7415b8ff debug 에서도 t 스캔이 `batch pages: 489 (row path: 0)` 였습니다. 상관 항은 스캔 필터가 아니라 블록 조건에서 평가되고, 스캔 필터 안의 상관 항은 `expr_scan_pred_kid_runs_linked_query ()` 가 거절합니다. 이 문장은 빼는 것이 어떨까요?
4. JIRA Specification Changes 의 2번째 항목(부질의 결과 목록과의 비교도 cached scan 에서 묶음으로 계산)과 INDEX_CARDINALITY 는 리뷰 대응으로 범위가 줄었으니, JIRA 본문에도 남겨 두는 것이 좋겠습니다.

## CUBRID/cubrid-testcases#4613 (commit_id 315aec8a687b20d280ed1d0f40b9ea5d1fffa7f6)

event: APPROVE
inline: 없음

body:

엔진 PR 의 develop merge 헤드 bcb153670b 와 이 브랜치 315aec8a6 을 짝지은 CI(run 46883533814)에서 `cbrd_28429`·`cbrd_27567` 이 sql, sql_by_cci 모두 통과한 것을 확인했습니다. 그런데 본문 첫 단락의 "비상관·상관 부질의, INDEX_CARDINALITY ... 가 있어 cached scan 으로 열리는 블록이 이제 페이지 복사본 위에서 page batch 로 돕니다" 는 엔진 헤드와 맞지 않습니다. 상관 부질의 블록은 merge-base 에서도 page batch 였고, INDEX_CARDINALITY 항은 74ef49ad0 뒤 행 단위로 남습니다. 결과 동일성을 지키는 케이스의 목적은 그대로이니 그 문장만 고치면 어떨까요?

## CUBRID/cubrid-testcases-private-ex#5322

리뷰 없음: 변경 없는 draft.
