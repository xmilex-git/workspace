# PITFALLS — the cases behind the rules

`### P<n>` holds the cases that paid for the rule marked `(P<n>)`. The rule itself is only in `SKILL.md` or a file that `SKILL.md` names.

For a new case, add one `- Case (YYYY-MM-DD):` line under its rule. For a new rule, write the rule in `SKILL.md` and its entry here in the same commit. A `Case (reason)` line gives the why of a rule.

### P1 — the grilled design ends with TCs; its spec becomes no engine test
- Case (2026-12-10, #698): the user, "tla 만들면 unittest도 추가하게 스킬도 고쳐"; the pilot on `docs/tla/CBRD-27430-slot` showed
  that a model step one thread of the code cannot take (a releaser that starts its next request before its own
  give) makes a witness path unfollowable; such a step is excluded for path generation with an `ACTION_CONSTRAINT`.
- Case (2026-12-10, CBRD-28805): a CBRD improvement grilled with TLA+ was about to carry the path-test framework and 14 path items into its public PR; the user: "그 cas fold 같이 큰 일이 아니면 tla - unittest 만들지마. 그냥 tc 만들고 끝내. 적어둬."
- Case (2026-12-20, PR 7837): the fold PR carried `unit_tests/tla_paths` at 1,354 files and +1,531,585 lines; the user: "PR 7837 << 이거 왜 tla path 까지 테스트로 올라가있냐? 무슨 200만줄을 추가해? 다지워. 필요한 테스트만 남겨". Path tests were retired, and with them the cfgs written for code-followable paths (cubrid-unit-test P9).

### P2 — a performance design is read against cpp-perf-rules before round 1
- Case (2026-12-17, CBRD-29037): round 1 of "keep both counters, no global write per read" compared fold, pull and
  per-read atomics by TLC and cycle counts but cited no rule; the owner, "cpp perf rules도 안 봤니??". Read
  afterwards, GLOB-09/A27 (shard + sum on read) was the owner's own (h), COH-04/PAR-01 named develop's per-read
  `ATOMIC_INC_64`, and GLOB-01/GLOB-02 with an `nm` address and a `perf c2c` run (0 HITM on `pstat_Global`)
  answered "does the watch check miss" before any microbenchmark.
