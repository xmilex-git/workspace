# PR #8609 게시용 리뷰 코멘트

## 1. CUBRID/cubrid#8609 (엔진)

- 이벤트: APPROVE
- commit_id: `9be024bb5f07c83ca2cfbf410cbd1fd28ff19312`

### Top-level

`tc/pr-8609`(`3eeae1c34`)의 `cbrd_28029_*` 15개와 답안을 맞춘 TC 를 포함한 244개가 이 PR 의 debug 빌드에서 모두 통과하고, develop(`2e67e1d94`) debug 빌드에서는 27개가 NOK 입니다. JIRA 에 11-19 에 달린 코멘트 3건(준비문 `not (g between ? and ?)`, `nullif (o.x, i.a)`, OR 안의 상관 스칼라 부질의)도 이 PR 에서 3, 2, 2 로 맞고 develop release 에서는 1, 0, 0 입니다.

CI(run 44454817963)의 test_shell 16개 NOK 는 표 18번 변경에서 나옵니다. 같은 서버의 다른 PR 실행 28개에서는 이 16개가 실패하지 않았고, diff 는 INSERT·REPLACE·DELETE 의 `sql hash text` 끝에 `?193="en_US";194="en_US";249="Asia/Seoul";` 가 붙으면서 바뀐 SQL_ID·sha1·캐시 항목 순서뿐입니다. 의도한 변화이니 private-ex 쪽 답안을 맞춰 주시면 좋겠습니다.

- `_06_issues/_17_1h/cbrd_20149_{filter,xasl,recompile,cache_work,cache_clones,ddl}`
- `_06_issues/_12_2h/bug_bts_{8511,8662,8377}`, `_13_2h/bug_bts_{11351,5744}`, `_16_2h/bug_bts_20303`, `_16_2h/cbrd_20510`
- `_38_fig/cbrd_24501_dblink_dml/cbrd_24501_cubrid`
- `_28_features_844/issue_10986_eventlog/_03_eventlog_tempvolume`, `_28_features_844/issue_11202_temp_volume_create`

### Inline

없음
