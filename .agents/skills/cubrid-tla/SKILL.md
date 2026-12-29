---
name: cubrid-tla
description: "Verify a CUBRID design or code change in TLA+: model it from the code, model-check it with TLC (mutants, witnesses, scale), check its inductive invariant with Apalache, validate recorded runs of the build against it, and hunt the holes (races, lost wakeups, deadlocks, use-after-free, lost errors, crash and vacuum interleavings, unhandled input classes). TLAPS proof only when the user explicitly asks. Use when designing or changing engine logic that threads, processes or transactions share (latches, locks, MVCC/vacuum, parallel query workers, WAL/recovery, cross-thread state machines; ADR 0082), when asked to \"TLA+로 검증\", \"모델 체킹\", \"증명해줘\", \"설계 구멍 찾아\", and as the TLA+ step of cubrid-pr-review and grill-with-tla."
argument-hint: "<spec dir> | <claim or ticket to model>"
allowed-tools: Bash(tools/tla/*), Bash(just tla-*), Bash(tools/code-index/*), Bash(git *), Read, Write, Edit, Glob, Grep, Skill
---

# CUBRID TLA+ verification

This file is the full route. `(P<n>)` points to the run in `PITFALLS.md`. Read a reference file at its step:

- `MODELING.md`: patterns for CUBRID primitives, and refinement (steps 2 and 9).
- `TRAPS.md`: spec errors that TLC or Apalache reports silently or far from the cause (step 4).
- `INDUCTIVE.md`: the inductive check with Apalache (step 6).
- `TRACE.md`: instrumentation, trace validation, reproduction of a hole (steps 7 and 8).
- `PROOFS.md`: TLAPS, only on request.

## Terms

- **Verified model**: a spec directory for which `tools/tla/tla-check --final <dir>` prints `RESULT: OK`, or whose record is that run plus the module runs of P76.
- **Claim** `C<n>`: a sentence that can be false, promised by the change or design, with its source.
- **Refinement map**: each model step with its code site and the protection that makes it one step. Checking proves the model. The map and trace validation connect it to the code.
- **Mutant**: a wrong variant that the properties must reject. **Witness**: an outcome that must be reachable.
- **Vacuous**: a pass with a surviving mutant or an unexplained dead expression. It proves nothing.
- **IndInv**: the inductive invariant. A **CTI** is an IndInv state with a successor outside IndInv.
- **Hole**: a counterexample whose every step maps to code. It is a finding only after a runtime reproduction.

## Toolchain

- Install one time for each host: `just tla-install` (TLC + PlusCal 1.8.0, Apalache 0.62.4, tlapm 1.6.0-pre, pinned in `tools/tla/tools.nix`).
- `tools/tla/tla-check [--final] [--fresh] [--prove] [--only GLOB] [--workers N] [--heap SIZE] [--scale-seconds N] DIR...`
  - It translates PlusCal, runs each cfg against its `\* expect:` line, and checks that the directory is complete.
  - The default run skips `*.scale-*`, `*.apalache-*` and `*.inductive-*`. `--final` runs everything. Unchanged cfgs come from a cache; `--fresh` runs them again.
  - A scale cfg is a random simulation, also with `--final`. All scale cfgs of one directory share 5 minutes in equal parts. No run covers all their states. (P108)
  - The deadlock check is off in the simulation of a cfg with a `CONSTRAINT` or `ACTION_CONSTRAINT`. Check a deadlock claim in a cfg over all states. (P109)
  - Evidence is in `.git_ignored_dir/scratch/tla/<dir>-<stamp>/`. Read the `PASS`/`FAIL` lines and the last line.
- `tools/tla/apalache-split` checks a group of IndInv conjuncts. `tools/tla/trace2tla` makes a data module from `TLATRACE` lines.
- Run TLC, Apalache and tlapm only through these tools. Read the verdict for each cfg and each obligation, never the exit status of a tool. (P1)
- **Run TLAPS only when the user's own message asks for a proof** ("TLAPS", "증명해줘", "명확히 검증해줘"). "TLA+로 검증", a skill, a ticket or a review step is not that request. Without it, write no proof module and report TLAPS 요청 없음. (P48)
- `--only` takes a cfg name without `.cfg` (`--only 'X.mutant-*'`), one glob in a call. It ends in `RESULT: PARTIAL`. (P69)
- Write the header lines of a cfg (`\* expect:`, `\* timeout:`, `\* uncovered-ok:`) with a here-document or an editor, never with `sed`. (P93)
- Start each long run as its own background job. Do not join several with `&` and `wait` in one Bash call. (P94)
- Stop only processes that your own runner started, by the recorded pid. (P29)
- Never raise `TLA_JVM_SLOTS` and never go around `tools/tla/jvm-slot`: the memory is shared with other containers. (P104)
- Change `tla-check` by a new file and a rename. (P18) After a change of `tools/tla/` or this skill, run `just tla-selftest`.

**When it runs**: one time, in the final check of the work that the model serves (`cubrid-engine-dev`, ADR 0111). Before that, write and correct the spec, its cfgs and MAP.md, and walk the mutants by hand. Steps 5 to 8 run in the final check.

**While you correct the model in the final check**, run only the cfgs that the change touches. (P76)
- The record is the last `RESULT: OK` of the whole directory, plus a `--only '<Module>*'` run with 0 failed for each module that you edited after it. Start that run after the last edit. Name both run dirs in `## Result` of MAP.md.
- Run the whole directory again only when another module EXTENDS or INSTANCEs the edited one, or when `tools/tla/` changed.
- A comparison cfg (an option that the user did not pick) lists only the invariants of the claims, never IndInv.

## The spec directory

| Work | Directory |
|---|---|
| design or implementation | `docs/tla/<CBRD-key or slug>/`, committed with the design |
| PR review | `.claude/review/PR-<N>/tla/<slug>/`, local |
| examples of this skill | `examples/px-error-handoff` (PlusCal, faults, trace), `examples/condvar-handoff` (fairness, environment, Apalache) |

| File | Role |
|---|---|
| `<Module>.tla` | PlusCal for logic with the shape of code (one label = one step), TLA+ for logic on states |
| `<Module>.cfg` | main check, `\* expect: pass`. INVARIANTS name every safety property and `IndInv` |
| `<Module>.scale-<n>.cfg` | the same check with constants one size up, as a random simulation |
| `<Module>.mutant-<n>.cfg` | a `Mutant` value that the properties must reject; one for each claim at least |
| `<Module>.witness-<n>.cfg` | an outcome that must be reachable: invariant `Not<Outcome>`, expected violated |
| `<Module>.apalache-<n>.cfg` | the inductive check by Apalache |
| `<Module>.inductive-<n>.cfg` | the same by TLC, only when Apalache cannot type IndInv (P42) |
| `<Module>Trace.tla`, data module, `*.witness-trace-*.cfg`, `*.reject-*.cfg` | trace validation |
| `<Module>_proofs.tla` | only when the user asked for a proof |
| `MAP.md` | claims, refinement map, properties, fault table, mutants, witnesses, dead expressions, bounds, `## Result` |

The first line of each cfg is its expectation: `\* expect: pass | violation <Name> | deadlock | liveness | refinement`. Only a mutant or witness cfg can expect an error. When only the refinement mapping catches a mutant, write `\* expect: refinement`. (P10)

## Steps

### 1. Claims

Write the table `## Claim and sources` of MAP.md first, one claim in each row, with its source: JIRA body, `design.md` clause, PR description, code comment, manual, POSIX. Read every linked ticket and its comments (`/jira`). The latest statement wins; name the one that it replaces.

- Each claim is a safety (never X), a liveness (eventually Y) or an equivalence (same answer as Z).
- A claim about saved work is a ghost counter in the model, with a mutant that does the work again. Claims about results cannot reject a cost regression. (P83)
- A claim without a source is a question for the user, not an assumption.

Done when each behavior that the change or design promises is a row.

### 2. Refinement map

Read the code at the exact sha (`tools/code-index/code-index <worktree> body|callers|references`). For each shared variable, name who writes it and under which protection: page latch, lock, mutex, atomic, single owner. Then cut the steps.

- One step is the code between two acquire/release points of the protection.
  - An access without protection is its own step.
  - An atomic operation is one step. A CAS is one, a load and then a store are two.
  - If callers of one function must do two things in an order, make them two steps and list every caller in the map. One step hides the caller with the wrong order. Add a mutant with that order. (P107)
  - For each variable that other code reads, write a property about what that reader does with it, not only about who sets it. (P107)
  - A condition wait is two steps: release and sleep, wake and acquire again.
  - A step that is too coarse hides races. Justify each boundary in the column "One step because".
- Name each row at `file:function` and symbol. A row without a place in the code is an invention: delete it or make it a claim.
- List the callers of every protocol entry point. Give each exit path (LIMIT, error, interrupt, reset, end of a range) an action or a fault row. (P11)
- Each return branch of a wait is its own row, with the lock that it holds. Split a branch that returns unlocked at every shared read and write. (P43)
- Give a map row to each function that the diff touches, and to each path between its acquire and release points. If the model excludes one, give it a fault row with the code fact. Never report "not covered". (P44)
- A guard and the access that it protects are two steps when the code reads them apart. A mutant that survives the coarser step tells you to split it. (P24)
- A variable that only moves forward needs a code field that keeps the position on every return path, also after a failed search. (P81)
- When you leave a field out as "checked at runtime", name a runtime check that observes it. A diff of query output does not show a field that no reader prints. (P73)
- For a reused or cached result, list from the code every site that produces an input of it: scan terms, a derived table or list, a subquery. Before the change drops a refusal, name each input class that the refusal stopped. (P77)
- A write into a cached plan (a flag or field of an XASL clone) is shared across executions. Give it a map row and run one plan across two executions at least. Check that a fallback of one execution does not go into the next. (P70)

Done when each action and each variable of the spec has a row.

### 3. Fault model

Answer each row in the fault table of MAP.md: modeled, or not applicable with the reason. A fault is a nondeterministic action at every point where the code can raise it. Put environment assumptions (fairness, bounded spurious wakeups) into the same table. A liveness claim names its fairness and the code that gives it.

| Fault | Where it can fire |
|---|---|
| error return | every call in the mapped code that returns an error code |
| interrupt / query cancel | every loop that checks `logtb_is_interrupted` or the PX interrupt |
| lock timeout, deadlock victim | every unconditional lock request |
| conditional latch failure | every `PGBUF_CONDITIONAL_LATCH` fix and every promotion |
| OOM | every allocation whose failure path the change touches |
| crash / `kill -9` | between any two durable writes; for temp files, between create and cleanup |
| spurious wakeup | every condition wait |
| concurrent DML | every page or object that the scanned set covers |
| vacuum | every version that a snapshot of the change can read |
| checkpoint, page flush, page replacement | every page that is not pinned across the step |
| HA log apply | replicated state that the change reads on a slave |
| nested statement (SP SQL from the client) | the READ COMMITTED statement snapshot that the change reads |

- Take the state after a crash from the page write in the function itself, never from the comment of its caller. (P27)
- When the model reads the READ COMMITTED snapshot, add a fault row for a nested statement that invalidates and rebuilds it (`network_sr.c` `logtb_invalidate_snapshot_data`). (P55)

### 4. Spec and cfgs

**Read `TRAPS.md` against the spec before the first run.**

- Use the smallest constants that still show each interleaving class: 2 of each concurrent role, 3 when a claim says "all" or "any other". Include each input class of a decision (NULL, each type class, limits). The scale cfg goes one size up.
- Ghost variables flag violations (`uaf`, `badConsume`) and record outcomes for witnesses.
- `Mutant` is a constant. Each mutant makes one wrong ordering, missing guard or missing check. In a review, the behavior before the change is a mutant: the ticket's defect must fail on it.
- Weak fairness covers a step that stays enabled. It does not cover a mutex retake that is enabled only sometimes. A lock or latch is fair only when the code queues waiters in order. An environment process gets no fairness unless a claim needs it; write that into MAP.md.
- Do not use SYMMETRY with PROPERTY: TLC refuses it.
- Put a liveness PROPERTY into its own cfg at the smallest bound that reaches the behavior. (P68)
- When a mutant expects `liveness` and its failing state has no step, add `CHECK_DEADLOCK FALSE` with its `\* deadlock-off:` line. (P79)
- Enable an environment action only in the configurations whose claims read what it writes. For each other configuration, say in the fault table why no claim reads it. (P96)
- A cost claim counts a unit as the code counts it, never by the value that the model gives that unit. (P99)
- When a writer gets a data-dependent choice in front of a guard, run the guard mutant on all pairs of the image table. If it passes, run it on a hand-made pair that reaches its branch. Only if it passes there too does the guard decide nothing; show the inequality in the report. (P100)

### 5. Check, then hunt

In the final check, run `tools/tla/tla-check <dir>` until it passes, then `--final` one time. A pass is suspect until the model fails on demand. Each attack adds a cfg that passes, or gives a finding:

1. **Mutation.** Add a mutant for each guard, ordering, latch hold and check of the mapped code. When a removal violates nothing, add the missing property, or report that the guard is not necessary. When a second code site restores the property, the mutant removes both, and MAP.md names the second site at `file:line`. (P74)
2. **Dead expressions.** Explain each one in `<Module>.tla` with `\* dead-ok: <reason>` on that line or directly above it, never by line numbers in MAP.md. The reason is the code fact that makes it unreachable (`file:line`). "Not reached at these bounds" counts only when the coverage in the log of a scale simulation also leaves it dead. (P12)
3. **Atomicity.** Split each step beside shared state once more. If the pass needs the coarser step, the map must name the protection.
4. **Faults.** Enable each fault at every point where the code can raise it.
5. **Scale.** Run `--only '<Module>.scale-*'` after a change of the design. A property that fails only at N+1 is a finding. A pass is a sample: when a claim depends on N+1, put that interleaving into a small cfg over all states. (P108)
6. **Liveness.** A counterexample that loops through an unfair lock retake is a fairness assumption for MAP.md. It is never a reason to weaken the property. (P7)

- A model that extends another also takes its environment assumptions. When you add a writer that an assumption does not cover, state the assumption again for that writer. A mutant that passes in fewer than a thousand distinct states is vacuous. (P67)
- In a review, run each guard of the PR also as a code mutant (`CUBRID_TLA_MUTANT`) in the instrumented build, over the TC and the probes. The model mutant must show the failure of that run. If the code mutant changes no result, only a structural claim of the PR text can kill it; say so in MAP.md. (P90)

### 6. Inductive invariant

Write `IndInv` as named conjuncts, one `  /\ Name` on each line, and check it by `INDUCTIVE.md`. Each safety property of the claims is one of them. (P64)

### 7. Counterexamples

Classify each counterexample of a correct-variant cfg in MAP.md before anything else:

- **Model error**: a step that the mapped code cannot take. Correct the map or the spec, and name the code line that forbids the step. Derive a stop condition from the arithmetic of the code: a stop that the capacity checks forbid is a model error. (P28)
- **Hole**: each step maps to code and no protection forbids the order. Until a run of the build takes the same steps, it is a question with the trace mapped to `file:line`. Reproduce it by `TRACE.md` section 4.
- A confirmed hole stays a failing `\* expect: pass` cfg, and the directory reports `RESULT: FAILED` until the code is corrected. The candidate fix gets its own cfg. (P9)

### 8. Trace validation

Every model of existing code needs it: an instrumented build of the exact sha records runs that the trace spec accepts, and a corrupted run that it refuses. Only a design without an implementation, or a pattern example, carries `trace-exempt: <reason>` in MAP.md. (P50)

Follow `TRACE.md`. Cover every action of the map, fault branches included. Classify a refused run like a counterexample.

Record one time, on the final code: the last commit before the push. A later commit that does not touch a function of the map needs no new recording. (P108)

### 9. Refinement

When an abstract spec exists (`docs/tla/<key>/`), the implementation spec names it as a PROPERTY through a refinement mapping (`MODELING.md`). Record a design spec without an implementation spec as such.

### 10. Record and report

- A spec that was not run to `RESULT: OK`, or that lacks a proof that the user asked for, is 미완, never verified. (P45)
- A proof of an abstract spec reaches the code-level model only through a refinement PROPERTY that TLC checks inside its bounds. Say for each claim what it has. (P16)
- A model of our change stays in `docs/tla/<key>/` with its results. The change itself ends with CTP testcases (`cubrid-tc-author`). No engine PR carries TLA+ path tests. (P102)

`## Result` of MAP.md holds these facts:

- the date, the `RESULT: OK` line and the run dir,
- states and depth of each cfg, and the Apalache cfgs that passed,
- `scale: simulated 5 min, <n> traces` from the last line, never "all states",
- proved obligations, or TLAPS 요청 없음,
- the sha256 lines of `summary.txt`,
- the engine sha and the build of the trace.

The report has this block:

```
TLA+ 검증: <통과 | 실패 | 미완> — <spec dir>
- 속성: C1 <safety|liveness> <TLC 통과|실패> <IndInv 귀납성: Apalache | TLC | TLAPS 요청 없음> ... (claim별 한 줄, 출처)
- 결함: <없음 | H<n> 코드 cfg 실패, 런타임 재현(빌드 fingerprint, 결과), 후보 수정 cfg 통과>
- mutant: <n>개 모두 위반 검출 / 살아남은 mutant: <없음 | 목록>
- 경계: <상수>(전 상태); scale <상수>: 5분 무작위 시뮬레이션, 실행 <n>개(전 상태 아님); IndInv 귀납성은 Apalache로 정수 상수 전 범위(역할 집합 크기는 고정); liveness는 TLC 경계 안에서만
- trace validation: <수용 n건, 거부 n건 | trace-exempt(구현 전 설계 또는 패턴 예제)>
- 반례: <없음 | 분류와 재현 여부>
```

Done when all of these hold:

- `tools/tla/tla-check --final <dir>` prints `RESULT: OK`. `RESULT: FAILED` is permitted only for the code cfgs of confirmed holes, each with its runtime reproduction.
- MAP.md has no empty row, and every counterexample is classified.
- Trace validation is done, or `trace-exempt` has its reason.
- The block names the bounds and what the model does not cover.
