# Spec traps

Step 4 of `SKILL.md` leads here. Each trap is a wrong verdict without a message, or an error far from its cause. Read the spec against all of them before the first run.

**PlusCal and TLC**

- `define` sees only globals. Declare each state that a property reads as a global variable. (P5)
- An environment process that loops (the OS, vacuum, a DML stream) must be able to end with the system. If not, TLC reports a false deadlock. (P8)
- Bound a worker loop with a counter that every iteration advances. If not, TLC reports a false liveness counterexample. (P25)
- A cfg holds only simple values: naturals, strings, model values and sets of them. For a negative number, a sequence or a function, write a spec operator and `Name <- Op`. (P19)
- Write an ordered decision as an IF ... ELSE IF chain. A CASE with overlapping guards is a CHOOSE, and TLC hides the other arm. (P56)
- A variable that is both assigned and in UNCHANGED narrows the action silently. After a bulk edit of UNCHANGED, check each action that assigns the variable. (P58)
- Write `COUNT-star` in a comment, never `COUNT(*)`: `(*` opens a nested comment. (P60)
- When the first of two things in one call restores a guard that the second removes, make them one action. A split gives an endless state space. A TLC depth several times that of the old model is this loop: stop the run. (P87)
- TLC computes each constant definition without parameters at the start of every cfg that sees it. Put a large set of states (an `IndInit` for the inductive cfg) into a module of its own. A run that stays at "Starting..." is this. (P106)
- When an operator reads a parameter more than once, give it a name, never a compound expression. Bind the expression in a LET at the call. (P72)

**Apalache**

- There is no `Seq(_)` and no `a..b` with a bound that is not constant. Write a program as a function over `1..N` with `N` constant. Write a variable range as inequalities over a constant range: `range(a, b) == {x \in Nmin..Nmax : a <= x /\ x <= b}`. For a bounded sequence, use `Gen(n)` of the `Apalache` module. (P59)
- Put the first name of each CONSTANTS and VARIABLES declaration on the line of the keyword. If not, `tools/tla/apalache-types` leaves the block untyped. (P47)
- A tuple of two expressions of one type (`<<sa, sb>>`, `UNCHANGED <<dq, seq>>`) needs a `\* @type: <<T, T>>;` line above its definition, or two conjuncts. If not, Apalache stops with "Annotation required". (P84)

**Values that depend only on constants** (split lengths of a pair, its encoding, a decision table) (P101):

- For TLC, make a table over the constant set: `Tab == [p \in Pairs |-> F(p)]`.
  - Read it with a memo operator that computes directly for a key outside the set. Each TLC cfg swaps it in (`CONSTANT Op <- OpMemo`); the spec's own `Op` stays plain.
  - Compute an entry only under the guard of its use site.
- For Apalache, write each such value as a literal row for each pair (`LitRow(x)`, a CASE over the pairs).
  - Select the rows with an operator without parameters that the Apalache cfgs replace (`CONSTANT LitTables <- Yes`). Fix the other constants in the same cfgs.
  - A constant invariant of the main TLC cfg checks each row against the computation. A control with one changed row must show it FALSE.
