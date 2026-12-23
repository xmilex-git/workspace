# TLAPS proofs: only on an explicit request

Use this file only when the user's own message asks for a proof (`SKILL.md`, P48). Examples: `examples/*/<Module>_proofs.tla`. A proof makes the role sets (`Workers`) arbitrary, where the Apalache check has them fixed.

## What to prove

Start a proof only after the fix is decided. For a model over about thirty variables, prove only the claims that the change touches. Prove them on an abstract spec that the code-level model refines by a TLC PROPERTY. (P65)

```tla
---- MODULE <Module>_proofs ----
EXTENDS <Module>, TLAPS
ASSUME Correct == Mutant = "none"

THEOREM InitInv == Init => IndInv
THEOREM StepInv == IndInv /\ [Next]_vars => IndInv'
THEOREM InvSafe == IndInv => <Safety1> /\ <Safety2>
THEOREM Safe == Spec => []IndInv
  BY InitInv, StepInv, PTL DEF Spec
====
```

- `PTL` steps use LS4. Keep the INV1 premises as theorems of their own and conclude `Spec => []IndInv` from them. (P2)
- Prove liveness only with a fairness (`WF`/`SF`) argument that you wrote for it. If not, it stays a TLC result inside the bounds; say so.
- TLC never loads the proof module, so `Correct` cannot leak into a mutant cfg.

## Write `StepInv`

```tla
THEOREM StepInv == IndInv /\ [Next]_vars => IndInv'
<1> SUFFICES ASSUME IndInv, [Next]_vars PROVE IndInv'  OBVIOUS
<1> USE Assm, Correct DEF IndInv, TypeOK, ...
<1>1. CASE Action1             BY <1>1 DEF Action1
<1>2. ASSUME NEW self \in Workers, WorkerAction(self) PROVE IndInv'  BY <1>2 DEF WorkerAction
<1>k. CASE UNCHANGED vars      BY <1>k DEF vars
<1>. QED  BY <1>1, ..., <1>k DEF Next, ...
```

Write one case for each action. Split a case that fails by the branches of the action, then by numbered steps for the facts that it needs. Never weaken the theorem, never use `OMITTED`, and never move a property to "TLC only" without a note in MAP.md.

- A step cites only the type facts and effect facts that it reads, never `DEF IndInv, TypeOK` with each conjunct. Try a generated proof on a few lemmas first: an action that writes shared history, the actions of the fix. (P66)
- Name each conjunct of IndInv beyond `TypeOK` (`R_x == ...`) and prove it in its own step. (P15)
- Prove an action with branches through an effect step: one `CASE` for each branch, then each part of IndInv from the conjunction of one branch, without expanding the action. (P33)
- When a typing step times out, split `TypeOK` into a boolean part and an integer part. (P4)
- State the assigned value (`x' = FALSE`, never `~x'`). Write a conjunct that ties a boolean to a predicate as `x \in BOOLEAN /\ (x <=> P)`, never `x = (P)`. (P3)
- Put parentheses around each primed right side (`uaf' = (uaf \/ freed)`), each `a + b - c`, and each quantifier with more conjuncts on its line. (P35)
- A step that compares with `<` or `<=` needs the type of the variable in scope (`USE np \in 0..MaxP` in the lemma). Keep structural assumptions out of the global `USE`. (P38)
- `Assm` states what a TLC model value gives without a word: a constant set is not empty, and a sentinel is not a member of it. (P36)
- Prove a decision table for each input as a chain of equalities to record literals (generated). Use flags as 0/1 integers and built records instead of `EXCEPT`. No cited fact has `CASE`, `\E` or a boolean `IF`. (P20)
- A library theorem over an operator parameter (`NatInduction`, `SmallestNatural`) needs Isabelle: `DEFINE` the predicate, `HIDE DEF` it, and cite the theorem with `Isa`. (P21)
- Under `HIDE DEF`, state the equality of the primed term exactly as the goal writes it (`HasAns(cur)' = HasAns(cur)`). (P22)
- Prove an obligation over `pc = [self \in ProcSet |-> CASE ...]` for each value of `pc[p]`, then `DOMAIN pc = ProcSet`, then the membership from both.
- When only one back end proves a step, pin it with its timeout (`BY ... Z3T(30)`).

## Run tlapm

- Judge proofs on tlapm 1.6.0-pre: `tlapm --version` prints `342a744`, or `efe4f2d` on an installation from before 2026-12-22. Split an obligation that times out there; an older log does not settle it. (P46)
- When the toolchain changes during a run, run it again. `tla-check --prove` fails such a run. (P41)
- For a module of more than a few hundred obligations, set `tools/tla/tla-check --workers` to the free cores. A module that needs longer carries `\* timeout: <seconds>`. (P39)
- Split a proof over about a thousand obligations into modules that `EXTEND` a shared base, each under the 1800 s limit. The INV1 theorems are in the top module. (P31)
- Correct a failing obligation in a test module that `EXTEND`s the spec and states only that step. Then run the full proof one time. (P37)
- A run that ends `rc=3` with obligations "to be proved" crashed: read the `Error:` line. A double prime (`Exp(outer'[x])'`) and `Lemma!n` over an ASSUME/PROVE lemma crash 1.6. (P49)
- `"<op>" not found` in the proof module means an old PlusCal translation. `tla-check` translates before it proves, and it counts the final status of each obligation, because tlapm exits 0 with failed ones.
