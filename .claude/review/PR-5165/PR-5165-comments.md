# PR #5165 post-ready comments (2026-12-17 게시 완료: 리뷰 6385438971 APPROVED)

## CUBRID/cubrid-testcases#5165

- event: APPROVE
- commit_id: 7b283601c9ef3e31f39fcaa8687fad67649da7ce

### top-level body

`7b283601c9` 를 develop c05ce4ca03 의 optdebug, release 빌드에서 `sql` 로, optdebug 빌드에서 `sql_by_cci` 로 `_13_issues/_23_1h` 를 돌려 보았고 `cbrd_24843_1` 을 포함해 29건 모두 통과했습니다. c05ce4ca03 에는 FK 조인 제거 쪽을 바꾼 CBRD-28661 도 들어 있습니다.
develop 답지와 비교하면 12개 결과 블록의 행 54개는 그대로이고 블록마다 b 오름차순으로만 바뀌었습니다. 플랜과 trace 도 `SORT (order by)`, `ORDERBY` 줄과 그 아래 들여쓰기 말고는 같고, t_parent 가 빠지는 것은 여전히 Case 4 뿐입니다.
FK 조인 제거를 하는 `qo_reduce_joined_tbls_ref_by_fk` 는 FROM 과 WHERE 만 보고 ORDER BY 는 읽지 않아서, `c.b` 정렬이 이 TC 가 확인하는 판단에 끼어들지 않습니다.
