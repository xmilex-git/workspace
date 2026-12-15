# Trace validation

Reached from SKILL.md steps 7 and 8. Shape anchor: `examples/px-error-handoff/` (`traces/`,
`PxErrorHandoffTrace.tla`, the `witness-trace-ok` and `reject-free-before-join` cfgs). The method is
the one of Cirstea, Kuppe, Loillier and Merz, "Validating Traces of Distributed Programs Against TLA+
Specifications" (2024): the run constrains the spec, and TLC asks whether some behavior consumes it.

Every model of code that exists is tied to it by trace validation: an instrumented build of the exact sha records runs the trace spec accepts and a corrupted run it refuses; only a design with no implementation or a pattern example carries `trace-exempt: <reason>` in MAP.md. (P50)

## 1. Instrument a scratch worktree

- A worktree of the exact engine sha, never a peer worktree and never a commit: the instrumentation
  is evidence tooling, thrown away with the worktree.
- One event per action of the refinement map, emitted **inside the step it records** (under the
  same latch, lock or mutex, or right after the atomic), with `seq=` from one global
  `std::atomic<uint64_t>` fetch-add done inside the step, so log order cannot disagree with
  execution order.
- An event for a step that starts another thread (`push_task`, `pthread_create`, a signal) is emitted before that start, or the started thread's first event lands ahead of it. (P32)
- Line format, anywhere in a log line: `TLATRACE seq=<n> a=<Action> p=<process> <field>=<value>...`.
  Log every outcome the spec can match (`err=1`, `page=3`, the chosen index): the fewer values the
  spec has to guess, the smaller its search — the paper's runs with events only exploded where runs
  with events and values finished. Write to a dedicated file in the run's scratch directory
  (`er_log_debug` is compiled out of release and interleaves other text).
