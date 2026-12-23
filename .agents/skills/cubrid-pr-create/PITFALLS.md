# PITFALLS — the cases behind the rules

`### P<n>` holds the cases that paid for the rule marked `(P<n>)`. The rule itself is only in `SKILL.md` or a file that `SKILL.md` names.

For a new case, add one `- Case (YYYY-MM-DD):` line under its rule. For a new rule, write the rule in `SKILL.md` and its entry here in the same commit. A `Case (reason)` line gives the why of a rule.

### P1 — the JIRA title stays
- Case (2026-09-29, CBRD-27486): English replacement titles were offered for the ticket's Korean title so the PR would read in English; the user: "jira 제목 이미 있지않음?? 그거 써. 제목 왜바꿈?".
- Source: memory:keep-existing-jira-title

### P2 — codestyle before every push
- Case (2026-10-08, PR 8022): two consecutive heads (55b90f173, f017d559c) failed the `code-style` check on `: tp_value_convert (…)` continuation lines in `query_analytic.cpp` — astyle re-aligns `?:` continuations, which eyeballing the 120-column rule misses; each cost a style-only commit and a CI rerun. The user: "작업끝나면 푸쉬전에 codestyle 검사하고 넣어라 지금도 실패중이다." Host astyle 3.1 reproduced CI's diff exactly.
- Case (2026-10-20, CBRD-27583 7b): `F=$(cat list); for f in $F` did not word-split in zsh, so codestyle.sh got one bogus argument and the "two passes, no change" check was void; a later commit picked up a real indent change.
- Case (2026-12-04, CBRD-28629 PR 8938): the formatter ran on copies in a scratch dir before the last edit of `pt_is_string_argument` (a new `?:` declaration split over two lines and `||` continuations one column right); the rebased head a5b758a1a3 was force-pushed without rerunning it and `code-style` failed on `type_checking.c`; the host's indent 2.2.11 reproduced CI's 7-line diff exactly, and a style-only commit (3c2aeeb1c0, tokens identical) plus a second `/run all` followed. The formatter runs on the worktree files of the head being pushed, not on earlier copies.
- Case (2026-12-15, CBRD-28887 PR 9217): an agy session skipped this step and pushed b0b85e4ead; `code-style` failed on two `query_executor.c` continuation lines, and a style-only commit (02c7fed64c) followed. The user: "이거 cubrid 엔진에 대해서 code style 맞추는것좀 hook으로 추가해두면 안되나.." — the pre-push hook now blocks that push for Claude and agy sessions alike (its diff on b0b85e4ead is exactly the style-only commit 02c7fed64c, which it passes).
- Source: memory:run-codestyle-before-push

### P3 — C++ inside a `.c` file is wrapped for indent
- Case (2026-09-25, #352): `object_domain.c` produced 1461 indent hunks, most in develop code, from one C++ block; the user: "object_domain.c 그 어긋남 유발하는 부분 indent off - indent on 이였나 그걸로 감싸서 잘 되게 해줘". After the wrap the whole file matched indent's output.
- Source: memory:gnu-indent-cpp-in-c-wrap-indent-off
