# PITFALLS — the rules and the runs that produced them

Each `P<n>` is one rule. The **Rule** line is the exact sentence SKILL.md or the reference file named in
**Applies at** carries; keep the two byte-identical (`tools/skills/check-pitfalls-drift.sh
.agents/skills/cubrid-tla`). **Case** is the run or user correction that paid for the rule, compressed
to what a reader needs to recognize the same situation. Sections follow the route in SKILL.md; the
TLAPS rules sit last because that path runs only on an explicit request (P48).

Adding a case: one `Case (YYYY-MM-DD):` line under the rule it confirms, in the session that hit it.
A new rule only when no rule fits — then the sentence goes into the skill in the same commit. Rule
numbers are stable (other skills, ADRs and `tools/tla/*` cite them); a rule folded into another keeps a
line under "Folded" at the end.

## Toolchain

### P1 — tools are judged by tla-check, never by their exit status
- Rule: TLC, Apalache and tlapm run only through `tools/tla/tla-check`, whose verdict is read per cfg and per obligation, never from a tool's exit status.
- Applies at: SKILL.md Toolchain; PROOFS.md
- Case (2026-11-05): the nix JDK behind `tlc` died with `UnsatisfiedLinkError ... java-1.8.0-openjdk/.../libnet.so` because CUBRID shells export Java 8's `LD_LIBRARY_PATH`; `env -u LD_LIBRARY_PATH` through the `~/.local/bin/env` shim printed nothing and exited 0. tla-check runs Java and tlapm through `/usr/bin/env -u LD_LIBRARY_PATH -u JAVA_HOME -u CLASSPATH -u JAVA_TOOL_OPTIONS`.
- Case (2026-11-05, px-error-handoff): `tlapm --toolbox 0 0` exited 0 with two obligations `@!!status:failed`; tla-check now requires proved = `@!!count`.

### P18 — tla-check is replaced, never rewritten in place
- Rule: `tools/tla/tla-check` is changed by writing a new file and renaming it over the old one: bash reads a running script from its open file.
- Applies at: SKILL.md Toolchain
- Case (2026-11-05, parallel scan): an in-place edit while this session's heap run and other sessions' TLAPS runs were executing it; bash re-reads at the byte offset it left, so a size change runs a partial line.

### P29 — stop only your own processes
- Rule: Stop only the processes your own runner started, by the pid it recorded; other sessions run TLC and tlapm on this host.
- Applies at: SKILL.md Toolchain
- Case (2026-11-06, CBRD-24094): `pkill -f` for this session's tlapm killed its own shell, and a `kill` of a pid read from `pgrep -fl` stopped another session's `PxHashJoin_proofs` run, redone from scratch.

### P41 — one toolchain per run
- Rule: A toolchain install during a run invalidates it: `tla-check --prove` fails a run whose proof logs carry different `TLAPM version` lines, and the run is repeated.
- Applies at: PROOFS.md (Running tlapm); enforced by tla-check
- Case (2026-11-06, parallel sort merge queue): the tools link moved from tlapm 1.4.5 to 1.6.0-pre at 01:31 during a 01:12 run; three modules logged 1.4.5 and two `efe4f2d`, `Safe` failed with `ls4 not found`. The rerun on one toolchain proved it.

