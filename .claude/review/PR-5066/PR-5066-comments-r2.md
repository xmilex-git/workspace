# PR #5066 post-ready comments (2차, 2026-12-16 게시 완료: 리뷰 6363564964 APPROVED)

1차 게시본은 `PR-5066-comments.md`.

## CUBRID/cubrid-testcases#5066

- event: APPROVE
- commit_id: c408cebacdfe4c94cc26e189c52b60b5c5a328ca

### top-level body

반영해 주셔서 감사합니다. `c408cebacd` 를 develop 2da3f51ce3 의 optdebug, release 빌드에서 `sql` 로, optdebug 빌드에서 `sql_by_cci` 로 돌려 보았고 모두 통과했습니다.
Case 10 의 trace 는 `__pm`, `__ph` 두 파티션만 읽고, 조건 없는 Case 6 의 같은 조인은 `__pl` 까지 읽으니 프루닝이 빠지면 답지가 달라집니다. 새 `count(*)` 값도 위의 행별 결과 합(33333, 33335)과 맞습니다.
