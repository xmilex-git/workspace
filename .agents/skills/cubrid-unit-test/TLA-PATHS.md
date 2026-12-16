# TLA+ spec to unit test

Trace validation (cubrid-tla `TRACE.md`) asks whether a recorded run of the build is a behavior of the spec. A path
test asks the opposite: driven step by step along a path TLC chose, does the code take each step and reach the
model's state? The pilot is `docs/tla/CBRD-27430-slot` (#685) with its tests in the fork's
`unit_tests/tla_paths/` (`test_slot_lend_paths.cpp`).

## Which paths

| cfg of the spec | path | the item passes when |
|---|---|---|
| `*.witness-*` (expect violation `Not<X>`) | TLC's counterexample: a run to the outcome | the code follows every step and every compared state |
| `*.mutant-*` safety (expect violation of an invariant) | the counterexample of the spec with the defect | the code leaves the path before its end, keeping the invariants where it leaves |
| `*.mutant-*` liveness (expect liveness) | the lasso: the stem, then the cycle twice | as a safety mutant; a lasso that ends in stuttering is left when the fair actions the test drives move the code |
| liveness pass cfg (`*.liveness-*`, the main cfg's PROPERTY) | `*.witness-finished-<name>.cfg`: the same CONSTANTS, `INVARIANT NotFinished` (`NotFinished == ~Finished` in the spec) | as a witness |
| `*.witness-trace-*` | the counterexample of `TraceNotDone`: the recorded run as model steps | as a witness |
| `*.reject-*` | `tools/tla/tla2path --reject`: the original run's witness path without the dropped event; for a run with its events in another order (one moved, two swapped), the original's steps in the reject run's order, each with its own state; for a run with one event's outcome or argument changed, `--flip name=value` sets the fields that event's step shows; with or without fields, `--flip` also renames the step when the event's action changed and writes every other changed field of the event as `ev_<field>=<value>` into its state, for an outcome the model's state does not show (a reply's flag), which the driver compares when the step has it; for a reject that feeds a planted build's recorded run to the correct model (`*-as-correct`), given that run's witness path, the same path as a reject. A recorded run of a planted build as a witness (`witness-trace-*-mutant`) checks the mutant's model and gets no item | the code cannot take a later step |

