---
name: cubrid-tla
description: "Verify a CUBRID design or code change in TLA+: model it from the code, model-check it with TLC (mutants, witnesses, scale), check its inductive invariant with Apalache, validate recorded runs of the build against it, and hunt the holes (races, lost wakeups, deadlocks, use-after-free, lost errors, crash and vacuum interleavings, unhandled input classes). TLAPS proof only when the user explicitly asks. Use when designing or changing engine logic that threads, processes or transactions share (latches, locks, MVCC/vacuum, parallel query workers, WAL/recovery, cross-thread state machines; ADR 0082), when asked to \"TLA+로 검증\", \"모델 체킹\", \"증명해줘\", \"설계 구멍 찾아\", and as the TLA+ step of cubrid-pr-review and grill-with-tla."
argument-hint: "<spec dir> | <claim or ticket to model>"
allowed-tools: Bash(tools/tla/*), Bash(just tla-*), Bash(tools/code-index/*), Bash(git *), Read, Write, Edit, Glob, Grep, Skill
---

# CUBRID TLA+ verification

This file is the whole route. The reference files hold detail reached from one step only:
`MODELING.md` (CUBRID primitive patterns, refinement), `INDUCTIVE.md` (Apalache), `TRACE.md`
(instrumentation, hole reproduction), `PROOFS.md` (TLAPS, on request only). The run behind every
`(P<n>)` is in `PITFALLS.md`; a new lesson goes there as a case under its rule, or as a new rule
whose sentence is added to this file (or the reference file it belongs to) in the same commit.

## Terms

- **Verified model**: a spec directory for which `tools/tla/tla-check --final <dir>` prints `RESULT: OK` (default `tools/tla/tla-check <dir>` runs the fast intermediate pass — main, mutant, witness, trace, reject — skipping `scale` and Apalache/inductive cfgs until `--final` before landing), or whose record is that run plus the per-module runs of P76.
- **Claim** `C<n>`: a falsifiable sentence the change or design promises, with its source.
- **Refinement map**: every model step named at a code site with the protection that makes it one step. Model-checking proves the model; the map and **trace validation** (a recorded run of the real build accepted by the spec) tie it to the code.
- **Mutant**: a known-wrong variant the properties must reject. **Witness**: an outcome that must be reachable. A pass with a **surviving mutant** or an unexplained **dead expression** is **vacuous**: it proves nothing until the mutant fails or the expression fires.
- **IndInv**: the inductive invariant; a **CTI** (counterexample to induction) is an IndInv state with a successor outside IndInv.
- **Hole**: a counterexample whose every step maps to code; a finding only after a runtime reproduction.

## Toolchain

- `just tla-install` once per host (TLC + PlusCal 1.8.0, Apalache 0.62.4, tlapm 1.6.0-pre; pinned in `tools/tla/tools.nix`, GC root `.git_ignored_dir/tla/tools`).
- `tools/tla/tla-check [--final] [--fresh] [--prove] [--only GLOB] [--workers N] [--heap SIZE] DIR...` translates PlusCal, runs cfgs against their `\* expect:` lines, checks directory completeness (always requiring `scale` and inductive cfgs to exist), caches per-cfg PASS verdicts under `.git_ignored_dir/tla/cache/` keyed by `(dependent .tla specs, cfg, MAP Claim/Mutants/trace-exempt, toolchain)` so unchanged cfgs cite the previous run (`--fresh` forces a rerun), and proves with `--prove` only. Default (intermediate) mode skips `*.scale-*`, `*.apalache-*`, and `*.inductive-*` cfgs; `--final` runs everything (required once before landing). Evidence: `.git_ignored_dir/scratch/tla/<dir>-<stamp>/`; read the `PASS`/`FAIL` lines and the last line. `--only` ends in `RESULT: PARTIAL`.
- `tools/tla/apalache-split DIR CFG K/N [CONJ...]` checks one group of IndInv's conjuncts (`INDUCTIVE.md`); `tools/tla/trace2tla` turns `TLATRACE` log lines into a data module (`TRACE.md`); `just tla-selftest` runs `examples/` after any change to `tools/tla/` or this skill.
- TLC, Apalache and tlapm run only through `tools/tla/tla-check`, whose verdict is read per cfg and per obligation, never from a tool's exit status. (P1)
- TLAPS runs only when the user's own message asks for a proof ("TLAPS", "증명해줘", "명확히 검증해줘"); a generic "TLA+로 검증", a skill, a ticket or a review step is not that request, and without it no proof module is written and the report says TLAPS 요청 없음. (P48)
- `tools/tla/tla-check` is changed by writing a new file and renaming it over the old one: bash reads a running script from its open file. (P18)
- Stop only the processes your own runner started, by the pid it recorded; other sessions run TLC and tlapm on this host. (P29)
- `tools/tla/tla-check --only` matches cfg names without `.cfg` (`--only 'X'`, `--only 'X.mutant-*'`); `--only 'X.cfg'` matches nothing and prints only the completeness lines. (P69)
- A cfg's header lines (`\* expect:`, `\* timeout:`, `\* uncovered-ok:`) are written with a here-document or an editor, never with `sed`'s `a`/`i` commands: in this host's zsh the backslash is consumed, the line becomes `* timeout: 7200`, and TLC fails that cfg with an unexpected exception at second 0. (P93)
- Each long `tools/tla/tla-check` run is its own background job of the harness; a group of runs started with `&` inside one Bash call and joined with `wait` ends when the first one ends, and the harness then stops the rest without a result line. (P94)
- While a model is iterated, a change reruns only the cfgs it touches (`--only`, one glob per call: a second `--only` replaces the first); the record is the last whole-directory `RESULT: OK` plus, for every module edited after it, a `--only '<Module>*'` run with 0 failed started after that module's last edit (`summary.txt` is written when a run ends, so its sha256 lines do not show what the run read), both run dirs named in MAP.md's `## Result`; the whole directory runs again only when an edited module is one another module EXTENDS or INSTANCEs or `tools/tla/` changed, and a comparison cfg (an option the user did not pick) lists only the claims' invariants, never IndInv. (P76)

## Where the model lives

| Work | Spec directory |
|---|---|
| design or implementation (yours, a ticket) | `docs/tla/<CBRD-key or slug>/`, committed with the design |
| PR review | `.claude/review/PR-<N>/tla/<slug>/` beside the report (local) |
| skill examples | `examples/<slug>/` — `px-error-handoff` (PlusCal, faults, trace), `condvar-handoff` (fairness, environment process, Apalache) |

## The directory a verified model needs

| File | Role |
|---|---|
| `<Module>.tla` | PlusCal for code-shaped logic (one label = one step), plain TLA+ for state-shaped logic |
| `<Module>.cfg` | main check, `\* expect: pass`; INVARIANTS name every safety property and `IndInv`, PROPERTY every liveness property |
| `<Module>.scale-<n>.cfg` | the same check with constants one size up |
| `<Module>.mutant-<n>.cfg` | one per claim at least: a `Mutant` constant value the properties must reject |
| `<Module>.witness-<n>.cfg` | an outcome that must be reachable, as an invariant `Not<Outcome>` expected violated |
| `<Module>.apalache-<n>.cfg` | `INIT IndInv`, `NEXT Next`, `INVARIANT IndInv` by Apalache over every value of the integer constants (`INDUCTIVE.md`) |
| `<Module>.inductive-<n>.cfg` | the same by TLC, only when Apalache cannot type IndInv (P42) |
| `<Module>Trace.tla` + data module, `*.witness-trace-*.cfg`, `*.reject-*.cfg` | trace validation of every model of code (`TRACE.md`); a design with no implementation or a pattern example carries `trace-exempt: <reason>` in MAP.md instead |
| `<Module>_proofs.tla` | only when the user asked for a proof (P48) |
| `MAP.md` | claims, refinement map, properties, fault table, mutants, witnesses, dead expressions, bounds, `## Result` |

Each cfg's first line is its expectation (`\* expect: pass | violation <Name> | deadlock | liveness | refinement`); only mutant and witness cfgs may expect an error. A mutant that only the refinement mapping catches is expected as `\* expect: refinement`: TLC reports a broken refinement by location, not by the PROPERTY's name. (P10)

## Steps

### 1. Claims

Write MAP.md's `## Claim and sources` table first: one row per claim, each a sentence a reader can falsify, each with its source (JIRA body or `design.md` clause, PR description, code comment, manual, POSIX). Collect from every place the behavior is specified — for a feature spread over tickets, every linked ticket and its comments (`/jira`), the latest statement winning and the superseded one named. Every claim is a safety (never X), a liveness (eventually Y) or an equivalence (same answer as Z). A claim about work the change saves or must not redo (each key evaluated once, no window for a scan without a heap lookup) is a ghost counter or flag in the model with a mutant that redoes the work: claims over results, order, errors and counters hold when the code does the same work twice, so TLC cannot reject a cost regression they leave out. (P83) A claim you cannot source is a question for the user, not an assumption. Done when every behavior the change or design promises is a row.

### 2. Refinement map

Read the code at the exact sha (`tools/code-index/code-index <worktree> body|callers|references`). For every shared variable the claims touch, name who writes it and under which protection (page latch, lock, mutex, atomic, single owner). Then cut steps:

- One step = the code between two acquire/release points of the protection guarding the shared state it touches; an access outside any protection is its own step; an atomic is one step per operation (a CAS or fetch-add is one, a load then a store are two); a condition wait is two steps (release-and-sleep, wake-and-reacquire). A coarser step hides races — the model's most common hole; justify every boundary in the map's "One step because" column.
- Name every row at `file:function` and the symbol. A row you cannot place in code is a model invention: delete it or make it a claim.
- Before the model is final, list the callers of every protocol entry point (code-index `callers`) and give each exit path (LIMIT, error, interrupt, reset, the end of a range) an action or a fault-table row. (P11)
- Each return branch of a wait is its own row naming the lock it holds on return; a branch that returns unlocked is split at every shared read and write. (P43)
- Every function the change's diff touches, and every path between its acquire and release points, has a map row or a fault-table row with the code fact that excludes it; "not covered" is never a report line. (P44)
- A model variable that only moves forward (a cursor, `ev`) maps to a code field that keeps that position on every return path, the failed search included; a search that leaves no mark when it finds nothing runs again on the next call, which the model never shows. (P81)
- A guard and the shared-state access it protects are two steps when the code reads them apart; a mutant that survives the coarser step is the signal to split it. (P24)
- A field or value class a model leaves out as "checked at runtime" names a runtime check that observes it; a diff of query output does not see a field no reader prints (precision, a compression cache, a length cache). (P73)
- A reused or cached result's map row lists every code site that produces an input of it — the terms the scan evaluates, a derived table or list it reads, a subquery — enumerated in the code, not taken from the model; before a refusal the change lifts (an empty key, a shape) is dropped, each input class that refusal stopped is named, since a refusal can hide an input the model never had. (P77)
- A write into a cached plan (an XASL clone's flag or field, reused by later executions and other transactions) is shared state across executions: it gets a map row, the model runs one plan across at least two executions, and a fallback the change takes for one execution is checked not to carry into the next. (P70)

`MODELING.md` has the CUBRID primitive patterns (page latch, lock manager, MVCC snapshot and vacuum, WAL, PX workers, condvar, decision table) and the code each one is read from. Done when every action and every variable of the spec has a row.

### 3. Fault model

Answer every row of this checklist in MAP.md's fault table as modeled, or not applicable with the reason. Faults are nondeterministic actions enabled wherever the code can raise them, not only at the first site. Environment assumptions (fairness, bounded spurious wakeups) go in the same table; a liveness claim names the fairness it needs and the code that provides it.

| Fault | Where it can fire |
|---|---|
| error return | every call in the mapped code that returns an error code |
| interrupt / query cancel | every loop that checks `logtb_is_interrupted` or the PX interrupt |
| lock timeout, deadlock victim | every unconditional lock request |
| conditional latch failure | every `PGBUF_CONDITIONAL_LATCH` fix and every promotion |
| OOM | every allocation whose failure path the change touches |
| crash / `kill -9` | between any two durable writes; for temp files, between create and cleanup |
| spurious wakeup | every condition wait |
| concurrent DML | every page or object the scanned set covers |
| vacuum | every version a snapshot of the change can read |
| checkpoint, page flush, page replacement | every page fixed without being pinned across the step |
| HA log apply | replicated state the change reads on a slave |
| nested statement (SP SQL from the client) | the READ COMMITTED statement snapshot the change reads |

- A crash fault's intermediate state is the exact page write of the function that performs the first half, read in that function, never the caller's comment. (P27)
- A model that reads the READ COMMITTED statement snapshot has a fault row for a nested statement (SP SQL from the client) that invalidates and rebuilds it mid-statement (`network_sr.c` `logtb_invalidate_snapshot_data`). (P55)

### 4. Spec and cfgs

- Constants: the smallest values that still exhibit each interleaving class — at least 2 of every concurrent role (3 when a claim says "all" or "any other"), every input class of a decision (NULL, each type class, boundary values). The scale cfg goes one size up.
- Ghost variables flag violations (`uaf`, `badConsume`) and record outcomes for witnesses.
- `Mutant` is a constant; each mutant re-enables one wrong ordering, missing guard or missing check the claims depend on. In a review the pre-change behavior is a mutant: the ticket's defect must fail on it and pass on the change.
- Fairness: weak fairness on a process covers a step that stays enabled; a mutex retake enabled only intermittently is not covered, and a lock or latch is fair only when the code queues waiters in order. Environment processes get no fairness unless a claim needs it, and MAP.md says so. TLC refuses SYMMETRY with PROPERTY (liveness is unsound under it).
- A liveness PROPERTY runs in its own cfg at the smallest bound that still reaches the behavior, never beside the invariants and a refinement PROPERTY in the main cfg: the tableau check slows TLC by an order of magnitude or more. (P68)
- A mutant cfg that expects `liveness` and whose failing state has no step carries `CHECK_DEADLOCK FALSE` with its `\* deadlock-off:` line: with the deadlock check on, TLC reports whichever of the deadlock and the liveness failure it reaches first, and that order changes with the host's load. (P79)
- A nondeterministic environment action (a cache invalidation, a thread-pointer swap, a DML stream) is enabled only in the configurations whose claims read the state it writes, and the fault table names, for each configuration it is left out of, why no claim there reads that state: enabled everywhere, it multiplies states no property looks at and the scale cfg does not finish. (P96)
- A cost claim's size metric counts a unit the code stores raw as the code counts it, never by the value the model's encoding gives that unit: a model that codes a record type or a flag as 0 reads a raw header word as a zero word, and a writer that counts raw units whatever they hold then fails the claim on a pair no real record has. (P99)
- A guard mutant of a model whose writer gains a data-dependent choice in front of the guard is rerun on every pair of the image table before it is called surviving: the choice may keep every hand-picked pair that reaches the guard on the old path, so the mutant passes on the small pair set and dies on all pairs. One that passes on all pairs is next run on a hand-picked pair that reaches its branch, since a branch behind a length threshold above the table's images is reached by no table pair; only one that passes there too has stopped deciding anything, and the report says so with the inequality that shows it. (P100)

Spec traps — each a wrong verdict TLC or Apalache reports silently, or a parse error far from its cause; read the spec against them before the first run:

- `define` sees globals only: state the properties read is declared as a global variable. (P5)
- An environment process that loops (the OS, vacuum, a DML stream) must be able to end when the system ends, or TLC reports a false deadlock. (P8)
- A worker loop is bounded by a counter every iteration advances, never by one only some iterations advance, or TLC reports a false liveness counterexample. (P25)
- A cfg writes only simple values (naturals, strings, model values and sets of them); a negative number, a sequence or a function is a spec operator substituted in the cfg with `Name <- Op`. (P19)
- An ordered decision is an IF ... ELSE IF chain: a CASE whose guards can hold together is a CHOOSE, and TLC's first-match hides the arm Apalache or Isabelle may take. (P56)
- A variable both assigned and listed in UNCHANGED silently narrows the action to where the two agree; after a bulk UNCHANGED edit, check each action that assigns the variable. (P58)
- Comments say `COUNT-star`, never `COUNT(*)`: `(*` opens a nested block comment and SANY reports the EOF far below it. (P60)
- Apalache takes no `Seq(_)` and no `a..b` with a non-constant bound: a program is a function over `1..N` with `N` a constant, and a variable-bounded range is written as inequalities over a constant range. (P59)
- A value the spec derives from constants alone (a pair's split lengths, its encoding, a decision table) is, for TLC, a table over its constant set, `Tab == [p \in Pairs |-> F(p)]`, read by a memo operator with the direct computation as the fallback for a key outside the set, which every TLC cfg swaps in (`CONSTANT Op <- OpMemo`) while the spec's own `Op` stays plain: TLC evaluates a constant-level definition once, while an operator applied to a state's fields runs again in every state, action and invariant, and Apalache inlines every operator at each use, so a table inside a much-used operator exhausts its heap before any SMT query. For Apalache, every such value the actions and invariants read (a decode verdict included) is written out as a literal row per pair of the constant set its records are drawn from (`LitRow(x)`, a CASE over the pairs), chosen by a nullary operator the Apalache cfgs replace (`CONSTANT LitTables <- Yes`) with the other constants fixed in the same cfgs, which Apalache folds before the encoding (it refuses replacing an operator that has parameters); a constant invariant of the main TLC cfg checks each row against the computation, and a control with one row changed shows it FALSE. An entry is computed only under the guard its use site has, or filling the table for every key can index outside an image. (P101)
- Every CONSTANTS and VARIABLES declaration carries its first name on the keyword's line, or `tools/tla/apalache-types` leaves the block untyped. (P47)
- A tuple of two expressions of one type (`<<sa, sb>>`, `UNCHANGED <<dq, seq>>`) carries a `\* @type: <<T, T>>;` line above its definition or is written as two conjuncts: Apalache cannot tell the pair from a two-element sequence and stops with "Annotation required". (P84)
- An operator whose body reads a parameter more than once takes a name, never a compound expression: the call site binds the expression in a LET and passes the name, because TLC's `-coverage` and Apalache's InlinePass copy the argument per reference, which multiplies through nested calls. (P72)
- Two things the code does inside one call are one action when the first puts back a guard the second takes away: split, the action that undoes them fires in between, the two-step loop moves only a ghost counter and the state space has no end; a TLC depth several times the old model's is read as that loop before the run is waited on. (P87)

### 5. Check, then hunt

Run `tools/tla/tla-check <dir>` during iteration (intermediate mode + per-cfg cache) and `tools/tla/tla-check --final <dir>` once before landing; iterate until `RESULT: OK`. A pass is suspect until the model fails on demand, so attack it — each attack adds a cfg that passes or produces a finding:

1. **Mutation.** For every guard, ordering, latch hold and check in the mapped code, add the mutant that removes it. A guard whose removal violates nothing is a surviving mutant: a property is missing (add it) or the guard is not needed (a finding or a question). A mutant that survives because a second code site restores the property removes both protections, and MAP.md names the second site at `file:line`: the claim then holds by either one. (P74)
2. **Dead expressions.** `tla-check` lists sub-expressions TLC never evaluated; explain each inline in `<Module>.tla` with `\* dead-ok: <reason>` on that line, immediately above it (or above a contiguous dead block; for PlusCal translated lines, inside or above the enclosing label block above `\* BEGIN TRANSLATION`) — never by fragile `<Module>.tla:<line>` numbers in `MAP.md` (#739). A dead expression that maps to code is explained by the code fact that makes it unreachable (`file:line`), or the model grows until it fires; "not reached at these bounds" counts only after a larger bound leaves it dead too. (P12)
3. **Atomicity.** Split every step adjacent to shared state once more; a pass that holds only with the coarser step means the code relies on a protection the map must name.
4. **Faults.** Enable each fault at every point the code can raise it.
5. **Scale.** A property that fails only at N+1 is a finding.
6. **Liveness.** A liveness counterexample that loops through an unfair lock retake is a fairness assumption to state in MAP.md (and to put to the user when it is a design question), never a reason to weaken the property. (P7)
- A model extended from another inherits its environment assumptions (the snapshot's objects are never removed); when the extension adds a writer the assumption does not cover (physical deletes of an MVCC-disabled class), restate the assumption for that writer, and read a mutant that passes in under a thousand distinct states as vacuous before reporting it. (P67)
- In a review, each guard the PR adds also runs as an env-gated code mutant (`CUBRID_TLA_MUTANT`) in the instrumented trace build over the TC and the probes, and the model mutant reproduces the failure that run shows, read from its trace, never an assumed mechanism; a guard whose code mutant changes no result is killed only by a structural claim from the PR's own text, and MAP.md says so. (P90)

### 6. Inductive invariant

Write `IndInv` as a list of named conjuncts, one `  /\ Name` per line, and check it with the Apalache cfg (`INDUCTIVE.md`: cfg, typing, iteration, traps). Only when the user asked for a proof (P48), prove the INV1 premises with TLAPS (`PROOFS.md`).

- Every safety property of the claims is a named conjunct of IndInv, so the inductive check reaches the claims without a proof. (P64)
- The inductive check is iterated with `tools/tla/apalache-split`, one background job per group of conjuncts, from an IndInv whose first version already holds the well-formedness conjuncts (index fields in range, idle handlers reset, messages in their sender's shape, queues holding only what their phase allows); after a fix only the changed conjuncts rerun, and `tla-check`'s run is the record. (P62)
- A conjunct too slow for one Apalache run is split by transition (`TF=` on apalache-split, `search.transitionFilter` on a part cfg), the parts together covering every transition; a part's timeout is never a pass. (P63)
- Every TLC and Apalache JVM of `tla-check` and `apalache-split` runs through `tools/tla/jvm-slot`, which holds one of `TLA_JVM_SLOTS` (default 6) host-wide slots, so parallel cfgs, split parts and other sessions' runs queue instead of starting at once; the slot count is never raised and the slot wrapper is never bypassed to finish sooner — the host's memory is shared with every container of 6.2. (P104)
- An Apalache inductive cfg carries `--no-deadlock` on its `\* apalache:` line: an IndInv state may have no successor (deadlock freedom is the main TLC cfg's check), and under a part cfg's transition filter a state whose filtered transitions are all disabled ends in Deadlock, which `apalache-split` prints as `CTI` with no `violation1.tla`. (P89)
- A CTI from a state the system cannot reach means IndInv is too weak: strengthen IndInv, never the spec, and keep IndInv in the main cfg's INVARIANTS so TLC confirms the new conjunct on every reachable state. (P6)
- The inductive check is the Apalache cfg; a TLC inductive cfg is written only when IndInv's types do not fit Apalache. (P42)

Time budget — the B1a check of P62 took four hours because each round waited for its slowest group and reran what had passed; this is the procedure that avoids it:

1. Write IndInv with its well-formedness conjuncts, then launch every group at once as background jobs — `TMO=1200 tools/tla/apalache-split <dir> <Cfg> K/N` for K = 1..N, N ≈ conjuncts / 6 — and classify each group the moment it ends (`PASS`, `CTI` with its State0 → State1 diff, `ERROR ... timeout`). Independent work continues meanwhile; no group is waited on.
2. A group that times out at 1200 s is relaunched as transition parts in parallel: read `Found N transitions` from its log and run `TF='0->0|1->(k|k+8|k+16|...)'` for k = 0..7, each its own background job; a part's timeout is a smaller part, never a pass.
3. After a fix, rerun by name only the conjuncts the fix added or changed (`apalache-split <dir> <Cfg> 1/1 Inv7 Inv12`); a strengthened IndInv keeps every other group's pass.
4. `tools/tla/tla-check --final <dir>` runs once before landing, after every group has passed (reusing cached main/mutant/witness/trace cfgs). A conjunct that passes only as transition parts becomes its own `apalache-<n>.cfg` per part with `--tuning-options=search.transitionFilter=...` on its `\* apalache:` line, so the record run is parallel too; a cfg that needs more than 1800 s carries a `\* timeout:` line.

### 7. Counterexamples

Every counterexample from a correct-variant cfg is classified in MAP.md before anything else:

- **Model error**: the trace takes a step the mapped code cannot take. Fix the map or the spec and name the code line that forbids the step. A counterexample that stops the scan or buffer where the code's capacity checks forbid it is a model error: derive the stop condition from the code's arithmetic first. (P28)
- **Hole**: every step maps to code and no protection forbids the interleaving. Until a run of the build takes the same steps (`cubrid-diagnose`; `TRACE.md` "Reproducing a hole") it is a question carrying the trace mapped to `file:line`. A hole's runtime reproduction logs the structural events of the counterexample (TLATRACE at the snapshot, alloc, free and fix sites), so a run shows the interleaving happened and not only a wrong answer. (P17)
- A hole confirmed in the code stays a failing `\* expect: pass` cfg, so the directory reports `RESULT: FAILED` until the code is fixed; the candidate fix gets its own cfg, and the code cfg's expectation is never flipped. (P9)

### 8. Trace validation

Every model of code that exists is tied to it by trace validation: an instrumented build of the exact sha records runs the trace spec accepts and a corrupted run it refuses; only a design with no implementation or a pattern example carries `trace-exempt: <reason>` in MAP.md. (P50)

Instrument a scratch worktree of the exact sha, record runs that cover every action of the refinement map (fault branches included), and check them (`TRACE.md`). A run the spec refuses is a divergence between code and model, classified like a counterexample (step 7).

### 9. Refinement (when an abstract spec exists)

When the design was verified as an abstract spec (`docs/tla/<key>/`), the implementation spec names it as a PROPERTY through a refinement mapping (`MODELING.md` "Refinement"); a design spec without an implementation spec is recorded as such in the report.

### 10. Record and report

- A model is a result only once `tools/tla/tla-check` has run it to `RESULT: OK`; a spec written but not run, or run without a proof the user asked for, is reported as 미완, never as verified. (P45)
- A TLAPS proof of an abstract spec reaches the code-level model only through a refinement PROPERTY TLC checks inside its bounds; the report says per claim what it has. (P16)
- Path tests come only with a verified model of a large program that already carries its own unit-test suite (the CAS fold map #618: `unit_tests/fold`, `unit_tests/tla_paths`): one item per witness, mutant, trace-witness and reject cfg and one per liveness cfg through a `witness-finished-*` cfg, each mutant item proven by `tools/tla/mutant-paths` (cubrid-unit-test `TLA-PATHS.md`). Any other change of ours (a CBRD fix or improvement) keeps its verified model and ends with CTP testcases (`cubrid-tc-author`): no path test, no unit test, no unit-test framework in its PR. A model built in a review of another author's PR gets none, and the review does not suggest them. (P102)

MAP.md's `## Result` holds the facts: date, `RESULT: OK` line, run dir, per-cfg states and depth, Apalache cfgs passed, obligations proved (or TLAPS 요청 없음), the spec sha256 lines from `summary.txt`, the engine sha and build the trace ran on. The report (review or design) carries this block in Korean:

```
TLA+ 검증: <통과 | 실패 | 미완> — <spec dir>
- 속성: C1 <safety|liveness> <TLC 통과|실패> <IndInv 귀납성: Apalache | TLC | TLAPS 요청 없음> ... (claim별 한 줄, 출처)
- 결함: <없음 | H<n> 코드 cfg 실패, 런타임 재현(빌드 fingerprint, 결과), 후보 수정 cfg 통과>
- mutant: <n>개 모두 위반 검출 / 살아남은 mutant: <없음 | 목록>
- 경계: <상수>, scale <상수>; IndInv 귀납성은 Apalache로 정수 상수 전 범위(역할 집합 크기는 고정); liveness는 TLC 경계 안에서만
- trace validation: <수용 n건, 거부 n건 | trace-exempt(구현 전 설계 또는 패턴 예제)>
- 반례: <없음 | 분류와 재현 여부>
```

Completion: `tools/tla/tla-check --final <dir>` prints `RESULT: OK` (or `RESULT: FAILED` only on the code cfgs of confirmed holes, each a MAP.md finding with its runtime reproduction), MAP.md has no row left blank, every counterexample is classified, trace validation is done or `trace-exempt` with its reason, and the block above names the bounds and what the model does not cover.
