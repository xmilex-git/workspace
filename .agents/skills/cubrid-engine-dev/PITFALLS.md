# PITFALLS: the cases behind the rules

`### P<n>` holds the cases that paid for the rule marked `(P<n>)`. The rule is only in `SKILL.md`.

### P1 — an early exit keeps a lock
- Case (2026-12-30, PR 9605): the deadlock detector got an early `break` out of a loop over the lock table. The destructor of the iterator is defaulted and does not release the mutex of the entry. The next pass over the same table waited for its own mutex. The author and the design review did not see it by reading. The first live run showed it.

### P2 — a full cache is the normal state
- Case (2026-12-30, PR 9605): a login was refused when the shared memory was near its limit. On a server that runs for a long time, the plan cache fills the memory up to the limit, and eviction makes room. A healthy server would refuse every normal user. The proof of the session passed, because it tested exactly that refusal. Reading the diff showed it.

### P3 — debug-only code runs on the path too
- Case (2026-12-30, PR 9605): an assert forbade allocations on the rollback path. The resource tracker of the debug build allocates there. Three cores in one shell case, only on optdebug.

### P4 — a run without an end, and runs on a head that changes
- Case (2026-12-30, PR 9605): the whole HA suite ran on a head whose 14 cores already asked for a correction (`ctp-run` P29). In the same night, each small correction got its own two builds and two smokes: 49 build logs in nine hours.

### P5 — a term arrives in another form
- Case (2026-12-30, PR 9659): 18 of 20 assumptions were right, but four defects had no assumption that showed them. A MERGE puts a CNF list below an `AND`, and the new code kept only its first term: wrong rows. `rownum <= 1` was a `PT_RANGE` already, so a needless sort stayed. In `rownum <= 3 or a = 5` the code read the first comparison and not `or_next`. The planner passes pointers to terms, and a walk followed `next` into the other terms: a parallel scan lost its merged lists.
- 277 pairs of results were equal while the sort and the parallel mode were lost. CTP cases that print a plan or a trace showed both.
