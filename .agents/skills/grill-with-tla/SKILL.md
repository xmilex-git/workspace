---
name: grill-with-tla
description: A relentless interview to sharpen a CUBRID design, in which every decision is written into a TLA+ model that TLC and Apalache check one time at the end (TLAPS proves it only on an explicit request), the glossary and ADRs are written as we go, and the CBRD issue is re-drafted from the verified spec. For a design that touches concurrency (ADR 0082; other designs go to grill-with-docs). Use when the user wants a CUBRID design, ticket or fix direction grilled against a TLA+ model ("TLA+로 grill", "설계를 TLA로 따져보자", "grill-with-tla").
---

Call the Skill tool for "grilling", "domain-modeling" and "cubrid-tla". Run them as one loop over one spec directory, `docs/tla/<CBRD-key or slug>/`. `(P<n>)` points to the run in `PITFALLS.md`.

## The loop

- **The model holds the decisions.** Write a settled decision into the spec in the same round: an action, a guard, a claim row in MAP.md. An open decision is a constant or a nondeterministic choice, so TLC explores each option.
- **No checker runs between the rounds** (`cubrid-engine-dev`, ADR 0111). Before each round, walk each option through the model by hand: name the step order that would violate a locked claim, and strike the option when you find one. Write what you assume into MAP.md with its check (the cfg). Say in the round that TLC did not run.
- **The end runs the checker.** When no question is open, run `tools/tla/tla-check --final` one time and correct errors of the model without a question. When the correct variant fails, one more round asks for the decision that the trace shows. Give the trace in Korean as numbered steps with `file:function` or SQL.
- **Claims belong to the user.** Ask before you add, drop or weaken a claim, or add a fairness or environment assumption (cubrid-tla P7). Never change one to get a pass.
- **Terms** of actions and variables are those of GLOSSARY.md. Write a term that the model makes precise into GLOSSARY.md at once.
- **An ADR** cites the spec directory, the claim that it settles, and the `RESULT: OK` run.
- **When the options differ in performance** (counters, atomics, shared state on a hot path), read the design against `cpp-perf-rules` before the first round. Each row of the options names the rule IDs that it keeps or violates, with a number (address, `perf c2c`, microbenchmark). Argue the recommendation from those rules. (P2)

## The end

The session is complete when all of these hold:

- no question of the grilling is open, and the user confirms the shared understanding,
- `tools/tla/tla-check --final docs/tla/<key>/` prints `RESULT: OK` (`--prove` only when the user asked for a proof, cubrid-tla P48),
- MAP.md has no blank row.

**The issue.** When the directory is a CBRD key, write the issue again with "cubrid-jira-issue-write", from MAP.md and not from the old body.

- The claims (C<n>) become the expected behavior, the settled decisions the direction of the fix, and the counterexample of each code mutant the defect, as SQL or numbered steps.
- `design.md` cites the spec directory and its `RESULT: OK` run.
- Every claim and every settled decision is in the draft. It stays a draft under the rule of that skill.

**The implementation** must refine this spec (cubrid-tla step 9). Its checks are CTP testcases (`cubrid-tc-author`). Only the CAS fold program also gets `unit_tests/fold/` items (cubrid-unit-test P9). The spec stays in `docs/tla/<key>/` and becomes no engine test. (P1)