- The instrumentation diff only adds lines: before the build `git diff | grep -E '^-[^-]'` prints nothing, and a bulk edit (`sed s/A/B/`) is applied to the added lines only, never to the file. (P78)
- A review traces a build only through log lines compiled into a scratch build of the reviewed sha (TLATRACE events at the model's step sites, the transaction read from a local `tran_index`, one thread's back-to-back events folded into one model step by a converter kept in the spec directory); a CI tarball is not traced through kernel uprobes (`perf probe -x`, `perf record -a`), which panicked the shared host kernel on 2026-12-10 (AGENTS.md). (P97)
- Build optdebug through `cubrid-build` with a dedicated prefix; run through `cubrid-server-control`
  on a claimed port with a per-run `CUBRID_TMP` outside `/tmp` (never sharing `/tmp` adoption sockets);
  stop the server and release the port after. Stop the server before rebuilding its install (a server
  on a rebuilt install leaves a master the wrapper cannot stop). Trace instrumentation and recording
  scripts live in the scratch run directory and are thrown away with the worktree — never committed
  under `tools/fold-v2/harness/` (#739); in map #618, repeatable checks live in `unit_tests/fold` and
  `unit_tests/tla_paths`.

## 2. Record runs that cover the map

Run until every action of the refinement map appears in at least one accepted trace, fault branches
included (inject the error, the interrupt, the concurrent DML or vacuum the fault table models). An
action no run reaches is listed in MAP.md with the reason (crash, for example).

- A trace of a parallel index scan's key-order walker is recorded from a statement the bitmap heap scan cannot take, a GROUP BY the index order skips (`parallel(N)` with `... group by k using index t.ik(+)`), and the worker line of its trace shows `(lookup` and no `heap time ... pages:` line: a key range alone gets the bitmap heap step, whose `lookup_heap_row ()` keeps its page by design, and a forced index with no key range becomes a parallel heap scan. (P91)
- An event that logs a value its step assigns is emitted after the assignment; when the trace check refuses an event, the events after it are read before the spec or the code is blamed: an event placed in front of the assignment logs the old value, and the next events contradict it. (P92)
- A trace file the server holds open is truncated (`: > trace.log`), never deleted, and a per-key dump switch (`CUBRID_TLA_DUMP_KEY`) is off on a server that a checkdb or another whole-index pass reads: a deleted file keeps taking the events unseen, and a dump per scanned key fills the disk. (P75)

## 3. Check

```bash
tools/tla/trace2tla <Module>TraceData OkTrace=<run1.log> [Run2=<run2.log> ...] > <dir>/<Module>TraceData.tla
```

`<Module>Trace.tla` EXTENDS the spec and the data module and adds a cursor `i`:

- `Logged`: `LET e == TraceLog[i + 1]` names an action; that action of process `e.p` fires, its outcome matches `e`'s fields, and `i' = i + 1`.
- `Hidden`: actions the build does not log fire with `UNCHANGED i`; keep the set as small as the instrumentation allows, since each hidden action widens what the trace can match.
- `TraceNotDone == i < Len(TraceLog)`.
- A trace spec whose events do not name the process they are about picks it with CHOOSE among the processes of the event's role and place, preferring the one with the fewest steps of a bounded counter, and leaves open only what the build does not log: TLC builds the SYMMETRY permutation set it is given and stops above 1,000,000 elements (11 processes of one role), and a free `\E` choice per event explodes. (P105)
- A trace spec builds the values an event leaves open from the event's own fields, never by filtering the spec's whole input set per event: under `-coverage` such a filter advances about one event a minute. (P51)
- A corrupted run that reorders events gives them new `seq` numbers in their new order: `tools/tla/trace2tla` orders a log by `seq`, so swapped lines go back into the recorded order and the reject cfg consumes the real run. (P85)
- A recorded run's name on the `tools/tla/trace2tla` command line (`<Name>=<log>`) is never the name of an operator of the spec: the data module defines each run as an operator `<Name>`, and a run called after an action makes TLC refuse the cfg's `TraceLog <- <Name>` substitution. (P86)
- A trace event whose decision depends on data below the model's classes maps to exactly one pair, chosen by the logged decision (the class's first canonical pair when its decision matches, else its second), never to every pair that matches: when two canonical pairs of one class give the same decision, in the head model or in a mutant model, every event of that class matches both and the trace search doubles per event. (P98)
- A scenario that claims it stopped, failed or crashed the code at a named wait or branch proves it with an event the code emits inside that wait or branch, counted in the run's own trace before the fault is applied; a run whose count is 0 did not reach it and is not listed as covering it. (P95)
- An event's place in a structure (a level, an index) is logged from a value stored when the object was set up, never walked from live pointers at the event: at teardown the objects the walk passes are already freed. (P88)
- Every trace cfg runs with `CHECK_DEADLOCK FALSE` (`deadlock-off: trace`): a branch of the unlogged nondeterminism that dead-ends is not a deadlock while another branch consumes the run, and the first unconsumed event is read from TLC's depth line. (P53)
- A trace event the trace spec takes as a stuttering step (`UNCHANGED vars`) is counted against how often the model can take that step, and every outcome of a logged evaluation (skipped too) has its own event: a stutter accepts any number of repeats, so work the code redoes per lookup passes as one step. (P82)
- A witness-trace cfg carries `\* tlc: -difftrace` (tla-check passes that line's options to TLC) and a `\* timeout:` sized to the run: TLC prints the accepted run as its counterexample, every state in full unless told to print only the changed variables. (P80)
- A trace cfg reused on a new recording (a later review round, a rebuilt head) is checked against the recording's counts before it runs: the per-process counts a run reaches (runs flushed per worker, matches per merge) move with how the work splits between workers, so a run over a cfg bound (`MaxFlush`) stops at the depth where that process passes it and reads as a refusal; raise the bound in that cfg, write the new bound and the count that needed it in MAP.md, and rerun. (P103)

| cfg | Expectation | Meaning |
|---|---|---|
| `<Module>Trace.witness-trace-<run>.cfg` | `violation TraceNotDone` | the whole run is a behavior of the spec |
| `<Module>Trace.reject-<case>.cfg` | `pass` | a corrupted run (two events swapped, an event dropped, an outcome flipped) is refused, so the trace spec is not vacuous |

A recorded run the spec refuses is a divergence. TLC's `The depth of the complete state graph search is d` line gives the deepest cursor: with no hidden steps event `d` is the first the spec could not consume (`i` starts at 0 at depth 1); with hidden steps, truncate the log to bisect. Classify the divergence like a counterexample (SKILL.md step 7).

## 4. Reproducing a hole

A TLC counterexample in the correct model is a hole only after a run of the build takes the same steps.

- A hole's runtime reproduction logs the structural events of the counterexample (TLATRACE at the snapshot, alloc, free and fix sites), so a run shows the interleaving happened and not only a wrong answer. (P17)
- Widen a narrow window with an env-gated delay on the scratch worktree (`CUBRID_TLA_<WHAT>_DELAY_MS`, read once, default off) at the step the counterexample waits in.
- A hole whose window is a few instructions wide is reproduced by an injection at the window that waits, polling the shared state, until the counterexample's precondition holds, while the load that creates the precondition runs for the whole bound. (P26)
- An env-gated delay at a shared step holds the racing session too: its statements carry a hint that keeps them off the delayed path, and both sessions' elapsed times are read before a run counts. (P54)
- An injected fault lands on the first matching step, often a cache fill the model does not name: warm the caches before arming, and rerun the injection with the modeled reaction switched off before blaming the modeled step for a crash. (P57)
- A session that must hold a snapshot (to keep vacuum from removing rows) runs `csql --no-auto-commit`.
- A layout the counterexample needs (a merge of the last leaf handed out, a reused page) depends on the load: log the page ids and count only the runs whose events show the layout.
