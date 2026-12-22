# PR #6037 게시용 코멘트

## CUBRID/cubrid-testcases-private-ex#6037

리뷰 이벤트: Comment, head `2618713e71250cb3656bb79ad2946d8c38abbe02`

- 게시함: review 6452700523 (COMMENTED), inline 5011400795, 5011400808

**inline, shell/AGENTS.md:46 (1)**

예는 충돌을 풀어 push한 뒤 바로 `Check TC PRs`를 다시 돌립니다. 그런데 `tc-merge-gate.yml`이 막을 때 다는 코멘트는 그 사이에 "Run `/run <suite>` again, so the fixed TC is tested."를 둡니다.
`Check TC PRs`는 충돌이 남았는지만 보고, `tc/pr-<N>`에 push해도 엔진 PR의 head는 그대로라 전에 받은 CI 통과도 그대로 남습니다. 그래서 예대로 하면 손으로 푼 TC가 한 번도 돌지 않은 채 봇이 develop에 머지합니다.
예의 `git push origin tc/pr-1234`와 `Check TC PRs` 사이에 엔진 PR에서 `/run shell`을 돌리는 단계를 넣는 것은 어떨까요? sql 룰북(CUBRID/cubrid-testcases#5279)의 같은 문장도 함께 고치면 좋겠습니다.

**inline, shell/AGENTS.md:46 (2)**

뒤처지기만 한 브랜치는 merge하지 않아도 된다는 데는 동의합니다. 다만 `tc/pr-<N>`을 만든 뒤에 develop에 들어온 TC를 이 엔진 PR 때문에 고쳐야 할 때는, 충돌이 없어도 merge가 필요하지 않나요?
CUBRID/cubrid#8782가 그랬습니다. `tc/pr-8782`는 2026-11-26에 생겼고 `cbrd_28430`은 다음 날 develop에 들어왔는데, 엔진 변경 때문에 이 TC를 고쳐야 했습니다. 브랜치에 파일이 없어서 develop을 merge(`f63ccb9432`)한 뒤에 고쳤습니다(`50e23b0d1`).
지금 CI라면 이 경우는 충돌이 아니라 그 TC의 NOK로 나옵니다. "or when the engine PR needs a change of a TC that reached the base branch after `tc/pr-<N>` was made"를 조건에 더하는 것은 어떨까요?

**review body**

봇 흐름을 적은 문장을 엔진 repo develop `b702ce407`의 `tc-branch-sync.yml`, `tc-merge-gate.yml`, `tc-pin.yml`, `tc-branch-finalize.yml`, `gha-ci.yml`과 대조했고, :46의 두 곳 말고는 모두 맞았습니다. sjkimxxx님이 CUBRID/cubrid-testcases-private-ex#5842에서 짚은 두 가지(merge 커밋, 이동 커밋의 낱말)도 :48에 들어갔습니다.
:20의 "a reopen of the engine PR brings both back"도 실제로 그렇습니다. CUBRID/cubrid#9072를 다시 열었을 때 봇이 변경이 있던 CUBRID/cubrid-testcases-private-ex#5613과 그 브랜치를 되살렸습니다. 그런데 :40이 링크한 `docs/pull-requests.md`에는 엔진 PR을 닫으면 "the changes on it are lost"라고 적혀 있어 두 문서가 다르게 읽힙니다. 엔진 쪽 문서도 맞추는 것은 어떨까요?
