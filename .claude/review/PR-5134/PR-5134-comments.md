# PR-5134 post-ready comments

## CUBRID/cubrid-testcases#5134

event: APPROVE (commit_id fc63bd016925f9b3bbe0e74f4a32aaf874b18ccc), inline 없음

top-level body:

선두 컬럼 NDV 가 낮아 k = 0 의 선택도가 1/5 로 잡히는 경우를 기존 cbrd_26889.sql 과 따로 떼어 낸 TC 로 읽었습니다.
수정 전 커밋 ffdfdf7 (release) 에서는 Case 1 형태가 sscan, 수정 커밋 b9450b9 에서는 iscan 으로 나와 본문 표와 같았습니다. develop 075eb7b 의 optdebug, release, sql_by_cci 에서도 answer 와 일치했습니다.
cost_heap_fetch_per_oid 를 8 로 두면 iscan, 11 부터는 sscan 이라 Case 1 (5) 과 Case 2 (20) 모두 전환점에서 떨어져 있습니다.

NIT: sql/AGENTS.md 규칙대로 PR 본문 첫머리에 Engine PR: CUBRID/cubrid#7262 한 줄을, test-perspectives.md 규칙대로 recompile 힌트를 쓴 이유 한 줄을 넣어 두는 건 어떨까요?
