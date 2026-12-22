# PR #6037 게시용 코멘트 (r2)

## CUBRID/cubrid-testcases-private-ex#6037

리뷰 이벤트: Approve, head `ed4d6fc6ce5bcdd9b169c656fde4480a750af74b`

- 게시함: review 6453395945 (APPROVED), inline 없음

**review body**

`2618713e7`부터 `ed4d6fc6c`까지 바뀐 :40과 :46을 엔진 repo develop `b702ce407`과 대조했고, 모두 맞습니다.
:46은 충돌을 풀어 push한 뒤 `/run <suite>`, `Check TC PRs` 순서로 적혀 있어 `tc-merge-gate.yml`이 막을 때 다는 코멘트와 순서가 같습니다. 나중에 develop에 들어온 TC를 고칠 때의 merge도 조건에 들어갔습니다. 엔진 PR이 머지된 뒤에는 봇이 5분마다 다시 머지하므로, `/run`을 열린 PR로 한정한 것도 맞습니다.
:40의 양식이 없는 경우도 확인했습니다. `tc-branch-sync.yml`이 revert PR의 TC PR을 열 때는 본문에 양식을 넣지 않고, `tc-pin.yml`은 손으로 넣은 두 줄을 각각 한 줄에 따로 있을 때만 읽습니다.
:20은 그대로 두는 것이 맞습니다. 엔진 문서는 CUBRID/cubrid#9399의 diff에서 "the changes on it are lost"가 빠지고 reopen하면 되살아난다는 내용으로 바뀌는 것을 확인했습니다.
