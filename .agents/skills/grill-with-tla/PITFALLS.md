# PITFALLS — the rules and the runs that produced them

Each `P<n>` is one rule. The **Rule** line is the exact sentence SKILL.md carries; keep the two byte-identical
(`tools/skills/check-pitfalls-drift.sh .agents/skills/grill-with-tla`). **Case** is the run or user decision that
paid for the rule.

### P1 — the grilled spec becomes path tests
- Rule: When the design is implemented, its verified spec's witness, mutant and liveness cfgs become path tests in the engine's `unit_tests/tla_paths/` in the same change (cubrid-unit-test `TLA-PATHS.md`); the spec's cfgs are written so that their paths can be followed by threads of the code.
- Applies at: SKILL.md Path tests
- Case (2026-12-10, #698): the user, "tla 만들면 unittest도 추가하게 스킬도 고쳐"; the pilot on `docs/tla/CBRD-27430-slot` showed
  that a model step one thread of the code cannot take (a releaser that starts its next request before its own
  give) makes a witness path unfollowable; such a step is excluded for path generation with an `ACTION_CONSTRAINT`.
