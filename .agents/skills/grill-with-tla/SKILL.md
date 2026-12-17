---
name: grill-with-tla
description: A relentless interview to sharpen a CUBRID design, in which every decision is written into a TLA+ model that TLC and Apalache check before the next round (TLAPS proves it only on an explicit request), the glossary and ADRs are written as we go, and the CBRD issue is re-drafted from the verified spec. For a design that touches concurrency (ADR 0082; other designs go to grill-with-docs). Use when the user wants a CUBRID design, ticket or fix direction grilled against a TLA+ model ("TLA+로 grill", "설계를 TLA로 따져보자", "grill-with-tla").
---

Call the Skill tool three times, for "grilling", "domain-modeling" and "cubrid-tla". Then run them
as one loop over a single spec directory, `docs/tla/<CBRD-key or slug>/`:

- **The model is the design tree's ledger.** A settled decision is written into the spec the same
  round (an action, a guard, a claim row in MAP.md). An open decision is a constant or a
  nondeterministic choice, so TLC explores every option still on the table.
- **Facts come from TLC, not from the user.** Before each round, run `tools/tla/tla-check` (intermediate mode + cache; skips scale/Apalache until `--final`) on the
  directory. An option whose variant violates a locked claim is struck from the round with its
  counterexample cited; a recommended answer names the cfg that supports it.
- **A counterexample becomes a question.** When the correct variant fails, the next round asks the
  decision the trace exposes, shown as numbered steps mapped to code (`file:function`) or SQL, in
  Korean. Model errors are fixed silently; only real design choices reach the user.
- **Claims are the user's.** Adding, dropping or weakening a claim, and every fairness or
  environment assumption a liveness claim needs (cubrid-tla P7), is a decision put to the user,
  never a fix made to get a pass.
- **Terms.** Action and variable names use GLOSSARY.md's terms; a term the model forces to be
  precise goes into GLOSSARY.md at once (domain-modeling).
- **ADRs.** A decision that meets domain-modeling's three ADR conditions cites the spec directory,
  the claim it settles and the `RESULT: OK` run that verified it.
- **Performance designs.** A design whose options differ in engine performance (counters, atomics, shared state on a hot path, a cost the owner names) is read against the `cpp-perf-rules` skill before its first round: each option's row in the round's table carries the rule IDs it keeps or violates, with the address, `perf c2c` or microbenchmark number behind each, and the recommendation is argued from those rules. (P2)
- **Path tests.** Only in a large program that already carries its own unit-test suite (the CAS fold map #618): when the design is implemented, its verified spec's witness, mutant and liveness cfgs become path tests in the engine's `unit_tests/tla_paths/` and its behavioral/smoke checks go into `unit_tests/fold/` in the same change (cubrid-unit-test `TLA-PATHS.md`; never shell scripts under `tools/fold-v2/harness/`, #739), and the spec's cfgs are written so that their paths can be followed by threads of the code. Any other design ends with CTP testcases (`cubrid-tc-author`) and no path or unit tests. (P1)

The session is done when the grilling frontier is empty, `tools/tla/tla-check --final docs/tla/<key>/`
prints `RESULT: OK` (every claim with its mutant, scale and IndInv inductive; with `--prove` and its TLAPS
obligations all proved only when the user asked for a proof, cubrid-tla P48), MAP.md has no
blank row, and the user confirms the shared understanding. The verified spec is the abstract spec
the implementation must later refine (cubrid-tla step 9).

When the spec directory is a CBRD key, the session closes by re-drafting that issue from the verified
spec: call the Skill tool for "cubrid-jira-issue-write" and write the body from MAP.md, not from the
old body. The claims (C<n>) become the expected behavior, the settled decisions the fix direction,
and each code mutant's counterexample the defect, retold as SQL or numbered steps mapped to code.
`design.md` cites the spec directory and its `RESULT: OK` run. The draft is done when every claim
and every settled decision appears in it; it stays a draft under that skill's output rule.
