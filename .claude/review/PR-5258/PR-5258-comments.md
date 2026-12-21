# PR #5258 post-ready review comments

## CUBRID/cubrid-testcases#5258 (head `de868dd04b31dcfa3fef1245b9192a47cb343f9b`)

Review event: APPROVE

### Top-level body

Case 14~18을 develop a06e9f5af5 optdebug(`sql`, `sql_by_cci`)와 수정 전 b394c89, 수정 4b7108f release 빌드에서 돌려 봤습니다. develop은 두 실행 모두 답지와 0줄 차이입니다. 수정 전 빌드에서는 Case 14 첫 질의가 반환하지 않고(병렬 스캔 워커가 `callback_prepare`에서 클라이언트 응답을 기다림), Case 15~18의 `f_pn` 10문장이 모두 병렬입니다. 수정 빌드에서는 HAVING, GROUPBY_NUM을 포함한 그 10문장이 모두 직렬이고 `f_pp` 10문장은 병렬이라, 본문의 "HAVING·GROUPBY_NUM을 뺀 7개"도 10개 모두로 적어도 될 것 같습니다. Case 14 앞의 준비 호출을 뺀 사본에서는 주석대로 첫 `show trace`가 `TABLE SCAN (dba.t_one)`을 찍었습니다.

본문 시나리오 표에서 Case 18을 `during_join_pred`로 추정하신 줄은 바로잡으면 좋겠습니다. 안쪽 테이블만 읽는 LEFT OUTER JOIN의 ON 조건은 안쪽 스캔의 sarg로 남아서, develop `;plan detail`에서 Case 18과 Case 3 NL 질의 모두 안쪽 iscan의 `sargs:`로 찍히고 `during:` 항은 없습니다. `during_join_pred`는 `make_mergelist_proc`와 `ptqo_to_hash_probe_proc`만 채우니, Case 18은 Case 3과 같은 `scan_ptr` 쪽 조건을 지납니다.

### Inline: `sql/_13_issues/_26_2h/cases/cbrd_27596.sql` line 241 (RIGHT)

CBRD-28426(`2c48c513d8`) 뒤로 커버링 스캔에서는 저장 함수가 든 조건이 key filter가 아니라 부질의 블록의 `if_pred`로 갑니다(`is_covered_if_term`). 그래서 답지 계획도 `key filter: k.b is not null`만 보이는데, 수정 전 b394c89와 수정 4b7108f 빌드에서는 `key filter: [dba.f_pn](k.b)>?`였습니다.

`if_pred`의 미선언 함수는 CUBRID/cubrid#8136 전에도 바깥 스캔을 직렬로 만들어서(b394c89에서 같은 부질의의 `f_pn (mod (t_big.a, 3)) > 0`은 직렬, `abs (...)`는 병렬), develop에서는 이 케이스가 CUBRID/cubrid#8136이 더한 key filter 검사를 지나지 않습니다. 지금은 저장 함수를 key filter에 둘 SQL이 없으니, 라벨과 이 주석, Coverage 줄을 계획대로(커버링 인덱스를 읽는 부질의의 WHERE, CBRD-28426 전에는 key filter) 고치고 본문의 "3586에서도 27596 검사에 닿는다"에서 Case 15를 빼는 것은 어떨까요?