Every mutant item is proven by `tools/tla/mutant-paths`: it fails on a build with `mutants/<Mutant>.patch` (the
model's defect written into the code) and passes without it.
A mutant item that passes on its own mutant build proves nothing; its patch or its driver step is fixed before the item counts. (P10)
A mutant that survives because the code's other path does the same work (the defect is masked, not reached) is removed from the model with the claim only it showed, on the session's judgment reported with its evidence, and MAP.md records the redundant branch; a mutant that survives because the model allows a step the code cannot take is fixed in the model's guard (P12). (P23)

## Files

- `tools/tla/tla-check --only '<Module>.witness-*' <dir>` (and the other globs) writes the TLC logs under
  `.git_ignored_dir/scratch/tla/<dir>-<stamp>/`.
- `tools/tla/tla2path <log> <cfg> -o unit_tests/tla_paths/<dir>/<cfg>.path` writes the path file: per state the
  action, the process whose `pc` it changed (`-` for none), the keys its changes touched, then the state flattened
  to `name=value` lines (`has.s1=TRUE`, `reg=s1,s2`, `fly=s2:1`); `loop <k> <Action> <actor>` closes a lasso,
  `loop <k>` alone a stutter. A trace-validation cfg names each `Logged` step by its recorded event.
- `tools/tla/tla2path` reads full-state TLC logs only: a cfg that runs with `\* tlc: -difftrace` (every trace-validation witness) is run again without that line from a copy of the spec directory under `.git_ignored_dir/scratch/`, since `-difftrace` leaves changed variables out of some states. (P16)
- `unit_tests/common/model_path.hpp`: the loader, the scheduler that installs the step and choice hooks and parks
  actors, and the actor thread with its command queue.
- A path test that hangs only now and then (an `_mc` item at its 60 s TIMEOUT in a loaded `-j 8` run, never alone) is diagnosed from the stacks every path test prints when it still runs after `MODEL_PATH_STACKS_AFTER` seconds (45; `unit_tests/common/model_path.hpp` has gdb print all its threads' backtraces into the item's output, which `just unit-test` shows on failure), not by rerunning it until it hangs again; `MODEL_PATH_STACKS_AFTER=1` shows the dump on any item. (P41)
- `unit_tests/tla_paths/test_<module>_paths.cpp`: the spec's driver, the executable refinement map.
- `unit_tests/tla_paths/CMakeLists.txt`: one binary per spec directory, `tla_path_items (<binary> <dir>)` registers
  `tla_<cfg>` and `tla_<cfg>_mc` per path file (LABELS `tla;<dir>`, TIMEOUT 30).
- `unit_tests/tla_paths/<dir>/mutants/<Mutant>.patch`: one engine patch per value of the spec's `Mutant` constant;
  `tools/tla/mutant-paths <worktree> <unit build> <test target> <dir> [<module>]` applies each, rebuilds, runs the
  item and expects it to fail, and ends with `RESULT: OK` only when every mutant item failed; `<module>` limits it to
  one module's paths in a directory whose modules have test targets of their own.
- `tools/tla/mutant-paths` and `tools/unit-select/unit-select` are not edited while a run of them is in flight:
  bash reads a running script from its open file. (P14)
- A `tools/tla/mutant-paths` line counts only from a run whose build log shows the patched file compiled: ninja 1.8 here compares mtimes in whole seconds, so a patch applied (or reverted) in the second its object was built leaves the previous binary, and the item proves the previous mutant, or none; the tool now touches the patched files a second later after every apply and revert, and names the build log by spec directory and mutant (`mutant-<spec dir>.<Mutant>.build.log`), since mutants of one name live in several directories. (P37)
- Every `tools/tla/mutant-paths` run also checks that every other spec directory's `mutants/*.patch` still applies at the head (a `STALE` line each, `RESULT: FAILED`): a landing that changes a file an earlier spec's patch touches leaves that patch unappliable, and nobody runs that spec again; the landing that broke a patch regenerates it at its head (apply the patch without the conflicting hunk, `git diff`) before it lands. (P38)
- A rebase onto another lane's landing is proven only by a `just unit-build` whose exit code is 0 at the rebased head, checked before any item or `tools/tla/mutant-paths` line is read: a failed configure or link leaves the previous binaries and the previous item list, so ctest passes the old count and every mutant of a module the old tree has no item for prints `NOITEM` while the run still ends `RESULT: OK`. Two causes break that build without a textual conflict: a conflict at the end of a CMakeLists both sides appended to, where git keeps the shared closing line (`endforeach()`) once (diff the resolved file against the landed side: only your own lines may differ), and a signature your series changes that the landed tests declare with an `extern` of their own (a link error only; `rg -n '<function> \('` over `unit_tests` before the build). (P43)

## The engine side

- A step site goes where MAP.md says a model step ends: `UNIT_TEST_STEP ("<module>.<point>")` after the step's
  lock section is released; `UNIT_TEST_STEP_UNLOCKED ("<module>.<point>", &mutex)` right before and right after a
  condition wait, where the code holds the mutex only to wait (the hook releases it while the thread is parked, as
  a slow reacquire would). A site never parks a thread that holds a lock another actor's next step needs. (P11)
- A threshold the model leaves open (a handoff age, a wait that expired) goes through
  `UNIT_TEST_CHOICE ("<module>.<choice>", <subject>, <computed>)`; the test answers from the model's ghost variables
  (`aged`), the build without unit tests compiles the computed value.
- The state the driver compares comes from `bridge_*` under `CUBRID_UNIT_TEST_ENABLED`, read under the code's own
  lock; a daemon step the test drives calls the same function the daemon calls (extracted when it was a lambda).
- All hooks are in `src/base/fault_injection.h`; no new engine file.

## The driver

- One actor per model process that runs engine code (each session, the daemon); a fault or a grant another thread
  sends (`thread_wakeup` with an interrupt or a lock grant) is sent by the test's own thread, which parks nowhere.
- `take (from, to)`: the action of `to` becomes a command posted to an idle actor or an `advance` of a parked one,
  with the sites it may pass and the sites it must end at; a slot (token) a releasing step puts in flight is booked
  to the actor that carries it, so a later `Give`/`Poke` advances that actor.
- `code_state ()`: the code's state under the model's variable names; ghost variables (`lost`, `passed`, `grown`)
  and control state the code does not hold (`pc`) are not compared; a quantity split differently between model and
  code (a slot in a releaser's local vs. in the pool) is compared as the sum both keep (`avail+inflight`).
- The invariants the code's own state can show (Conserved, CapOK) are checked at every step and where the code
  leaves a mutant path.
- `MODEL_PATH_TRACE=1` prints every step the driver takes.
- A path test that boots the server in-process turns the call stack dump of errors off after the boot (`call_stack_dump_on_error`, `call_stack_dump_activation_list`): a notification or error of the driven thread dumps its stack through addr2line, which takes seconds on a loaded host and outlasts the driver's wait for the next step. (P25)
- The scheduler waits for the actor's next park by its park count, never for "not parked, then parked": an actor
  can leave and park again before the test's thread wakes. (P13)

## When the code cannot follow a path

- A witness path the code cannot follow is a finding about the model or the code: compare the step with MAP.md.
  When the model is more permissive than the code (an interleaving the code's threads cannot produce), the path is
  generated under an `ACTION_CONSTRAINT` of the spec that excludes it (`Followable` in SlotLend.tla), MAP.md records
  the over-approximation, and the witness cfg names the constraint; when the outcome itself is unreachable in the
  code, the model's guard is fixed on the session's judgment reported with its evidence, never the test. (P12)
- A path-generation `ACTION_CONSTRAINT` is shown to bite before its paths are used: the regenerated path no longer contains the step it excludes; the conjunction bullets of a multi-line constraint start at one column, since a `/\` one column off parses into another formula without an error. (P15)
- A step the path tests cannot drive (an error of the code's own files) is turned off by a constant of the spec in the witness and mutant cfgs, never by an `ACTION_CONSTRAINT`, when it can be the last step of a counterexample: TLC checks the invariant on a successor the action constraint refuses, so the excluded step still ends the path. (P24)
