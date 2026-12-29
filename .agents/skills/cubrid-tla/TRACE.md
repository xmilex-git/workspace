# Trace validation

Steps 7 and 8 of `SKILL.md` lead here. Example: `examples/px-error-handoff/` (`traces/`, `PxErrorHandoffTrace.tla`, the cfgs `witness-trace-ok` and `reject-free-before-join`). The run constrains the spec, and TLC asks whether some behavior consumes it (Cirstea, Kuppe, Loillier and Merz, 2024).

## 1. Instrument a scratch worktree

- Record on the final code, one time (step 8 of `SKILL.md`). Until then, the model and its mutants give the feedback.
- Use a worktree of the exact engine sha, never the worktree of another session. Never commit the instrumentation or the recording scripts.
- Emit one event for each action of the map, **inside the step** (under the same latch, lock or mutex, or directly after the atomic). `seq=` comes from one global `std::atomic<uint64_t>` fetch-add inside the step.
- Emit the event of a step that starts another thread (`push_task`, `pthread_create`, a signal) before that start. (P32)
- Emit an event that logs an assigned value after the assignment. When the check refuses an event, first read the events after it. (P92)
- Line format: `TLATRACE seq=<n> a=<Action> p=<process> <field>=<value>...`. Log each outcome that the spec can match (`err=1`, `page=3`): fewer guesses make a smaller search. Write to a file of its own in the scratch directory, not to `er_log_debug`.
- Log the place of an event in a structure (a level, an index) from a value that was stored at setup, never from live pointers. (P88)
- Give each outcome of a logged evaluation its own event, also "skipped". (P82)
- Read the transaction from a local `tran_index`, never from `thread_p->tran_index`. (P97)
- The diff only adds lines: `git diff | grep -E '^-[^-]'` prints nothing. Apply a bulk edit to the added lines only. (P78)
- In a review, use a scratch build of the reviewed sha, or uprobes on the head's gha-ci optdebug tarball (`perf probe -x` at the same sites). A converter in the spec directory folds consecutive events of one thread into one model step. (P97)
- Build optdebug through `cubrid-build` with its own prefix. Run through `cubrid-server-control` on a claimed port, with a `CUBRID_TMP` for each run outside `/tmp`. Stop the server before you build its install again.

## 2. Record runs that cover the map

Record until each action of the map is in an accepted trace, fault branches included: inject the error, the interrupt, the DML or the vacuum. List an action that no run reaches in MAP.md with the reason.

- A scenario can claim that it stopped or crashed the code at a named wait or branch. Prove it with an event from inside that place. Count it in the trace of the run before you apply the fault. With a count of 0, the run does not cover it. (P95)
- To record the key-order walker of a parallel index scan, use a statement that the bitmap heap scan cannot take. That is a GROUP BY that the index order skips (`parallel(N)` with `... group by k using index t.ik(+)`). The worker line shows `(lookup` and no `heap time ... pages:`. (P91)
- Empty a trace file that the server holds open with `: > trace.log`; never delete it. Turn a dump for each key (`CUBRID_TLA_DUMP_KEY`) off on a server that a checkdb or another full index pass reads. (P75)

## 3. Check

```bash
tools/tla/trace2tla <Module>TraceData OkTrace=<run1.log> [Run2=<run2.log> ...] > <dir>/<Module>TraceData.tla
```

Do not give a run the name of an operator of the spec. (P86)

`<Module>Trace.tla` EXTENDS the spec and the data module and adds a cursor `i`:

- `Logged`: `LET e == TraceLog[i + 1]` names an action. That action of process `e.p` fires, its outcome matches the fields of `e`, and `i' = i + 1`.
- `Hidden`: actions that the build does not log fire with `UNCHANGED i`. Keep this set small.
- `TraceNotDone == i < Len(TraceLog)`.
- If a cfg replaces the log (`TraceLog <- TrRun`), define `Log == TraceLog` and read only `Log`. TLC evaluates a replaced operator again at
  each use: 2,800 events went from no result in 100 s to a full search in 25 s.

| cfg | Expectation | Meaning |
|---|---|---|
| `<Module>Trace.witness-trace-<run>.cfg` | `violation TraceNotDone` | the full run is a behavior of the spec |
| `<Module>Trace.reject-<case>.cfg` | `pass` | a corrupted run (events swapped, an event dropped, an outcome changed) is refused |

**Rules for the spec:**

- Build the values that an event leaves open from the fields of the event. Never filter the full input set of the spec for each event. (P51)
- When events do not name their process, select it with CHOOSE among the processes of that role and place. Prefer the one with the fewest steps of a bounded counter. Leave open only what the build does not log. (P105)
- When the decision of an event depends on data below the classes of the model, map the event to exactly one pair. Take the first canonical pair of the class when its decision matches, else the second. (P98)
- Count an event that the spec takes as a stuttering step (`UNCHANGED vars`) against how often the model can take that step. (P82)

**Rules for the cfgs:**

- Use `CHECK_DEADLOCK FALSE` (`deadlock-off: trace`) in each trace cfg. (P53)
- Give a witness-trace cfg `\* tlc: -difftrace` and a `\* timeout:` that fits the run. (P80)
- Give the events of a reordered corrupted run new `seq` numbers, because `trace2tla` sorts by `seq`. (P85)
- Before you use a cfg on a new recording, compare its bounds (`MaxFlush`) with the counts of each process in that recording. A bound that is too small looks like a refusal. Raise it and write the new bound with its count into MAP.md. (P103)

**A refused run is a divergence.** TLC's `The depth of the complete state graph search is d` gives the deepest cursor. Without hidden steps, event `d` is the first that the spec could not consume. With hidden steps, cut the log to bisect. Classify the divergence like a counterexample (step 7 of `SKILL.md`).

## 4. Reproduce a hole

A counterexample of the correct model is a hole only after a run of the build takes the same steps.

- Log the structural events of the counterexample (TLATRACE at the snapshot, alloc, free and fix sites). The run must show the order of events, not only a wrong answer. (P17)
- Widen a narrow window with a delay behind an environment variable (`CUBRID_TLA_<WHAT>_DELAY_MS`, read one time, default off) at the step where the counterexample waits.
- For a window of a few instructions, wait at the window and poll the shared state until the precondition holds. The load that makes the precondition runs for the full time. (P26)
- A delay at a shared step also holds the racing session. Give its statements a hint that keeps them off the delayed path. Read the elapsed time of both sessions before you count a run. (P54)
- An injected fault hits the first matching step, often a cache fill. Warm the caches first. Run the injection again with the modeled reaction off before you blame the modeled step for a crash. (P57)
- A session that must hold a snapshot runs `csql --no-auto-commit`.
- A layout such as a merged last leaf or a reused page depends on the load. Log the page ids and count only the runs whose events show the layout.
