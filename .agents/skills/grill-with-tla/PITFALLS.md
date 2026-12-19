# PITFALLS — the rules and the runs that produced them

Each `P<n>` is one rule. The **Rule** line is the exact sentence SKILL.md carries; keep the two byte-identical
(`tools/skills/check-pitfalls-drift.sh .agents/skills/grill-with-tla`). **Case** is the run or user decision that
paid for the rule.

### P1 — the grilled design ends with TCs; its spec becomes no engine test
- Rule: When the design is implemented, its checks are CTP testcases (`cubrid-tc-author`), plus `unit_tests/fold/` items in the same change in a large program that already carries its own unit-test suite (the CAS fold map #618; never shell scripts under `tools/fold-v2/harness/`, #739); the verified spec stays in `docs/tla/<key>/` as the design's evidence and becomes no engine test (TLA+ path tests retired 2026-12-20, cubrid-unit-test P9).
- Applies at: SKILL.md Tests
- Case (2026-12-10, #698): the user, "tla 만들면 unittest도 추가하게 스킬도 고쳐"; the pilot on `docs/tla/CBRD-27430-slot` showed
  that a model step one thread of the code cannot take (a releaser that starts its next request before its own
  give) makes a witness path unfollowable; such a step is excluded for path generation with an `ACTION_CONSTRAINT`.
- Case (2026-12-10, CBRD-28805): a CBRD improvement grilled with TLA+ was about to carry the path-test framework and 14 path items into its public PR; the user: "그 cas fold 같이 큰 일이 아니면 tla - unittest 만들지마. 그냥 tc 만들고 끝내. 적어둬."
- Case (2026-12-20, PR 7837): the fold PR carried `unit_tests/tla_paths` at 1,354 files and +1,531,585 lines; the user: "PR 7837 << 이거 왜 tla path 까지 테스트로 올라가있냐? 무슨 200만줄을 추가해? 다지워. 필요한 테스트만 남겨". Path tests were retired, and with them the cfgs written for code-followable paths (cubrid-unit-test P9).

### P2 — a performance design is read against cpp-perf-rules before round 1
- Rule: A design whose options differ in engine performance (counters, atomics, shared state on a hot path, a cost the owner names) is read against the `cpp-perf-rules` skill before its first round: each option's row in the round's table carries the rule IDs it keeps or violates, with the address, `perf c2c` or microbenchmark number behind each, and the recommendation is argued from those rules.
- Applies at: SKILL.md Performance designs
- Case (2026-12-17, CBRD-29037): round 1 of "keep both counters, no global write per read" compared fold, pull and
  per-read atomics by TLC and cycle counts but cited no rule; the owner, "cpp perf rules도 안 봤니??". Read
  afterwards, GLOB-09/A27 (shard + sum on read) was the owner's own (h), COH-04/PAR-01 named develop's per-read
  `ATOMIC_INC_64`, and GLOB-01/GLOB-02 with an `nm` address and a `perf c2c` run (0 HITM on `pstat_Global`)
  answered "does the watch check miss" before any microbenchmark.