### P46 — tlapm 1.6.0-pre is the prover
- Rule: Proofs are written and judged on tlapm 1.6.0-pre (`tlapm --version` prints `342a744`, or `efe4f2d` where the toolchain was installed before 2026-12-22); an obligation that times out there is split, never settled by an older log.
- Applies at: PROOFS.md (Running tlapm)
- Case (2026-11-06, PR #8356 review): the user asked "1.6버전으로 하고잇는건알고잇지?"; ADR 0045 records 1.4.5-proved obligations that time out on 1.6 (`ExprProgExec_proofs` 23:87, `PxHeapSnapshot_proofs` 118:5, 196:3).

### P48 — TLAPS only on an explicit request
- Rule: TLAPS runs only when the user's own message asks for a proof ("TLAPS", "증명해줘", "명확히 검증해줘"); a generic "TLA+로 검증", a skill, a ticket or a review step is not that request, and without it no proof module is written and the report says TLAPS 요청 없음.
- Applies at: SKILL.md Toolchain; PROOFS.md; cubrid-pr-review Step 3d; grill-with-tla; enforced by `tla-check --prove`
- Case (2026-11-06, rule review): over 124 tla-check runs tlapm took 26 214 s against 22 866 s for every TLC cfg together (parallel-hash-join alone: 7 proof modules, 11 371 s); 19 of 47 rules existed to get proofs through; every code defect in this file (P13, P14, P27, P43, P44) came from a TLC counterexample or deadlock. The user: "내가 명확히 검증해줘 라고 하지 않는 이상 TLAPS는 빼자". ADR 0046.

### P69 — `--only` takes the cfg name without `.cfg`
- Rule: `tools/tla/tla-check --only` matches cfg names without `.cfg` (`--only 'X'`, `--only 'X.mutant-*'`); `--only 'X.cfg'` matches nothing and prints only the completeness lines.
- Applies at: Toolchain
- Case (2026-11-09, PR 8431 review): `--only 'OvfScanStable.cfg'` ran no cfg and ended `RESULT: PARTIAL` with only the MAP/trace completeness FAILs; `--only 'OvfScanStable'` ran the main cfg.

### P76 — iterate on the touched cfgs, run the whole directory once
- Rule: While a model is iterated, a change reruns only the cfgs it touches (`--only`, one glob per call: a second `--only` replaces the first); the record is the last whole-directory `RESULT: OK` plus, for every module edited after it, a `--only '<Module>*'` run with 0 failed started after that module's last edit (`summary.txt` is written when a run ends, so its sha256 lines do not show what the run read), both run dirs named in MAP.md's `## Result`; the whole directory runs again only when an edited module is one another module EXTENDS or INSTANCEs or `tools/tla/` changed, and a comparison cfg (an option the user did not pick) lists only the claims' invariants, never IndInv.
- Applies at: Toolchain; grill-with-tla rounds
- Case (2026-11-10, CBRD-27993 grill): one whole-directory run took about 15 min (scale 6 min 50 s, four comparison cfgs at main size with IndInv about 5 min 30 s, main 1 min 52 s); it ran six times, several only to refresh MAP.md explanations, and three runs were stopped midway. `--only A --only B` ran B alone. A session-variable cfg started at main size reached 15 M distinct states in 13 min before it was cut to 2 x rows and 1 execution (380 k states, 18 s). The user: "tlaps 까지 하는것도 아닌데 왤캐느림? pitfall 보고 작업한거맞음?"
- Case (2026-11-24, CBRD-28032): the directory's run takes about 4 hours (130 cfgs, `BitmapHash.scale-3h` alone 6,323 s). `BitmapShare.tla` was edited while that run was going; no other module names it, and its 12 cfgs passed in 2 minutes by `--only 'BitmapShare*'`. The old wording asked for the 4-hour run again to re-check six modules whose files had not changed since before that run started (`git log`, mtime). The user: "전체기록을 왜 꼭 해야 해?"
- Case (2026-12-10, CBRD-28247 `ExecLifetime`): the comparison cfgs `b-today` and `a-root-today` (options the user did not pick) passed their claims' invariants, but the whole-directory record run ended `RESULT: FAILED (2)` on `vacuous: never fired: Sweep`, an action only the picked design takes; a comparison cfg carries `\* uncovered-ok: <Action> <reason>` for every action its variant never takes, written before the record run, or the record (22 minutes with Apalache) runs twice.

### P93 — cfg header lines are not written with sed
- Rule: A cfg's header lines (`\* expect:`, `\* timeout:`, `\* uncovered-ok:`) are written with a here-document or an editor, never with `sed`'s `a`/`i` commands: in this host's zsh the backslash is consumed, the line becomes `* timeout: 7200`, and TLC fails that cfg with an unexpected exception at second 0.
- Applies at: Toolchain
- Case (2026-12-07, PR #8943 r2 `ArchiveHold`): `sed -i '1a \\* timeout: 7200'` wrote `* timeout: 7200` into the scale and head-torn cfgs; the whole-directory record run (47 minutes) ended `RESULT: FAILED (3)` with both cfgs at `error rc=255 ... 0s`, and the run had to be repeated.

### P94 — each long check is its own background job
- Rule: Each long `tools/tla/tla-check` run is its own background job of the harness; a group of runs started with `&` inside one Bash call and joined with `wait` ends when the first one ends, and the harness then stops the rest without a result line.
- Applies at: Toolchain
- Case (2026-12-07, PR #8943 r2): four `tla-check --only` groups started as `( ... ) &` and joined with `wait $p1 $p2 $p3 $p4` returned when the main cfg ended (537 s); head-torn (13 M distinct states) and scale-arv (7.4 M) were cut off mid-run with no PASS/FAIL line.

## Step 2 — refinement map

### P77 — the inputs of a reused result come from the code, not the model
- Rule: A reused or cached result's map row lists every code site that produces an input of it — the terms the scan evaluates, a derived table or list it reads, a subquery — enumerated in the code, not taken from the model; before a refusal the change lifts (an empty key, a shape) is dropped, each input class that refusal stopped is named, since a refusal can hide an input the model never had.
- Applies at: SKILL.md step 2; grill-with-tla decisions that lift a refusal
- Case (2026-11-10, CBRD-27993): the model's memoize key is "the outer values the inner reads", and the map row took them from the inner's terms only. Decision D17 (memoize an empty key) lifted develop's `key_cnt == 0` refusal, which had kept a correlated derived table inner (`(select count(*) from cs x where x.pk <= o0.g + 1) d`) out of memoize: its list is rebuilt for every outer row, so `o0.g` is an input no term holds. Every cfg passed; the full CTP returned wrong rows in cbrd_27567, cbrd_27602, cbrd_27657, fderiv1 and 6741. The census assert (D10) walked the same terms and missed it until it also walked the list's producer XASL. develop has the same hole when such an inner also has an outer term (memo on 16/8, off 4/4).

### P11 — every exit path of the protocol is an action
- Rule: Before the model is final, list the callers of every protocol entry point (code-index `callers`) and give each exit path (LIMIT, error, interrupt, reset, the end of a range) an action or a fault-table row.
- Applies at: SKILL.md step 2
- Case (2026-11-05, parallel scan index): every cfg passed before a re-read of `px_scan_index_leaf_page_dispatcher.cpp` found `release_leaf` (5 callers: LIMIT, reset, overflow drain) and `signal_chain_ended` (6 sites), which end the chain while a worker holds the frontier. `W_stop` and the mutant `stop_keeps_chain` were added.

### P43 — a wait's return branches each name their lock
- Rule: Each return branch of a wait is its own row naming the lock it holds on return; a branch that returns unlocked is split at every shared read and write.
- Applies at: SKILL.md step 2
- Case (2026-11-06, CBRD-26425 atomic latch): `pgbuf_timed_sleep`'s TIMEDOUT branch was first modeled like its interrupt branch (one step under the entry lock, page_buffer.c:7397 re-locks). It does not re-lock: it reads `resume_status` at 7420, writes `NO_LATCH` at 7436 and unlocks a lock it does not hold at 7437. Split, it found hole A (CBRD-27739 cause A): a grant between the read and the write leaks fcnt (runtime: `__nusers = 4294967293`, assert at thread_entry.cpp:270).

### P44 — the scope is the change's diff
- Rule: Every function the change's diff touches, and every path between its acquire and release points, has a map row or a fault-table row with the code fact that excludes it; "not covered" is never a report line.
- Applies at: SKILL.md step 2
- Case (2026-11-06, CBRD-26425): the first report listed flush errors, the FLUSH waiter interrupt, the post-flush hand-off, invalidation and `pgbuf_search_hash_chain_no_bcb_lock` as not covered; the user asked why. Modeling them found hole E: `pgbuf_bcb_flush_with_wal` returns on a TDE or DWB error after `pgbuf_bcb_mark_is_flushing` (page_buffer.c:10986, 10998) with FLUSHING set, DIRTY cleared and no FLUSH waiter woken (TLC deadlock at depth 17; optdebug assert on the next unfix).

### P70 — a write into the cached plan outlives the execution
- Rule: A write into a cached plan (an XASL clone's flag or field, reused by later executions and other transactions) is shared state across executions: it gets a map row, the model runs one plan across at least two executions, and a fallback the change takes for one execution is checked not to carry into the next.
- Applies at: SKILL.md step 2
- Case (2026-11-09, PR #8438 H3 fix, `docs/tla/lazy-snapshot/stmt`): the map row for `CountConf` said "still not `COS_LOADED` -> a scan answers" and left out `agg_ptr->flag.agg_optimized = false` (`query_executor.c` `qexec_evaluate_aggregates_optimize`), a write into the cached XASL clone; every claim was about the answer, so TLC passed. The reviewer measured `SELECT COUNT(*)` 300x on 2M rows at 0.23 s on develop and 6.76 s on the PR with 4 writers on another table, still 6.70 s after the writers stopped, until a restart. develop already does this on one path: one REPEATABLE READ execution turns `agl: pk_t_id` into a heap scan for every later READ COMMITTED execution, in a new session too (optdebug develop `2d928e34b`, libcubrid `1e706e05…`).

### P24 — a guard and its access are two steps
- Rule: A guard and the shared-state access it protects are two steps when the code reads them apart; a mutant that survives the coarser step is the signal to split it.
- Applies at: SKILL.md step 2
- Case (2026-11-05, CBRD-27361 runtime-filter): `release_before_drain` survived while `WRow` checked the interrupt and probed the filter in one step; split into `WRow` and `WProbe` (`hjoin_rtf_pass`), the mutant reads the freed filter.
- Case (2026-12-09, PR #8906 r6 `OvcPx`): the merge queue's dispatch (`sort_merge_queue_try_dispatch ()` taking k runs into a free pool context under `qctx->mtx`) and the merge itself (`sort_merge_nruns_queue_cb ()`) were one `PoolMerge` step. The recorded run of a 6-worker ORDER BY has 3 pool merges (4 runs, 2 runs, then the two results), which the one-step model cannot make: it merges 4 and then 3. Split into `Dispatch(p, S)` and `PoolMergeP(p)`, the trace spec accepts the run.

### P13 — when the snapshot is built
- Rule: Model when the MVCC snapshot is built relative to every set the scan collects at open (page bitmap, leaf chain, partition list), per isolation level: under READ COMMITTED the statement's first `logtb_get_mvcc_snapshot` builds it, which may run after open.
- Applies at: MODELING.md (Patterns)
- Case (2026-11-05, parallel scan heap H1): the leader collects the page bitmap at `manager::open`; the first worker's `scan_start_scan` builds the snapshot afterwards (`qexec_execute_query` builds it early only for REPEATABLE READ and up). A transaction committing in between has visible rows on pages outside the bitmap: TLC found it in 17 steps; the probe build returned 5004 rows (4 from a committed 2000-row transaction) in 5 of 5 runs.

### P14 — a VPID is not an identity
- Rule: A page identified by VPID alone is a reuse hole whenever it can be freed and reallocated during the protocol: model the free pool with reuse and check what the code compares besides the VPID (LSA, key range).
- Applies at: MODELING.md (Patterns)
- Case (2026-11-05, parallel scan index H2): descending `fix_prev_leaf` trusted `next_vpid == m_last_leaf_vpid`; the last leaf was merged into its left neighbour, freed and reused by that neighbour's split (`btree_alloc page=13742` right after `btree_merge right=13742`), and the scan skipped 136 keys. The model found it only once the free pool allowed reuse.

### P73 — an excluded field names the check that sees it
- Rule: A field or value class a model leaves out as "checked at runtime" names a runtime check that observes it; a diff of query output does not see a field no reader prints (precision, a compression cache, a length cache).
- Applies at: SKILL.md step 2
- Case (2026-11-09, PR 8398 review `GcBuf` → `GcFields`): GcBuf's MAP.md excluded the accumulator's value fields as "a decision table over value classes, checked at runtime" by a develop-vs-head output diff. A reviewer found `db_string_append` leaving precision `TP_FLOATING_PRECISION_VALUE` where develop leaves the maximum; csql prints no precision, so the diff could not see it. The field model `GcFields` (dev and pr side by side, every field) fails `AccEq` on `ea06eca48` (`mutant-float-prec`) and also found an `oracle_style_empty_string` + parallel scan + `SEPARATOR ''` heap abort (value2 made on heap 0 by the merge, freed by the coordinator).

## Step 3 — fault model

### P27 — a crash state is the code's write
- Rule: A crash fault's intermediate state is the exact page write of the function that performs the first half, read in that function, never the caller's comment.
- Applies at: SKILL.md step 3
- Case (2026-11-06, CBRD-24094 leaf swap): the first crash model followed `btree_replace_first_oid_with_ovfl_oid`'s comment ("swap ... with last object") and two injected crashes recovered cleanly. `btree_record_replace_object` re-inserts in OID order (`btree.c:38577`); with that write the model found H2 (an object above page 2's separator left in page 1), reproduced on the third run.

### P55 — the READ COMMITTED snapshot has a nested-statement fault
- Rule: A model that reads the READ COMMITTED statement snapshot has a fault row for a nested statement (SP SQL from the client) that invalidates and rebuilds it mid-statement (`network_sr.c` `logtb_invalidate_snapshot_data`).
- Applies at: SKILL.md step 3
- Case (2026-11-06, CBRD-27967 design): C2 ("one snapshot per statement") and a worker-side assert built on it were settled in grilling without that row; `select /*+ parallel(4) */ f27967(b.id) ...` (the function runs a SELECT) logged one `snapshot_built` per SP call after `L_open snapshot_valid=1`. The assert was dropped and C2/C4 scoped to statements without a nested statement.

## Step 4 — spec traps

### P5 — PlusCal `define` sees globals only
- Rule: `define` sees globals only: state the properties read is declared as a global variable.
- Applies at: SKILL.md step 4
- Case (2026-11-05, condvar-handoff): the witness predicate read the waiter's local `sleptOnce`; it became a global. (Also: a statement after `if ... goto` needs its own label.)

### P8 — environment processes must be able to end
- Rule: An environment process that loops (the OS, vacuum, a DML stream) must be able to end when the system ends, or TLC reports a false deadlock.
- Applies at: SKILL.md step 4
- Case (2026-11-05, condvar-handoff): the spurious-wakeup process `while TRUE do await sleeping` blocked forever after the waiter finished; "Deadlock reached" on the correct model. It now loops while the waiter is not Done.

### P25 — a loop bound every iteration advances
- Rule: A worker loop is bounded by a counter every iteration advances, never by one only some iterations advance, or TLC reports a false liveness counterexample.
- Applies at: SKILL.md step 4
- Case (2026-11-05, CBRD-27361 runtime-filter): a worker whose filter the sample took off counted no rows, so `rows[w] < MaxRows` never ended its loop and `LeaderFinishes` failed; a per-worker `left` budget fixed it.

### P19 — a cfg holds only simple values
- Rule: A cfg writes only simple values (naturals, strings, model values and sets of them); a negative number, a sequence or a function is a spec operator substituted in the cfg with `Name <- Op`.
- Applies at: SKILL.md step 4
- Case (2026-11-05, CBRD-27819 cmp-dispatch): `CONSTANTS Vals = {-10, -5, 0, 5, 10}` stopped every cfg with `ConfigFileException ... expecting }`; `MaxV = 10` with `Vals == {v \in -MaxV..MaxV : v % 5 = 0}` ran.
- Case (2026-11-09, lazy-snapshot): `Prog = <<"scan", "count">>` in a cfg stopped TLC at the cfg line; `Prog <- ProgScanCount` over a spec operator ran. The Toolbox's generated `MC.tla` uses the same substitution for every non-simple constant.

### P56 — overlapping CASE guards are a choice, not an order
- Rule: An ordered decision is an IF ... ELSE IF chain: a CASE whose guards can hold together is a CHOOSE, and TLC's first-match hides the arm Apalache or Isabelle may take.
- Applies at: SKILL.md step 4
- Case (2026-11-07, CBRD-27430 A3 `FoldBoundary`): `Exit` set the RR-lock mirror with `CASE e = "unilat" -> FALSE [] ... [] k = "hint" -> ~rrMirror`; TLC took the first true arm and every cfg passed, Apalache took the `hint` arm on a victim's exit and violated IndInv. (Specifying Systems 16.1.4 defines CASE as CHOOSE; TLC and TLAPS's SMT back end evaluate it as nested IF, Isabelle as CHOOSE — Merz, tlaplus group 2023.)

### P58 — a variable both assigned and UNCHANGED narrows an action
- Rule: A variable both assigned and listed in UNCHANGED silently narrows the action to where the two agree; after a bulk UNCHANGED edit, check each action that assigns the variable.
- Applies at: SKILL.md step 4
- Case (2026-11-09, map #618 B1a `Handoff`): `latest` added to every UNCHANGED list that named `mFreed` also landed in `SCrash`, which sets `latest' = 0`; the crash then fired only before the first HELLO, the main cfg passed 40 M states, coverage saw `SCrash` fire, and `mutant-cancel-by-db` ran 60 levels without a counterexample. A reachability probe of the counterexample's precondition came back unreachable and bisecting it pointed at `SCrash`.

### P60 — `(*` inside a comment opens a block comment
- Rule: Comments say `COUNT-star`, never `COUNT(*)`: `(*` opens a nested block comment and SANY reports the EOF far below it.
- Applies at: SKILL.md step 4
- Case (2026-11-09, lazy-snapshot): `COUNT(*)` in a header comment and a `\*` line gave "EOF reached, possibly open comment starting around line 468" on a 470-line module.

### P59 — Apalache: no `Seq(_)`, no variable-bounded range
- Rule: Apalache takes no `Seq(_)` and no `a..b` with a non-constant bound: a program is a function over `1..N` with `N` a constant, and a variable-bounded range is written as inequalities over a constant range.
- Applies at: SKILL.md step 4; INDUCTIVE.md
- Case (2026-11-09, lazy-snapshot): Apalache failed in turn on `Prog \in Seq(...)` in ASSUME, on `1..NOps` in ASSUME, on `0..curVer` in `I_hist`, and on an untyped six-boolean tuple in UNCHANGED, before reaching the inductive check. Apalache's known-issues page documents both limits with the same workarounds (`range(a,b) == {x \in Nmin..Nmax : a <= x /\ x <= b}`, `Gen(n)`).

### P47 — a declaration keyword carries its first name
- Rule: Every CONSTANTS and VARIABLES declaration carries its first name on the keyword's line, or `tools/tla/apalache-types` leaves the block untyped.
- Applies at: SKILL.md step 4; INDUCTIVE.md
- Case (2026-11-06, PR #8356 review `PartWalk`): a bare `VARIABLES` line with one commented name per line below failed Apalache with `Expected a type annotation for VARIABLE memoOn` although all 31 `apalache-type` lines were present.


### P84 — a pair of one type is ambiguous to Apalache
- Rule: A tuple of two expressions of one type (`<<sa, sb>>`, `UNCHANGED <<dq, seq>>`) carries a `\* @type: <<T, T>>;` line above its definition or is written as two conjuncts: Apalache cannot tell the pair from a two-element sequence and stops with "Annotation required".
- Applies at: SKILL.md step 4
- Case (2026-11-17, CBRD-27430 B2, five modules in one directory): `StatsKill.apalache-indinv` stopped at `slotVars == <<sa, sb>>` and `ConfigPush` at `okVars == <<okv, okq>>` and `UNCHANGED <<dq, seq>>` (rc=120, "Found 2 matching operator signatures"); a three-element or mixed-type tuple passed. The same run showed `tools/tla/apalache-split` reading the first `IndInv` of any module in the directory; it now reads the cfg's own module first.

### P87 — a call split in two leaves a loop that only counts
- Rule: Two things the code does inside one call are one action when the first puts back a guard the second takes away: split, the action that undoes them fires in between, the two-step loop moves only a ghost counter and the state space has no end; a TLC depth several times the old model's is read as that loop before the run is waited on.
- Applies at: SKILL.md step 4
- Case (2026-11-28, PR #8808 `NlRowpathEntry`): the entry of a join scan ends a run of rows by its state and, in the same call, the batch-deciding entry leaves the run (`plain = false`). Modeled as two steps, `RpBegin` (enabled while `plain`) fired between them, and begin / end repeated with only the ghost counter `rpRunEnds` growing: at `N0 = 5` TLC passed 7 million distinct states at depth 684 after ten minutes and was stopped (the model before the change: depth 60). With the end and the exit as one step the same cfg ended at 1,192,527 distinct states, depth 60, in 114 s.

### P72 — pass a name, not an expression, to a multi-reference parameter
- Rule: An operator whose body reads a parameter more than once takes a name, never a compound expression: the call site binds the expression in a LET and passes the name, because TLC's `-coverage` and Apalache's InlinePass copy the argument per reference, which multiplies through nested calls.
- Applies at: SKILL.md step 4
- Case (2026-11-09, PR 8398 review `GcFields`): `AppStep(..., CutV(x, res, adj, cnt), ...)` with its value parameter read in several branches ran TLC out of heap under `-coverage`, and Apalache's InlinePass ran out of 12 GB on the same calls; `Feed` binding `LET v == CutV(...) IN AppStep(..., v, v, ...)` fixed both.
- Case (2026-12-10, PR 8940 review round 5 `RedoDiffSplit`): a new helper `Rd(img, i)` (reads `i` twice, `img` three times) called as `Rd(u, P(k) + 1)` inside `SplitLen`, which the trace spec reaches through `Sp(log'[nw + 1])`, made every trace cfg run out of 12 GB before its first state while the main cfgs passed; jstack showed `CostModelCreator.preVisit` walking the graph. Binding `LET i == P(k) + 1 IN Rd(u, i)`, `LET sl == SL(x)` in `Sp` and `LET y == log'[nw + 1] IN Sp(y)` at the trace call site brought run1 back to 43,546 states in 170 s. A bisect that swaps in the previous module first tells the model change from the trace data.

## Step 5 — check, then hunt

### P12 — a dead expression needs a code reason or a larger bound
- Rule: A dead expression that maps to code is explained by the code fact that makes it unreachable (`file:line`), or the model grows until it fires; "not reached at these bounds" counts only after a larger bound leaves it dead too.
- Applies at: SKILL.md step 5
- Case (2026-11-05, parallel scan index): `D_saved` (resume from the saved leaf whose LSA is unchanged) never fired; the code reason is `btree.c:24083 btree_set_vpid_previous_vpid` (every split or merge that breaks the link rewrites the leaf's prev link, logged). The reroot branch stayed dead at `WriterOps` 3, 4 and 5; MAP.md names the layout it needs and the bound checked.

### P7 — a liveness counterexample through an unfair lock is an assumption question
- Rule: A liveness counterexample that loops through an unfair lock retake is a fairness assumption to state in MAP.md (and to put to the user when it is a design question), never a reason to weaken the property.
- Applies at: SKILL.md step 5; grill-with-tla
- Case (2026-11-05, condvar-handoff): endless spurious wakeups let the waiter retake the mutex each time, so the signaler's `await ~locked` was enabled only intermittently; the model bounds spurious wakeups (`MaxSpurious`) and MAP.md records the assumption.

### P10 — TLC names a broken refinement by its location
- Rule: A mutant that only the refinement mapping catches is expected as `\* expect: refinement`: TLC reports a broken refinement by location, not by the PROPERTY's name.
- Applies at: SKILL.md (directory); MODELING.md (Refinement); enforced by tla-check
- Case (2026-11-05, parallel scan heap): the `reread_page` mutant only breaks `AbsSpec`; TLC exited 13 with "Action property line 130, col 17 to line 130, col 29 of module PxHeapSnapshot is violated".

### P67 — an extended model re-reads the inherited environment
- Rule: A model extended from another inherits its environment assumptions (the snapshot's objects are never removed); when the extension adds a writer the assumption does not cover (physical deletes of an MVCC-disabled class), restate the assumption for that writer, and read a mutant that passes in under a thousand distinct states as vacuous before reporting it.
- Applies at: SKILL.md step 5
- Case (2026-11-09, PR 8431 review, `OvfScanStable` over `OvfScanResume`): `mutant-no-class-check` (compact an MVCC-disabled class's index) passed in 884 distinct states, because the inherited `Env` never removed an object the scan's snapshot saw, which no snapshot protects without MVCC. With physical deletes allowed the fixed variant showed a loss with no COMPACT step (a develop path), and the class claim was restated as `NoCompactNoMvcc`, which the mutant then violated.
- Case (2026-11-27, CBRD-28426 `MergeUndo`): `mutant-code-dealloc-error` (the engine's order: the right page unfixed before `file_dealloc ()`) passed in 23747 distinct states. The root descent waited for the merger's WRITE latch on "the parent" for every leaf, so no scan could arrive at the next leaf while the merge was undone; in the code that leaf may hang under another parent, and a scan also arrives from the leaf after it. With the descent stopped only for the two leaves merged, the mutant violated `NoFalseError` in 13 steps, and the design still passed (TLC and the Apalache inductive check).

### P68 — liveness in its own cfg
- Rule: A liveness PROPERTY runs in its own cfg at the smallest bound that still reaches the behavior, never beside the invariants and a refinement PROPERTY in the main cfg: the tableau check slows TLC by an order of magnitude or more.
- Applies at: SKILL.md step 4
- Case (2026-11-09, PR 8431 review): the main cfg with `PROPERTY ScanFinishes GuardRefined` ran at about 12 k states/min; without `ScanFinishes` (refinement kept, `VIEW` on) it ran at about 600 k states/min and finished 917,557 distinct states in 545 s, while the separate liveness cfg at the same bound reached 165 k distinct states in 13 minutes.

### P79 — a stuck liveness mutant runs with the deadlock check off
- Rule: A mutant cfg that expects `liveness` and whose failing state has no step carries `CHECK_DEADLOCK FALSE` with its `\* deadlock-off:` line: with the deadlock check on, TLC reports whichever of the deadlock and the liveness failure it reaches first, and that order changes with the host's load.
- Applies at: SKILL.md step 4
- Case (2026-11-11, CBRD-28005): `AsyncRead.mutant-daemon-block-with-staged` (`\* expect: liveness`, a thread sleeping with staged requests) passed as `liveness` in every run (156,584 states, 5 s) until a whole-directory run beside a 16-shard CTP reported `deadlock` after 2,068,739 states and failed the directory. The state the sleeping thread leaves has no step, so it is both. With `CHECK_DEADLOCK FALSE` and a `deadlock-off` line the two block-with-staged mutants report `liveness` every time.

### P74 — a mutant survived by a second protection removes both
- Rule: A mutant that survives because a second code site restores the property removes both protections, and MAP.md names the second site at `file:line`: the claim then holds by either one.
- Applies at: SKILL.md step 5
- Case (2026-11-09, PR 8398 review `GcFields`): `mutant-compress-mid` (compress the accumulator between appends) passed in 56,113 distinct states: `db_string_fix_string_size` remakes the value through `qstr_make_typed_string`, and `db_make_db_char` resets `compressed_size` (dbtype_function.i:1109), so a stale cache never reaches the write. With `FixSize` also keeping the cache the mutant fails `NoStaleWrite`.
- Case (2026-12-16, #728 B5 `DirectConnectFd`): the path tests of `no_stop_recheck` and `old_transfer_before_reg` passed on their mutant builds from `62771feb1f` on: `stop_log_writers ()` waits for an empty registry before `adopt.stop.finished` (`adoption.cpp:3059` at `ce364a1380`), so the session the planted commit registered after the drain held the stop at step 10 and the code left the path. With both patches also removing that wait the two items follow the path to `NoManagerUaf` (12 of 12 steps) and are KILLED.

### P90 — a guard's model mutant follows its code mutant's run
- Rule: In a review, each guard the PR adds also runs as an env-gated code mutant (`CUBRID_TLA_MUTANT`) in the instrumented trace build over the TC and the probes, and the model mutant reproduces the failure that run shows, read from its trace, never an assumed mechanism; a guard whose code mutant changes no result is killed only by a structural claim from the PR's own text, and MAP.md says so.
- Applies at: SKILL.md step 5
- Case (2026-12-05, PR #8891 `BindCopyPosition`): the preset guard (`|| bind_copy` in `pt_preset_hostvar_domain`) was first taken to retype the reduced equality, which would fail every NUMERIC case; as code mutant `presetonly` it left the TC's 8 cases unchanged and failed only the string binds `'1'` with -621, and trace `p14-presetonly` showed why: copies walked before the equality compared their need with the copy-preset INTEGER position and skipped their derived position. The model mutant was written to that mechanism (killed by `CopyReadsWant`). The record guard, the seen guard and the new copyderive branch changed no result as code mutants; claims C2b and C7 from the PR description kill them.

## Step 6 — inductive invariant

### P64 — the safety claims are conjuncts of IndInv
- Rule: Every safety property of the claims is a named conjunct of IndInv, so the inductive check reaches the claims without a proof.
- Applies at: SKILL.md step 6; INDUCTIVE.md
- Case (2026-11-09, rule review): with TLAPS on request only (P48) the link from IndInv to the claims rested on `InvSafe`, which no longer runs by default; Apalache's inductive recipe (IndInit / IndNext / IndProp) and Lamport's note both make `IndInv => Safety` its own condition, trivially met when Safety is a conjunct.

### P62 — the inductive check is iterated by group, from a well-formed IndInv
- Rule: The inductive check is iterated with `tools/tla/apalache-split`, one background job per group of conjuncts, from an IndInv whose first version already holds the well-formedness conjuncts (index fields in range, idle handlers reset, messages in their sender's shape, queues holding only what their phase allows); after a fix only the changed conjuncts rerun, and `tla-check`'s run is the record.
- Applies at: SKILL.md step 6; INDUCTIVE.md
- Case (2026-11-09, map #618 B1a `HandoffInd`): from 04:17 to 08:15 the check went through one single run and four rounds of 7–10 groups; each round was read only after its slowest group ended (48–59 min, while most ended in 7–25), every passed group was rerun, and the 4–7 CTIs per round were mostly well-formedness the first IndInv lacked (an idle handler holding a finished cancel's fields, a HELLO with stray fields, a RESYNC queued behind an unanswered HELLO, a SESSION_END for a session still registered).

### P63 — a conjunct too slow for one run is split by transition
- Rule: A conjunct too slow for one Apalache run is split by transition (`TF=` on apalache-split, `search.transitionFilter` on a part cfg), the parts together covering every transition; a part's timeout is never a pass.
- Applies at: SKILL.md step 6; INDUCTIVE.md
- Case (2026-11-09, map #618 B1a): `Inv22` and `Inv23` (nested quantifiers over wire-queue positions) each timed out at 10 800 s; Inv22's log showed 40 of 76 transitions checked, most in 2–5 min, one over 50 min. `TF='0->0|1->(0|1)'` checked 2 transitions in 81 s; the pair reran as 8 parallel parts (transition index mod 8).

### P89 — an inductive cfg turns the deadlock check off
- Rule: An Apalache inductive cfg carries `--no-deadlock` on its `\* apalache:` line: an IndInv state may have no successor (deadlock freedom is the main TLC cfg's check), and under a part cfg's transition filter a state whose filtered transitions are all disabled ends in Deadlock, which `apalache-split` prints as `CTI` with no `violation1.tla`.
- Applies at: SKILL.md step 6; INDUCTIVE.md
- Case (2026-12-02, CBRD-28426 `PrecompListShare`): `PhaseOK` timed out at 1200 s and was split into 8 transition parts; part 6 (`1->(6|14)`) printed `CTI PhaseOK` and a Python `FileNotFoundError: .itf.json`. Its log read `State 0: state invariant 0 holds`, `Step 1: Transition #14 is disabled`, `Found a deadlock`: no CTI. With `--no-deadlock` the same part passed in 276 s.

### P6 — strengthen IndInv, never the spec
- Rule: A CTI from a state the system cannot reach means IndInv is too weak: strengthen IndInv, never the spec, and keep IndInv in the main cfg's INVARIANTS so TLC confirms the new conjunct on every reachable state.
- Applies at: SKILL.md step 6; INDUCTIVE.md
- Case (2026-11-05, condvar-handoff): the inductive cfg started from `pc[w] = "Done" /\ sleeping` and took `spuriousLeft` to -1; `sleeping => pc[Waiter] = "W_wake"` excluded it.
- Case (2026-11-06, parallel-hash-join): CTIs from a mutant-only label and from `pc[w] = "W_fl" /\ p[w] = NP`; IndInv drops the mutant-only labels and gains `pc[w] = "W_fl" => p[w] < NP`. (Konnov and Merz, tlaplus group 2025: a CTI's pre-state need not be reachable; an unreachable one means the invariant is too weak.)

### P42 — the symbolic inductive check comes first
- Rule: The inductive check is the Apalache cfg; a TLC inductive cfg is written only when IndInv's types do not fit Apalache.
- Applies at: SKILL.md (directory, step 6); INDUCTIVE.md
- Case (2026-11-06, parallel hash join): the 2-worker TLC inductive cfg enumerated 31 072 256 initial states in 15 min (26 under load); Apalache checks CondVarHandoff's IndInv for every `MaxSpurious \in Nat` in 5 s and rejects a weakened IndInv in the same time. With TLAPS on request only, the TLC cfg (up to 1 319 s) became the fallback.

### P52 — Apalache IndInv binds its variables and types its record and tuple operators
- Rule: An Apalache IndInv binds every variable before a conjunct reads it, every operator over a record or tuple carries a `\* @type:` line, and a pair of strings is a record, never a tuple.
- Applies at: INDUCTIVE.md
- Case (2026-11-06, PR #8378 review `StrShare`): `Annotation required ... ((a, a) => Seq(a))` at pair literals, `Cannot apply pr to the argument "cs"` until 22 `@type` lines over six `@typeAlias` records were added, and `borrows' is used before it is assigned` while IndInv read `\A b \in borrows` before binding it.
- Case (2026-11-06, CBRD-27967 `PxHeapRcSnapshot`): `IsInit(r) == r[2] <= NInit` failed Snowcat (`Cannot apply r to the argument 2`) because `r[2]` alone fits a tuple, a sequence and a function; `\* @type: (<<Str, Int>>) => Bool;` on each operator taking a row fixed it.

### P61 — Apalache leaves an out-of-domain application unconstrained
- Rule: Apalache leaves a function applied outside its domain unconstrained: IndInv bounds every field it uses as an index before a conjunct applies it.
- Applies at: INDUCTIVE.md
- Case (2026-11-09, map #618 B1a `HandoffInd`): CTIs at State0 that no action could build — `bCh[dch]` with `dch = 0`, `bCh[x.gen]` with `gen` out of range — until a `FieldsOK` conjunct bounded every index field. `Positions(q) == 1..Len(q)` was refused and `DOMAIN q` needed `\* @type: (Seq($msg)) => Set(Int);`.

### P23 — TLC's INIT IndInv must enumerate
- Rule: TLC enumerates `INIT IndInv` conjunct by conjunct: bind each variable just before the conjuncts that constrain it, write `x \in SUBSET W` (never `x \subseteq W`), keep the constants below the main cfg's, and when the enumeration still does not finish, probe with a randomized `IInit` (`RandomSubset`, `RandomSetOfSubsets`) whose pass is a probe, never the record.
- Applies at: INDUCTIVE.md (TLC fallback)
- Case (2026-11-05, CBRD-27361 page-batch-walk): `TypeOK`-first IndInv spent 7 min on 656 448 initial states and ran past 10 min; rewritten in binding order with the chunk slots zeroed outside a chunk and smaller constants, 4–6 s. RtfLifecycle's `bkeys \subseteq Keys` could not be enumerated at all. Lamport's note ("Using TLC to Check Inductive Invariance", 2018) prescribes the same ordering, the `SUBSET` form, and `Randomization` for the models enumeration cannot reach.

### P71 — Apalache draws record variables with Gen
- Rule: An Apalache IndInit draws a record-valued variable with `Gen` in a `<Module>Ind.tla` that EXTENDS the spec and `Apalache`, and TypeOK states its domain and field ranges as predicates (`DOMAIN dev = Nodes`, `x.p \in 1..MaxP`), never `dev \in [Nodes -> [p: Int, ...]]`: Int fields fail with "set map over an infinite set", and finite field ranges make Apalache enumerate the whole record set.
- Applies at: INDUCTIVE.md
- Case (2026-11-09, PR 8398 review `GcFields`): `dev \in [Nodes -> ValT]` with finite field ranges made Apalache enumerate 207,360,000 records; with `Int` fields it stopped on "Found a set map over an infinite set of CellTFrom(Int)". `GcFieldsInd.tla` with `IndInit == sepv = Gen(1) /\ dev = Gen(2) /\ pr = Gen(2) /\ outv = Gen(2) /\ IndInv` and `ValR` range predicates in TypeOK reached the inductive check (the B1a `HandoffInd` shape).

## Step 7 — counterexamples and holes

### P28 — a stop the capacity checks forbid is a model error
- Rule: A counterexample that stops the scan or buffer where the code's capacity checks forbid it is a model error: derive the stop condition from the code's arithmetic first.
- Applies at: SKILL.md step 7
- Case (2026-11-06, CBRD-27401 scan resume): the model let a key-start iteration stop with no chain object accepted and TLC found a lost row without COMPACT; the runtime attempt stopped before the key (`n_before=0`), because the key-start check reserves the leaf objects plus one overflow page (`btree.c:30774`, `btree.c:29694`).

### P9 — a hole found in the code stays a failing pass cfg
- Rule: A hole confirmed in the code stays a failing `\* expect: pass` cfg, so the directory reports `RESULT: FAILED` until the code is fixed; the candidate fix gets its own cfg, and the code cfg's expectation is never flipped.
- Applies at: SKILL.md step 7; enforced by tla-check (only mutant and witness cfgs may expect an error)
- Case (2026-11-05, parallel scan): `heap/PxHeapScan.cfg` fails `SameAsSnapshot` (H1) and `index/PxIndexLeafDispatch.desc.cfg` fails `StableOnce` (H2); the fixes are `fix-snapshot-before-open.cfg` and `desc-fix.cfg`.

### P17 — a runtime reproduction logs the interleaving
- Rule: A hole's runtime reproduction logs the structural events of the counterexample (TLATRACE at the snapshot, alloc, free and fix sites), so a run shows the interleaving happened and not only a wrong answer.
- Applies at: SKILL.md step 7; TRACE.md
- Case (2026-11-05, parallel scan index H2): of three runs with the same delay one returned a wrong sum; its TLATRACE lines showed `btree_merge left=13744 right=13742`, `btree_alloc page=13742`, `link_trusted last=changed`; the other two runs' layouts never merged the last leaf. statdump counters stayed 0 throughout.
- Case (2026-11-07, CBRD-27430 A5): a SHOW after another session's teardown destroyed the heap returned the right rows on the pre-fix build (freed lea memory stayed readable); a probe logging `init heap=`, `destroy heap=`, `read heap=` with the thread showed four reads after the destroy. A plan-cache key hole showed no wrong answer with `CAST(... AS DATETIMETZ)` (computed per run) but did with the literal `DATETIMETZ '...'` folded at compile.

### P26 — a narrow window waits for its precondition
- Rule: A hole whose window is a few instructions wide is reproduced by an injection at the window that waits, polling the shared state, until the counterexample's precondition holds, while the load that creates the precondition runs for the whole bound.
- Applies at: TRACE.md (Reproducing a hole)
- Case (2026-11-05, CBRD-26425 H1): `pgbuf_lockfree_fix_ro` held its window until the BCB held another page whose latch word equalled the loaded one; with 8 scans of 0.3 s the churn ended long before the page aged out (`matched=0` after 30 s); with two sessions churning for the whole bound it matched in 2 s and the caller asserted in `pgbuf_check_page_ptype`.

### P54 — an env-gated delay holds the racing session too
- Rule: An env-gated delay at a shared step holds the racing session too: its statements carry a hint that keeps them off the delayed path, and both sessions' elapsed times are read before a run counts.
- Applies at: TRACE.md (Reproducing a hole)
- Case (2026-11-06, CBRD-27967): `CUBRID_TLA_PX_OPEN_DELAY_MS=5000` after `scan_open_parallel_heap_scan`; session B's `insert into t select * from src` was itself a parallel heap scan, waited the same 5 s and committed after A ended (`5000 0 1` three times). With `/*+ no_parallel_scan */` in B: `5003 4 0` 3/3.

### P57 — an injected fault lands on the first matching step
- Rule: An injected fault lands on the first matching step, often a cache fill the model does not name: warm the caches before arming, and rerun the injection with the modeled reaction switched off before blaming the modeled step for a crash.
- Applies at: TRACE.md (Reproducing a hole)
- Case (2026-11-09, map #618 A8 `FoldOom`): failing the first client-half AREA allocation hit `tf_disk_to_class` decoding `_db_synonym` and the server asserted in `or_get_int`; the same injection with the callback disabled crashed on the same stack (the decoder ignores the failed allocation — a develop defect). With the class cache warmed by a PRE statement the failure landed in the compile's domain allocation and gave the modeled abort.

## Step 8 — trace validation

### P50 — trace validation is part of every model of code
- Rule: Every model of code that exists is tied to it by trace validation: an instrumented build of the exact sha records runs the trace spec accepts and a corrupted run it refuses; only a design with no implementation or a pattern example carries `trace-exempt: <reason>` in MAP.md.
- Applies at: SKILL.md step 8; TRACE.md; enforced by tla-check
- Case (2026-11-06, PR #8356 CBRD-27866): the per-row partition walk touched a lock only through a re-granted IS_LOCK, yet four recorded runs found three model errors (a re-executed subquery builds a new memo, ANTI re-entered after its row, the first outer row rewound twice) and one behavior the PR did not state (an out-of-range range key walks every partition). The user: "trace validation은 필수로 해서 커밋+푸쉬좀". ADR 0047.

### P32 — emit before you start a thread
- Rule: An event for a step that starts another thread (`push_task`, `pthread_create`, a signal) is emitted before that start, or the started thread's first event lands ahead of it.
- Applies at: TRACE.md
- Case (2026-11-06, parallel sort merge queue): `MDispatch` logged after `try_dispatch` returned; in one run the task's `TMerge` came first and the trace could not be accepted.

### P51 — a trace spec builds its candidates from the event
- Rule: A trace spec builds the values an event leaves open from the event's own fields, never by filtering the spec's whole input set per event: under `-coverage` such a filter advances about one event a minute.
- Applies at: TRACE.md
- Case (2026-11-06, PR #8378 review `str-share`): filtering ~1 800 `CharVals` per Assign and re-reading `TraceLog[i + 1]` in every conjunct reached depth 53 in 4 min over a 600-event run; with `TCols(e)` / `TVals(e)` built from the event (~100 candidates) and `LET e == TraceLog[i + 1]`, the run was accepted in 405 s.
- Case (2026-12-09, PR #8906 r6 `OvcPxTrace`): the hidden dispatch was `\E p \in Pools, S \in SUBSET RunIds : Dispatch(p, S)`; with 7 workers `RunIds` has 14 ids, so TLC listed 16,384 subsets in every state and the 181-event run reached depth 80 in 4 minutes. Drawing `S` from the state's own queue (`SUBSET Queued`) accepted the same run in 19 s.

### P53 — trace cfgs run without the deadlock check
- Rule: Every trace cfg runs with `CHECK_DEADLOCK FALSE` (`deadlock-off: trace`): a branch of the unlogged nondeterminism that dead-ends is not a deadlock while another branch consumes the run, and the first unconsumed event is read from TLC's depth line.
- Applies at: TRACE.md
- Case (2026-11-06, PR #8364 review `bv-last-row`): six booleans chosen in `Init` and logged only by their effects; all five `witness-trace-*` cfgs failed `got=[deadlock] depth=1` on initial states the first event contradicts. With the deadlock check off each run was accepted and the three corrupted runs still refused. The 2024 trace-validation paper gives the general reason: a state with no matching successor may still be matched elsewhere, so the constrained spec is never checked for deadlock.

### P75 — truncate a live trace file, keep key dumps off a checkdb
- Rule: A trace file the server holds open is truncated (`: > trace.log`), never deleted, and a per-key dump switch (`CUBRID_TLA_DUMP_KEY`) is off on a server that a checkdb or another whole-index pass reads: a deleted file keeps taking the events unseen, and a dump per scanned key fills the disk.
- Applies at: TRACE.md
- Case (2026-11-09, PR 8432 review `leafswap-route`): `rm -f trace.log` before a repro left `cub_server` writing to the unlinked inode, so the script's wait for a `Swap` event timed out on an empty file until the server restarted; later `cubrid checkdb -C --check-btree-entries` against a server started with `CUBRID_TLA_DUMP_KEY=1` dumped every key it scanned (1.9 GB in a few minutes) until it was stopped; restarted without the dump variable and run with `-i` naming `dba.t5`, checkdb finished at once.

### P78 — instrumentation only adds lines
- Rule: The instrumentation diff only adds lines: before the build `git diff | grep -E '^-[^-]'` prints nothing, and a bulk edit (`sed s/A/B/`) is applied to the added lines only, never to the file
- Applies at: TRACE.md §1
- Case (2026-11-10, PR 8198 review): to stop the trace calls assigning an MVCCID, `sed s/logtb_get_current_mvccid/logtb_find_current_mvccid/` ran over `locator_sr.c` and also rewrote two engine lines (`mvccid = logtb_get_current_mvccid (thread_p);` in the index delete path); the instrumented server asserted in `btree_mvcc_delete` (`BTREE_MVCC_INFO_IS_DELID_VALID`) on the next DROP TABLE and the master revived it twice, so three scenarios ran against a dead server. Restored the two lines, checked the diff held additions only, rebuilt, re-recorded every run.

### P80 — a witness-trace cfg prints only the changed variables
- Rule: A witness-trace cfg carries `\* tlc: -difftrace` (tla-check passes that line's options to TLC) and a `\* timeout:` sized to the run: TLC prints the accepted run as its counterexample, every state in full unless told to print only the changed variables.
- Applies at: TRACE.md §3; tools/tla/tla-check
- Case (2026-11-11, CBRD-28031 `ReadAheadTrace.witness-trace-ser1`): the spec consumed all 2,417 events of the serial run, then TLC spent 19 minutes printing the 2,418-state counterexample with the whole state each step and the cfg hit the 1200 s limit with no verdict. `tla-check` had no way to pass a TLC option, so it now reads a `\* tlc:` line; with `-difftrace` and `\* timeout: 3600` every trace cfg of the directory finished (ser1 2728 s on the record run, at window 256).

### P81 — a forward-only model cursor needs a code field kept on every return
- Rule: A model variable that only moves forward (a cursor, `ev`) maps to a code field that keeps that position on every return path, the failed search included; a search that leaves no mark when it finds nothing runs again on the next call, which the model never shows.
- Applies at: SKILL.md step 2
- Case (2026-11-11, CBRD-28031 PR #8490, found by the Greptile review): `KeyReadAhead`'s `EvalAhead` evaluates key `ev + 1` and `ev` never moves back; keys with no visible OID are evaluated once like any other. The code's `evaluate_ahead` keeps only `m_ahead_slot`, the slot after the last queued key, so when it found no key to queue (only skipped keys before the leaf's or range's end) it left no mark and every later `read_ahead` evaluated those slots again, once per OID looked up. Every claim still held (results, order, errors, counters), so TLC had nothing to reject, and the hot measurement had no parallel key-filter query: T4 cost 1.13G instructions on develop, 3.34G on the PR. The trace showed it: par2 has 8,837 `WEvalStop` events for 8,837 `WLook`, one stop per lookup where the model stops once per leaf, but the trace spec took `WEvalStop` as `UNCHANGED vars`, and a re-evaluated skipped slot logged no event at all (`WEval` only for a queued key). Fix: `m_ahead_end`.

### P82 — count stutter events, log every evaluation outcome
- Rule: A trace event the trace spec takes as a stuttering step (`UNCHANGED vars`) is counted against how often the model can take that step, and every outcome of a logged evaluation (skipped too) has its own event: a stutter accepts any number of repeats, so work the code redoes per lookup passes as one step.
- Applies at: TRACE.md §3
- Case: see P81 (the same run).

### P83 — a cost claim is a ghost counter with a mutant
- Rule: A claim about work the change saves or must not redo (each key evaluated once, no window for a scan without a heap lookup) is a ghost counter or flag in the model with a mutant that redoes the work: claims over results, order, errors and counters hold when the code does the same work twice, so TLC cannot reject a cost regression they leave out.
- Applies at: SKILL.md step 1
- Case (2026-11-12, CBRD-28031 D10/D11): after P81 the user asked why TLA had not caught the re-evaluation; the model had no claim on how often a key is evaluated. `KeyReadAhead` gained `evals` (C12 `EvalOnce`), `rej` (C13 `NoRejectedEntry`) and `cov`/`windowed` (C14 `NoWindowWithoutLookup`); `mutant-no-stop-mark`, the code before the fix, now fails C12 in 17,249 states, and the worker trace counts every evaluation (`WKey` with the keys it read) so the trace spec checks them too.

### P88 — an event's level comes from a stored value, not from a walk
- Rule: An event's place in a structure (a level, an index) is logged from a value stored when the object was set up, never walked from live pointers at the event: at teardown the objects the walk passes are already freed.
- Applies at: TRACE.md
- Case (2026-11-28, PR #8808 `NlRowpathEntryTrace`): the instrumentation computed a scan's level by walking `nl_batch->outer` up the chain. At the end of an execution the batches are freed from the first scan down, so every `BatchFree` was logged `lvl=1`; the trace spec kept level 2 armed and refused the three-scan run at the next execution's `Arm` (event 688 of 1,309) and the other at event 245 of 635. With the level stored in the batch when it is armed the same runs were accepted. (The same runs logged `state=-4`: `tools/tla/trace2tla` now writes `EXTENDS Integers` into a data module that holds a negative number.)

### P91 — a key-order walker run avoids the bitmap heap scan
- Rule: A trace of a parallel index scan's key-order walker is recorded from a statement the bitmap heap scan cannot take, a GROUP BY the index order skips (`parallel(N)` with `... group by k using index t.ik(+)`), and the worker line of its trace shows `(lookup` and no `heap time ... pages:` line: a key range alone gets the bitmap heap step, whose `lookup_heap_row ()` keeps its page by design, and a forced index with no key range becomes a parallel heap scan.
- Applies at: TRACE.md
- Case (2026-12-06, PR #8960 fix `a8e4ab7302`, `InnerLookupKeepPageTrace`): the walker run `select /*+ parallel(4) */ count(pad) from w where k > 0 using index w.iw_k(+)` logged 20,000 `WRow keep=1 held=<page>`, which C7 refuses; its trace had a second worker line `heap time ..., pages: ...`, the bitmap heap step (CBRD-28032), which keeps its page outside the leaf by design. `where c > 0` with the forced index became a parallel heap scan (no WRow), `order by k` a serial scan (`skip order by: true`). `select k, count(c) from w where k > 0 group by k using index w.iw_k(+)` gave 4 workers with `(lookup` and 20,000 `keep=0 held=0`, accepted.

### P92 — an event that logs an assigned value comes after the assignment
- Rule: An event that logs a value its step assigns is emitted after the assignment; when the trace check refuses an event, the events after it are read before the spec or the code is blamed: an event placed in front of the assignment logs the old value, and the next events contradict it.
- Applies at: TRACE.md
- Case (2026-12-06, PR #8960 fix): the patch script inserted the `from=s_before` PassStart event in front of the `cache_last_fix_page` assignment it records, so every first pass logged `keep=1 cache=0`; `witness-trace-keep` and `-multiset` failed at that event, while the next ILookup kept the page (`now_pg=5505`) and the next ISet already showed `cache=1`. Moved after the assignment, all accepted.

## Step 10 — report

### P45 — verified means run, not written
- Rule: A model is a result only once `tools/tla/tla-check` has run it to `RESULT: OK`; a spec written but not run, or run without a proof the user asked for, is reported as 미완, never as verified.
- Applies at: SKILL.md step 10; cubrid-pr-review Step 3d
- Case (2026-11-06, PR #8356 review): the cfgs were written and the first TLC passes in when the user asked "tla+ 모델링만 하는게 아니라 그걸로 검증까지해야하는건 알고있지?"

### P16 — what a TLAPS proof covers
- Rule: A TLAPS proof of an abstract spec reaches the code-level model only through a refinement PROPERTY TLC checks inside its bounds; the report says per claim what it has.
- Applies at: SKILL.md step 10; PROOFS.md
- Case (2026-11-05, parallel scan): heap C1 is proved on `PxHeapSnapshot` and tied to the latch-level `PxHeapScan` by TLC refinement in 2- and 3-worker cfgs; index C1 and every liveness claim are TLC only.

## TLAPS — only on an explicit request (P48)

### P2 — the temporal conclusion goes through LS4
- Rule: `PTL` steps prove through LS4: keep the INV1 premises as their own theorems and conclude `Spec => []IndInv` from them `BY InitInv, StepInv, PTL DEF Spec`.
- Applies at: PROOFS.md
- Case (2026-11-05): on tlapm 1.4.5 (nixpkgs, no LS4) the QED failed with `Executable "ls4" not found`; on 1.6.0-pre re-linked by nix (`tools/tla/tlapm-next.nix`) it proved. ADR 0045.

### P3 — untyped logic: state the value, and a boolean conjunct is an iff
- Rule: A step states the value the action assigns (`x' = FALSE`, never `~x'`), and a conjunct tying a boolean to a predicate is written `x \in BOOLEAN /\ (x <=> P)`, never `x = (P)`.
- Applies at: PROOFS.md
- Case (2026-11-05, condvar-handoff): `BoolOK'` would not prove from `~sleeping'`; `sleeping' = FALSE` proved it.
- Case (2026-11-06, parallel-hash-join, formerly P34): `freed = (pc[Leader] \in {"L_fallback", "Done"})` failed in InitInv at every stretch although both sides were facts of the step; `freed \in BOOLEAN /\ (freed <=> ...)` proved.

### P4 — SMT cannot mix boolean typing and integers
- Rule: When a typing step times out, split `TypeOK` into a boolean part and an integer part and prove them in separate steps.
- Applies at: PROOFS.md
- Case (2026-11-05, CBRD-27215/27361, condvar-handoff, tlapm 1.4.5): `TBool'` failed until it stood apart from `TRest`; the SMT input encoded `locked = FALSE` as `(not (boolify locked))` with no axiom back to `tla__BOOLEAN`. On 1.6.0-pre the same goal proved at once, so the split is the fallback for a timeout, not a step every TypeOK takes.

### P15 — prove a large IndInv conjunct by conjunct
- Rule: Each conjunct of IndInv beyond `TypeOK` is named (`R_x == ...`) and proved in its own step; one step over the whole conjunction times out.
- Applies at: PROOFS.md
- Case (2026-11-05, parallel scan heap): `RestInv'` as one goal timed out for `ReadPage` and `VacuumPage`; fourteen named conjuncts proved one by one, 278/278.

### P20 — decision tables: literal chains, no poisoned facts
- Rule: A decision table is proved per input as a chain of equalities to record literals (generated), with flags as 0/1 integers, records built instead of `EXCEPT`, and each cited fact free of `CASE`, `\E` and boolean-valued `IF`.
- Applies at: PROOFS.md
- Case (2026-11-05, CBRD-27819 cmp-dispatch): one obligation per (client, site, type pair) with the decision unfolded timed out (34/843 in 1800 s); `BY <2>1` failed while `<2>1` held `inst' = CASE ...`. With 0/1 flags, fresh records and a generated chain, 7652/7652 in 866 s.

### P21 — higher-order library theorems need Isa
- Rule: A library theorem over an operator parameter (`NatInduction`, `SmallestNatural`) applies only through Isabelle: `DEFINE` the predicate, `HIDE DEF` it, cite the theorem with `Isa`.
- Applies at: PROOFS.md
- Case (2026-11-05, tlapm 1.6.0-pre smoke): `\E m \in Nat : Q(m) /\ \A j \in 0 .. m-1 : ~Q(j)` with `Q` hidden proved `BY <2>1, SmallestNatural, Isa`; cited without the hidden predicate it failed. (On 1.4.5 without Isabelle the spec had to be rewritten with `\E s \in S : Least(s, S)`.)

### P22 — a hidden definition under a prime needs its own equality
- Rule: Under `HIDE DEF`, state the equality for the primed term exactly as the goal writes it (`HasAns(cur)' = HasAns(cur)`).
- Applies at: PROOFS.md
- Case (2026-11-05, CBRD-27361 page-batch-walk): `\A p, s : Ans(p, s)' = Ans(p, s)` did not prove `IFront'` for the `Env` and `UNCHANGED` cases; `HasAns(cur)' = HasAns(cur)` stated outright did.

### P31 — split a large proof into modules
- Rule: A proof past about a thousand obligations is split into modules that `EXTEND` a shared base module, each under the 1800 s limit, with the INV1 theorems in the top module.
- Applies at: PROOFS.md
- Case (2026-11-06, parallel sort merge queue): one module of 2850 obligations stopped at 1931 proved after 1800 s although every lemma had proved in partial runs; tlapm proves only the module it is given, so `_base`, `_main`, `_task`, `_disp`, `_tc` and the top module each fit.

### P33 — prove a large action through its branch effects
- Rule: A branching action is proved through an effect step: one `CASE` per branch condition, then each IndInv part from one branch's conjunction with the action left unexpanded.
- Applies at: PROOFS.md
- Case (2026-11-06, parallel-hash-join): with `DEF W_claim` (six branches) unfolded in every part, `IDisp'`, `ICnt'`, `ILocal'` timed out at `--stretch 6`; one `CASE` per branch condition (`failed'[self] = "err"` tells `either` branches apart) proved in one test-module run.

### P35 — parenthesize
- Rule: Parenthesize every primed right side (`uaf' = (uaf \/ freed)`), every `a + b - c` (`-` binds tighter than `+`), and every quantifier followed by more conjuncts on its line.
- Applies at: PROOFS.md
- Case (2026-11-06, parallel-hash-join): `uaf' = uaf \/ freed` parses as `(uaf' = uaf) \/ freed`, and an `IF ... THEN ... ELSE` right side swallowed the `/\ UNCHANGED` after it; every effect step failed until parenthesized.
- Case (2026-11-06, parallel sort merge queue, formerly P30): `Cardinality(Q') = qn + 1 - k` is `qn + (1 - k)` (`-` precedence 11, `+` 10) and did not match the fact `(qn + 1) - k`.
- Case (2026-11-06, parallel sort merge queue, formerly P40): `/\ \A t \in Tasks : tpc[t] \in {...} /\ Q = {} /\ sleeping = FALSE` put `Q = {}` inside the `\A`; a later `AfterStage' => Q' = {}` failed in every prover.

### P36 — Assm states what model values give TLC
- Rule: `Assm` states what a TLC model value gives for free: a constant set is nonempty, and a sentinel is not one of its members.
- Applies at: PROOFS.md
- Case (2026-11-06, parallel-hash-join): `(pc[Leader] = "L_push" <=> pushed # Workers)` is false for `Workers = {}`, and `w # owner => mb[w] \in {-1, 0}` with `owner = "none"` needs `"none" \notin Workers`; both held in TLC only because the cfg's workers are model values.

### P37 — iterate a failing step in a test module
- Rule: A failing obligation is fixed in a test module that `EXTEND`s the spec and states only that step, then the whole proof reruns once.
- Applies at: PROOFS.md
- Case (2026-11-06, parallel-hash-join): three whole-module reruns of ~1850 obligations ran 3000, 3000 and 2028 s (timeouts, another session's stop); the `W_claim` effect proved in one run of `T EXTENDS PxHashJoin` holding that step alone. (Merz, tlaplus group: long batch proofs flake on timeout handling in parallel checking.)

### P38 — an integer comparison needs its type in scope
- Rule: A step comparing a variable with `<` or `<=` has that variable's type in scope (`USE np \in 0..MaxP` per lemma); structural assumptions stay out of the module's global `USE`.
- Applies at: PROOFS.md
- Case (2026-11-06, CBRD-24094 `OvfOrder_proofs`): stuck at 858/930 even at `--stretch 12`; `r < np BY r1 = r, r2 <= np` timed out because `np`'s type lived in the folded `IndInv`, and a global `USE AssmO` stalled Z3 on unrelated steps. Per-lemma type facts and `AssmO` cited only where needed: 1257/1257 in 54 s.

### P39 — a large proof module needs `--workers`
- Rule: `tools/tla/tla-check --workers` is sized to the free cores for a module of more than a few hundred obligations, and a module that needs longer carries a `\* timeout: <seconds>` line.
- Applies at: PROOFS.md
- Case (2026-11-06, CBRD-27361 page-batch-walk): `PageBatchWalk_proofs` (3673 obligations) at the default 4 threads was 26 min into its limit when stopped; at 16 threads it had taken 31 min; at `--workers 24` under load average 93 the 1800 s limit cut it at 1737 proved, so the file carries `\* timeout: 7200`.

### P49 — a crashed tlapm run proves nothing
- Rule: A tlapm run ending `rc=3` with obligations "to be proved" crashed: read the `Error:` line; a double prime (`Exp(outer'[x])'`) and `Lemma!n` over an ASSUME/PROVE lemma crash 1.6.
- Applies at: PROOFS.md
- Case (2026-11-06, PR #8356 `PartWalk_proofs`): a `SUFFICES` with `Exp(outer'[x])'` turned a 439-obligation run into `rc=3` (`e_levels.ml line 502 Assertion failed`); `(Exp(outer[x]))'` proved all 439. `ORFacts!1` stopped parsing with `Cannot resolve !4`; an operator for the lemma's conclusion cited with `DEF` proved 735/735.

### P65 — a proof starts after the fix is decided, scoped to the changed claims
- Rule: A proof starts only after the fix is decided, and for a model past about thirty variables it proves the claims the change touches on an abstract spec that the code-level model refines by a TLC PROPERTY, not every claim on the whole model.
- Applies at: PROOFS.md
- Case (2026-11-09, lazy-snapshot `LazySnapshot`: 51 variables, 36 IndInv conjuncts, 35 actions): the proof of a candidate H3 fix (statistics stored in each history entry) reached 4716/4993 and was dropped when the fix became a version check; the decided fix's module grew to 15337 obligations, one full run took over an hour at load average 96, its first run failed 161 writer-action steps, and the user stopped the proof, leaving TLC, Apalache and trace validation as the record. Only C3 changed; the same model's px-heap-coverage sibling (about 20 variables) proved 1613/1613 in 16 minutes.

### P66 — a generated per-action proof cites only what the step reads
- Rule: A generated per-action proof states each changed variable's type and the action's effect facts as numbered steps and cites only those the step reads, never `DEF IndInv, TypeOK` with every conjunct, and is tried on a few lemmas (an action that writes shared history, the fix's own actions) before the whole module runs.
- Applies at: PROOFS.md
- Case (2026-11-09, lazy-snapshot): a generator citing the whole IndInv and TypeOK in every step failed 1119 of 4692 obligations on SMT internal timeouts in a 99-minute run, and its frame steps without `IndInv` in the DEF list failed even for conjuncts the action leaves alone; with per-variable type steps and narrow citation a 9-lemma trial proved 4630/4656, then 4097/4103 after hand case splits (the reader's entry is or is not the one a commit starts; history monotonicity at `v2 = curVer + 1`).

### P85 — a reordered reject run needs renumbered `seq`
- Rule: A corrupted run that reorders events gives them new `seq` numbers in their new order: `tools/tla/trace2tla` orders a log by `seq`, so swapped lines go back into the recorded order and the reject cfg consumes the real run.
- Applies at: TRACE.md
- Case (2026-11-24, PR #8663 `SpillFoldTrace`): `reject-link-before-split` swapped the `SplitLeft` line with the first `Link` line and kept their `seq` values; `trace2tla` put them back in order, and the reject cfg ended `violation TraceNotDone` (the real run accepted, 2955 states) instead of a pass. With `seq` renumbered after the swap it refused the run at depth 1608.
- Case (2026-12-14, PR #9157 r2 `PxDptrHashJoinTrace`): `reject-attach-before-build` and `reject-retire-before-merge` were rebuilt by moving lines of `ok2.log` without touching `seq`; both cfgs accepted the real run (483313 states, the same as `witness-trace-ok`). Swapping the event payloads between the `seq` slots made them refuse at depth 6 and 306.

### P86 — a recorded run is not named after an action
- Rule: A recorded run's name on the `tools/tla/trace2tla` command line (`<Name>=<log>`) is never the name of an operator of the spec: the data module defines each run as an operator `<Name>`, and a run called after an action makes TLC refuse the cfg's `TraceLog <- <Name>` substitution.
- Applies at: TRACE.md
- Case (2026-11-26, CBRD-27430-B4 `DomainCacheTrace`): the run of a kept session that expires was recorded as `expire`, so the data module got an operator `Expire` beside the model's action `Expire(s)`; `witness-trace-expire` ended with "The configuration file substitutes for TraceLog with Expire of different number of arguments" (rc 151) before reading an event. Renamed `kept-expire` (`KeptExpire`), the cfg accepted the run (50 states).

### P95 — a wait the scenario names is proved by an event inside it
- Rule: A scenario that claims it stopped, failed or crashed the code at a named wait or branch proves it with an event the code emits inside that wait or branch, counted in the run's own trace before the fault is applied; a run whose count is 0 did not reach it and is not listed as covering it.
- Applies at: TRACE.md
- Case (2026-12-08, CBRD-27430-U3 `ApplyOwnerTrace`, workspace #669): the "stop while the owner record is another peer's" scenario wrote a foreign owner record, started the applier and stopped it 5 s later; the stop ended in 0.09 s and the row was reported as covered. The applier asks for the record only when it applies its first commit, and no transaction came in that window: the trace held 0 `LockCheck r=refused` events in both recorded runs. With a commit on the master before the stop (3 refusals in the trace), the stop took 15.4 s and the optdebug server aborted at `la_apply_repl_log`'s `assert_release (error == NO_ERROR)`: the wait returned the stop's error and the caller applied the transaction without the record.

### P96 — an environment action runs only where a claim reads what it writes
- Rule: A nondeterministic environment action (a cache invalidation, a thread-pointer swap, a DML stream) is enabled only in the configurations whose claims read the state it writes, and the fault table names, for each configuration it is left out of, why no claim there reads that state: enabled everywhere, it multiplies states no property looks at and the scale cfg does not finish.
- Applies at: Step 4 (Spec and cfgs); Step 3 (Fault model)
- Case (2026-12-08, PR #8968 review `PxCloneSource`): the cache invalidation process D (`xcache_drop_all ()` marks) and the main thread's partition-pointer swap were enabled for both query kinds, although only a cached query's workers fix entries and only a one-shot query's workers read the pointer. The main cfg had 734,231 distinct states and `scale-3-workers` was stopped after 26 minutes at 21.7 M generated states. Gated by `kind`, with the reason in the fault table, the main cfg fell to 304,710 states and the scale cfg passed in 167 s (4,033,446 states); every mutant was still killed.

### P97 — traces come from an instrumented scratch build or from uprobes on the head tarball, the transaction from a local
- Rule: A review traces a build through log lines compiled into a scratch build of the reviewed sha (TLATRACE events at the model's step sites) or through uprobes on the head's gha-ci optdebug tarball (`perf probe -x` at the same sites); either way the transaction is read from a local `tran_index`, never `thread_p->tran_index`, and one thread's back-to-back events are folded into one model step by a converter kept in the spec directory.
- Applies at: TRACE.md
- Case (2026-12-08, PR #8985 review `SubListCacheTrace`): the reviewed head had a gha-ci optdebug tarball, so the runs were recorded on it with 9 uprobes instead of a rebuilt scratch worktree. `thread_p->tran_index` failed with "thread_p is not a data structure nor a union"; the locals `tran_index` at `qfile_lookup_list_cache_entry:122`, `qfile_update_list_cache_entry:69/179` and `qfile_end_use_of_list_cache_entry:38` worked, and `marker` had to come from a second probe at the function entry. The thread id was no transaction: session A's server thread also served session C's INSERT. `tools/perf2tlatrace.py` grouped each thread's runs of end events into `EndLents`/`EndQ`/`CommitInv`; the race run (9 events) and the six-subquery run (40 events) were accepted and the run without C's invalidation refused.
- Case (2026-12-10): the host kernel (6.9.4-1.el8.elrepo, one kernel for every container of 6.2) panicked at 14:54:13 with a NULL dereference in `uprobe_dispatcher` (`uprobe_notify_resume`, `perf_trace_add` on the stack) while a csql hit a uprobe; every container stopped until a manual reboot 82 minutes later. The panicking csql most likely belonged to another team member's container (its debug csql cored six times from 14:52 to 14:54:13); our own runs at that time used `perf record` without probes, but this skill had prescribed uprobes and our reviews used them on 12-07 and 12-08 (PR 8906 r3/r4, PR 8985). The user asked for a guard against a recurrence.
- Case (2026-12-18): the user lifted the ban ("UPROBE 이제 써도 상관없어 규칙고쳐"); the guard hook and the AGENTS.md line were removed, and uprobes on the head tarball are a trace source again.

### P98 — a trace event that matched two pairs doubled the search
- Rule: A trace event whose decision depends on data below the model's classes maps to exactly one pair, chosen by the logged decision (the class's first canonical pair when its decision matches, else its second), never to every pair that matches: when two canonical pairs of one class give the same decision, in the head model or in a mutant model, every event of that class matches both and the trace search doubles per event.
- Applies at: TRACE.md
- Case (2026-12-08, PR #8940 r2 `RedoDiffBodyTrace`): the head chose the body-to-body XOR by counting the bytes, so an eligible class needed a canonical pair that aligns (`CanonB`, body `<<2, 3, 2, 3>>`) beside one that keeps `log_diff` (`Canon`, body `<<1, 0>>`). Added for every class, `CanonB` gave the 24 -> 24 records two matching pairs with the same decision; `reject-al` ran at 34,000 states a minute with its queue still growing after 12 minutes (240,035 distinct states). Restricted to pairs of different header lengths, `witness-trace-run1` was accepted in 166 s (43,540 states), but under `Mutant = "always_body"` both pairs of an eligible class align and `witness-trace-mut-always-body` had 482,902 distinct states after 30 minutes; with `EvPair` picking one pair by the logged decision it was accepted at once.
- Source: PR 8940 r2 review

### P99 — a model code of 0 read as a zero word
- Rule: A cost claim's size metric counts a unit the code stores raw as the code counts it, never by the value the model's encoding gives that unit: a model that codes a record type or a flag as 0 reads a raw header word as a zero word, and a writer that counts raw units whatever they hold then fails the claim on a pair no real record has.
- Applies at: Step 4 (Spec and cfgs)
- Case (2026-12-08, PR #8940 r2 `RedoDiffBody`): the size metric of C3 and C5 was the number of nonzero model units, and the model codes `REC_HOME` as 0 and the shortest header flag as 0. With the head's writer, which counts the type and header units a body-to-body XOR leaves raw as left whatever they hold, the record run failed `Shrinks` on `P8` (header shrinks, same body): `log_diff` stored 2 nonzero units against 0 body to body, only because the redo's raw type and flag units were 0. A real record's first word holds the type, the representation id and the flags. Counting raw header units as nonzero only on the body-to-body side (`NZH`), the main cfg passed but `claim-ac2-all-pairs` then failed `NoGrowth` on a pair whose `log_diff` left two redo header units coded 0 past the end of the undo; counted on both sides (`NZL` for `log_diff`), every claim cfg passed (all pairs: 7,467,146 states) and every mutant was still killed.
- Source: PR 8940 r2 review

### P100 — a guard mutant that survived only the small pairs
- Rule: A guard mutant of a model whose writer gains a data-dependent choice in front of the guard is rerun on every pair of the image table before it is called surviving: the choice may keep every hand-picked pair that reaches the guard on the old path, so the mutant passes on the small pair set and dies on all pairs. One that passes on all pairs is next run on a hand-picked pair that reaches its branch, since a branch behind a length threshold above the table's images is reached by no table pair; only one that passes there too has stopped deciding anything, and the report says so with the inequality that shows it.
- Applies at: Step 4 (Spec and cfgs), Step 6 (mutants)
- Case (2026-12-08, PR #8940 r2 `RedoDiffBody`): round 2's head chooses body to body only when it leaves fewer units. On SmallPairs the only aligned pair became `P1`, whose undo flag is 0, and the relocation pairs `P6`, `P7` kept `log_diff`, so `mutant-xor-header` (the XOR leaves flag 0 as it is) and `mutant-no-type-check` passed with 4,459,898 states each. On all 119 images they were killed (`NoBadRcv`, `AlignedIffEligible`). `mutant-no-len-check` and `mutant-no-hdr-len-check` passed on all pairs too: an image shorter than its header gets `LeftBody > r.n >= LeftFirst`, equal offsets give `LeftBody - LeftFirst` = header units minus differing header units >= 0, so neither check decides an encoding any more; both were removed with that reason in MAP.md.
- Case (2026-12-09, PR #8940 r3 `RedoDiffSplit`): `mutant-tie-middle` (a tie of the probes takes the middle) ran on PairSet "all" per this rule and passed with 7,467,146 states: a probe needs a body of 3 units before the tail in both images (`PMin`), and the table's bodies of 3 units end with the same unit, so no pair of the 119 images reached the probe. A pair whose 8 probes tie (`P15`) killed it on SmallPairs in 15 s (`MiddleRule`).
- Source: PR 8940 r2 review, r3 review

### P101 — per-pair values recomputed in every state
- Rule: A value the spec derives from constants alone (a pair's split lengths, its encoding, a decision table) is, for TLC, a table over its constant set, `Tab == [p \in Pairs |-> F(p)]`, read by a memo operator with the direct computation as the fallback for a key outside the set, which every TLC cfg swaps in (`CONSTANT Op <- OpMemo`) while the spec's own `Op` stays plain: TLC evaluates a constant-level definition once, while an operator applied to a state's fields runs again in every state, action and invariant, and Apalache inlines every operator at each use, so a table inside a much-used operator exhausts its heap before any SMT query. For Apalache, every such value the actions and invariants read (a decode verdict included) is written out as a literal row per pair of the constant set its records are drawn from (`LitRow(x)`, a CASE over the pairs), chosen by a nullary operator the Apalache cfgs replace (`CONSTANT LitTables <- Yes`) with the other constants fixed in the same cfgs, which Apalache folds before the encoding (it refuses replacing an operator that has parameters); a constant invariant of the main TLC cfg checks each row against the computation, and a control with one row changed shows it FALSE. An entry is computed only under the guard its use site has, or filling the table for every key can index outside an image.
- Applies at: Step 4 (Spec and cfgs)
- Case (2026-12-08, PR #8940 r3 `RedoDiffSplit`): the split lengths (`SplitLen`: the backward count as a set filter, 8 probes counted twice) and the split and `log_diff` encodings were operators on each record's images, so every state re-ran them for each record in each invariant and read. The main cfg (14 pairs, MaxRecs 2) ran at 150,000 to 270,000 distinct states a minute on a host at load 48 to 66 and was stopped by its 1,800 s timeout at 4.7 million states, depth 13, queue still growing. With `SLTab` and `EncTab` over `Pairs` (the split entry guarded by `SplitOK`, as `Sp` guards it at the use; the pair definitions moved above the writer, since a table is defined after its set) it ran at about 900,000 a minute and passed with 7,221,494 states, depth 16, in 681 s; the trace's long canonical pairs, outside `Pairs`, take the fallback. The record run then failed Apalache: with the tables inside `SL` and `Enc`, all three IndInv groups ran out of a 6 GB heap in InlinePass within 5 minutes, while the plain model passed InlinePass in seconds; the spec went back to plain `SL` and `Enc`, with `SLMemo` and `EncMemo` swapped in by the 42 TLC cfgs.
- Case (2026-12-09, PR #8940 r3, continued): with plain `SL` and `Enc`, the three IndInv groups spent 9 minutes encoding step 0 and had not finished its first SMT query at 5,400 s (host load 75 to 84). With the constants fixed in the Apalache cfgs and `SL`, `Eligible` and `MiddleSpec` reading `LitRow` (the three core pairs), step 0 passed in 4 minutes and each group ran out of a 6 GB heap translating `Read`, whose `Decode` computes a split of a split on the symbolic record; with `Read` taking `LitDecOK` (a core pair's record decodes to its redo unless the old binary reads a split record) the groups passed in 527, 467 and 762 s with a 12 GB heap. `LitOK` passed in the main cfg and was FALSE with `LitDecOK` replaced by TRUE and with `PMin` by 4. Apalache's cfg reader refused `F <- G` for a one-parameter `G` ("Met a replacement F <- G, where G is an operator of 1 parameters"), and folded a nullary replacement and `CONSTANTS Mode = "a"`: a toy with `Cardinality(Nat)` in the branch they cut passed, and failed with `Mode = "b"`.
- Source: PR 8940 r3 review

### P102 — a verified model stays in docs/tla; the change ends with TCs, not path tests
- Rule: A verified model of our change stays in `docs/tla/<key>/` as its evidence, with its TLC, Apalache and trace-validation results; the change itself ends with CTP testcases (`cubrid-tc-author`), plus `unit_tests/fold` items in the CAS fold map #618 (cubrid-unit-test P9). No engine PR carries TLA+ path tests (retired 2026-12-20); the path-test lines of older MAP.md files are history.
- Applies at: SKILL.md 10. Record and report
- Case (2026-12-10, #698): the user, "tla 스펙도 같이 unit test화하고 tla 만들면 unittest도 추가하게 스킬도 고쳐", and for reviews
  "남의 PR에는 하지마". Pilot `docs/tla/CBRD-27430-slot`: 23 path items in the fork's `unit_tests/tla_paths/` (local
  branch `ws698-slot-unit`); the paths found two places where the model is more permissive than the code (a
  releaser starting its next request before its own give; an interrupt taking back a handed slot), which TLC alone
  could not show.
- Case (2026-12-10, CBRD-28805): the orchestrator told the bitmap heap step session to port the path-test framework into the public engine PR and write path tests for its BitmapCopy spec; the user: "그 cas fold 같이 큰 일이 아니면 tla - unittest 만들지마. 그냥 tc 만들고 끝내. 적어둬."
- Case (2026-12-20, PR 7837): the fold PR carried `unit_tests/tla_paths` at 1,354 files and +1,531,585 lines; the user: "PR 7837 << 이거 왜 tla path 까지 테스트로 올라가있냐? 무슨 200만줄을 추가해? 다지워. 필요한 테스트만 남겨". Path tests, `tools/tla/mutant-paths` and `tools/tla/tla2path` were retired; the models, their mutants and witnesses on the spec, and trace validation stay (cubrid-unit-test P9).

### P103 — a reused trace cfg's bound under a new recording
- Rule: A trace cfg reused on a new recording (a later review round, a rebuilt head) is checked against the recording's counts before it runs: the per-process counts a run reaches (runs flushed per worker, matches per merge) move with how the work splits between workers, so a run over a cfg bound (`MaxFlush`) stops at the depth where that process passes it and reads as a refusal; raise the bound in that cfg, write the new bound and the count that needed it in MAP.md, and rerun.
- Applies at: TRACE.md 3. Check
- Case (2026-12-10, PR #8906 r9 `OvcPxTrace`): the r8 model copy's `witness-trace-nkoff` cfg (`MaxFlush = 40`) checked the `order by lp` run re-recorded on ebf58b8f0a's debug tarball. Worker 6 flushed 44 runs in that recording (r8's largest was 32 for any worker), so TLC stopped at depth 158 of 181 events and tla-check printed `RESULT: FAILED (1)` with `got=[pass]`, though the increment touched no leader/worker state. With `MaxFlush = 48` in that cfg alone the run was accepted.
- Source: PR 8906 r9 review

## Folded

- P30 (`-` binds tighter than `+`) and P40 (a quantifier swallows later conjuncts) → P35.
- P34 (a boolean conjunct is an iff) → P3.

## Sources outside this repo

- Lamport, "Using TLC to Check Inductive Invariance" (2018): the three INV1 conditions, conjunct ordering for `INIT Inv`, `Randomization` — P23, P64.
- Apalache docs, "Running the Tool" (IndInit / IndNext / IndProp, `--cinit`), "Tuning" (`search.transitionFilter`, `search.invariantFilter`, `search.invariant.mode`, `z3.sat.threads`), "Known issues" (`a..b`, `Seq`) — P59, P63, P64.
- Cirstea, Kuppe, Loillier, Merz, "Validating Traces of Distributed Programs Against TLA+ Specifications" (2024) and `tlaplus/Examples` `EWD998ChanTrace` — TRACE.md shape, P51, P53.
- tlaplus Google group: CASE semantics (Merz, 2023) — P56; CTI pre-states (Konnov, Merz, 2025) — P6; reproducible TLAPS proofs (backend + timeout pinning) — PROOFS.md.

### P104 — seventeen Apalache JVMs at once took the shared host's memory
- Rule: Every TLC and Apalache JVM of `tla-check` and `apalache-split` runs through `tools/tla/jvm-slot`, which holds one of `TLA_JVM_SLOTS` (default 6) host-wide slots, so parallel cfgs, split parts and other sessions' runs queue instead of starting at once; the slot count is never raised and the slot wrapper is never bypassed to finish sooner — the host's memory is shared with every container of 6.2.
- Applies at: Apalache inductive check
- Case (2026-12-11, PR #8940 r8 review): the IndInv timed out, was split into 4 groups and then 12+ transition parts all launched at once (`TMO=1200`, `-Xmx6g` each, plus Z3), and the record run then started its 17 `apalache-*.cfg` in the background together (`-Xmx8g` each) beside TLC. sar on the host: kbavail 155 GB at 19:00, 65 GB at 19:30, 47 GB at 19:40 (non-cache use ~190 GB), back to 161 GB at 19:50 when the Apalache runs ended. The user: "오후 7시반경에 메모리 170기가를 썼는데 그때 뭐했는지 보고 재발안하게 처리좀".
- Source: the user, to the orchestrator session

### P105 — a trace spec that chose the event's process freely, or by SYMMETRY over 11 users
- Rule: A trace spec whose events do not name the process they are about picks it with CHOOSE among the processes of the event's role and place, preferring the one with the fewest steps of a bounded counter, and leaves open only what the build does not log: TLC builds the SYMMETRY permutation set it is given and stops above 1,000,000 elements (11 processes of one role), and a free `\E` choice per event explodes.
- Applies at: Trace validation
- Case (2026-12-14, #671 DbaReserve): the build's seat events (`Admit`, `Login`, `Rel`) carry no connection identity, so `DbaReserveTrace` chose the connection with `\E x \in Conns`. With 11 users (max_clients=10 holders) and `SYMMETRY Permutations(Users) \cup ...`, TLC stopped with `Attempted to construct a set with too many elements (>1000000)`; with the users cut in halves (720 + 120 permutations) TLC sat at "Starting..." for 17 minutes; with no symmetry a 20-event prefix reached 1.9M distinct states at depth 13 and timed out. `Pick(S) == CHOOSE x \in S : \A y \in S : rounds[x] <= rounds[y]` over the idle or holding connections of the event's role (branching only on what the run does not show: a reserve connection's DBA membership, a release before or after its login) accepted the 76-event run in 806 distinct states and refused the 3 corrupted runs at their events. A plain `CHOOSE x \in S : TRUE` first refused the real run at event 24: it reused one user until its `MaxRounds` ran out.
