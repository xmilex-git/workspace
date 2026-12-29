# Inductive invariant: the Apalache check

Step 6 of `SKILL.md` leads here. Example: `examples/condvar-handoff/CondVarHandoff.apalache-indinv.cfg`.

## Three conditions

| Condition | Checked by |
|---|---|
| `Init => IndInv`, and IndInv holds in every reachable state | the main cfg: `IndInv` is in its INVARIANTS |
| `IndInv /\ Next => IndInv'` | `<Module>.apalache-<n>.cfg` |
| `IndInv => Safety` | each safety property of the claims is a named conjunct of IndInv (P64) |

## The cfg

```
\* expect: pass
\* apalache: --cinit=CInit --length=1 --no-deadlock
INIT IndInv
NEXT Next
INVARIANT IndInv
```

- `--no-deadlock` is mandatory: an IndInv state can have no successor. Without it, `apalache-split` prints `CTI` with no `violation1.tla`. (P89)
- `CInit` (in the spec, after the PlusCal translation) fixes the role sets to string literals (`Workers = {"w1", "w2"}`). It leaves the integer bounds open (`MaxSpurious \in Nat`, `NU \in Nat /\ NU >= 1`).
- Apalache needs the type of each CONSTANT and VARIABLE. The spec states it one time as `\* apalache-type: <name> <type>` (`pc Str -> Str`, `temp Str -> (Int -> Set(<<Int, Str>>))`). `tools/tla/apalache-types` writes it into the copy of the run dir. A name without a type fails with `rc=255`.
- A counterexample (`got=[violation IndInv]`) is the pair of states in `apalache-<cfg>/out/**/violation1.tla` of the run dir: a CTI.

## Write IndInv

Write named conjuncts, one `  /\ Name` on each line; apalache-split reads that list. The first version already has the well-formedness conjuncts, because nearly each CTI of a first draft is such a gap:

- each index field is in range, and each idle handler has its fields reset,
- each message has the shape that its sender builds,
- each queue holds only what its phase permits,
- each unused record equals its initial value.

Rules for Apalache:

- Bind each variable before a conjunct reads it. Give each operator over a record or tuple a `\* @type:` line. Write a pair of strings as a record, never as a tuple. (P52)
- Bound each field that is an index before a conjunct applies it. Apalache leaves a function outside its domain unconstrained. (P61)
- Draw a record variable with `Gen` in a `<Module>Ind.tla` that EXTENDS the spec and `Apalache`. State its domain and ranges in TypeOK as predicates (`DOMAIN dev = Nodes`, `x.p \in 1..MaxP`), never as `dev \in [Nodes -> [p: Int, ...]]`. (P71)
- The Apalache traps of `TRAPS.md` apply too.

## Iterate

Do not wait for the slowest group, and do not run again what passed (P62):

1. Start every group at the same time, each as its own background job: K = 1..N, with N ≈ conjuncts / 6. Classify a group when its line appears: `PASS`, `CTI` with its State0 → State1 diff, or `ERROR ... timeout`.
2. Split a group that timed out by transition. Together, the parts must cover every transition. A timeout of a part means a smaller part, never a pass. (P63)
3. After a fix, run only the conjuncts that the fix added or changed. A stronger IndInv keeps the pass of the other groups; a weaker conjunct runs them all again.
4. Run `tools/tla/tla-check --final <dir>` one time at the end. That run is the record. Its scale cfgs are simulated; the Apalache cfgs are complete.

```bash
TMO=1200 tools/tla/apalache-split <dir> <Cfg> K/N
# parts of a group that timed out; the log says "Found N transitions" (here 76): k = 0..7
TF="0->0|1->($(seq -s '|' $k 8 75))" TMO=1200 tools/tla/apalache-split docs/tla/X X.apalache-indinv 1/1 Inv22 Inv23
# after a fix: only the changed conjuncts
tools/tla/apalache-split docs/tla/X X.apalache-indinv 1/1 Inv7 Inv12
```

- An IndInv that is too large for one run is recorded as several `apalache-<n>` cfgs: `INIT IndInv` of the whole, and a part as INVARIANT.
- A conjunct that passes only in parts gets one `apalache-<n>.cfg` for each part, with `--tuning-options=search.transitionFilter=...` on its `\* apalache:` line. A cfg over 1800 s carries a `\* timeout:` line.
- Transition `k` is `Next_si_000k` in `XX_OutTransitionFinderPass.tla` of `--write-intermediate=true`. It names the slow action.
- `search.invariant.mode=after` uses more memory for fewer SMT queries. `z3.sat.threads=<n>` makes Z3 parallel. Both go through `--tuning-options=`.

## Classify a CTI

- The system cannot reach the first state: IndInv is too weak. Strengthen IndInv, never the spec. Keep IndInv in the main cfg, so that TLC confirms the new conjunct on each reachable state. (P6)
- The system can reach it: the claim is false. Go to step 7 of `SKILL.md`.

## TLC fallback (`<Module>.inductive-<n>.cfg`)

Write it only when the types of IndInv do not fit Apalache. (P42)

```
\* expect: pass
\* deadlock-off: starts from every IndInv state, including finished ones
INIT IndInv
NEXT Next
INVARIANT IndInv
CHECK_DEADLOCK FALSE
```

TLC enumerates `INIT IndInv` conjunct by conjunct (P23):

- Bind each variable directly before the conjuncts that constrain it. Write `x \in SUBSET W`, never `x \subseteq W`. Keep the constants below those of the main cfg.
- When the enumeration does not finish, probe with a random `IInit` (`RandomSubset`, `RandomSetOfSubsets` of the `Randomization` module). About twelve runs without a CTI, and one that finds a planted weakness, are the evidence. This is a probe, never the record.
