# §1 Measurement (MEAS)

## MEAS-01 — Never propose optimization without measurement
80% of bottlenecks are where you did not predict. "This looks slow" from reading code is not accepted as evidence.

## MEAS-02 — Follow the 3-stage measurement procedure

```
Stage 1: Characterize — what is the bottleneck (memory? branches? compute?)
  perf stat -r 10 -e cycles,instructions,cache-misses,cache-references,\
    branch-misses,branch-instructions,stalled-cycles-frontend,\
    stalled-cycles-backend ./target

Stage 2: Locate — which function
  perf record -g --call-graph dwarf ./target
  perf report --sort=overhead,symbol

Stage 3: Explain — which instruction in that function
  perf annotate -s target_function
```

## MEAS-03 — Verdict baselines

| Metric | Formula | Normal | If bad, cause |
|---|---|---|---|
| IPC | instructions / cycles | > 1.5 | < 1.0 → memory stalls or dependency chains |
| Cache miss rate | cache-misses / cache-references | < 3% | > 5% → data layout |
| Branch miss rate | branch-misses / branch-instructions | < 1% | > 2% → unpredictable branches |
| Frontend stall | stalled-cycles-frontend / cycles | < 10% | > 20% → I-cache pressure, over-inlining |
| Backend stall | stalled-cycles-backend / cycles | < 20% | > 40% → memory stalls |

## MEAS-04 — Benchmark hygiene
- Compare the **median** of repeated runs; the mean is polluted by outliers. `perf stat -r 10`.
- Consume the result so the measured code isn't dead-code-eliminated (`DoNotOptimize` pattern).
- Pin CPU frequency scaling/turbo, or run long enough to average it out.
- Measure after warm-up; the first run is polluted by cache and page faults.
- **Measure with production-like data sizes.** Small data fits entirely in L1 and hides cache problems.

## MEAS-05 — Verify correctness after the improvement
Performance changes must pass functional regression tests. FP reordering, parallelization, and SIMD substitution can change results — verify explicitly.

## MEAS-06 — Never judge from a single metric (usage protocol for the MEAS-03 table)

The MEAS-03 thresholds are **suspicion signals, not verdicts**. Read one metric alone and you will read it backwards. Two measured cases (low-latency paper note §2.1, §3.5):

| Case | Miss rate | Instructions | Wall time |
|---|---|---|---|
| Cache cold → warm | 73.96% → 71.56% (≈ unchanged) | 4.93B → 12.01B (**up**) | 267.7ms → **25.6ms** |
| Combined optimizations | 16.0% → 33.9% (**2× worse**) | 6.01B → **3.27B** | **fastest** |

- The first case got faster because the **number of cache references** dropped, not the miss *rate*. Rate alone reads as "no improvement".
- The second has double the miss rate and is the fastest — total instruction count halved.
- So **record rate and absolute count together**: both `cache-misses` and `cache-references` from `perf stat`, plus `instructions`.
- The final verdict is always the **wall-clock median**. Hardware counters explain *why*; they never decide.

> Same failure shape outside the engine: a histogram was judged "full-scan statistics" from `buckets:300` alone when it was actually sampled (2026-08-28). **A secondary indicator looking normal is not evidence that the primary thing is normal.**

## MEAS-07 — Variance (the tail) is a metric, not just the mean

What a DB user feels is not the mean but the **slow tail**. Same mean with high variance means timeouts and SLA violations.

- When reporting an optimization, **write the dispersion (MAD or stddev) next to the median.**
  Measured: pair-trading stddev 4,233ns → 400ns — not just faster but **predictable** (paper note §3.4).
- Pre-allocation and fixed-size buffers contribute more to **reducing variance** than to the mean. Runtime allocation is not slow; it is **occasionally very slow** (same reason as ALLOC-01).
- If the mean improved while variance stayed high, do not call it an improvement.

## MEAS-08 — Exclude the code-layout confound before attributing a delta to source semantics

Any A/B on hot-loop code that lands in the same DSO compares **two different binaries**, not two versions of
one function (CC-08). Before saying "change X made the executor N % slower/faster", run the ELF gate:

```
1. Hot-symbol phase diff (Appendix E):  nm -n -S on A and B for the workload's top perf symbols
     → addr, size, addr % 32, addr % 64, raw-byte hash for each; count of symbols shifted
   No shift and identical bytes  → layout excluded, attribute to semantics.
   Shift (typically a uniform ±16 / ±32 across a long run of symbols) → continue.
2. Locate the first divergence: walk the sorted symbol list, find the first symbol whose size differs
   (in CBRD-26382 a 7-byte cold fragment 3 MB upstream of the executor).
3. Padding control: rebuild B with N non-executable bytes appended to that object's section so that the
   hot addresses return to A's phase, keeping B's logic. Same toolchain, same day, same flags.
   If timing follows the phase, the delta is layout, not the source change — say so in the PR/report.
4. Extend to phases 0/8/16/24/32 with independent rebuilds if the finding will drive a product decision
   (removes periodicity and build-date confounds).
```

Reporting rules:
- Give **paired** B/A ratios with a bootstrap CI from ≥ 20 runs per variant; publish the direction *and*
  whether the magnitude reproduced (stable host +1.46 % vs QA +10.56 % is a real, CPU-dependent spread).
- Read the **full Top-down L1/L2** for both variants. "DSB miss +52 %" alone is not a cause; in the
  measured case front-end bound went *down* while core bound went up. Say which slot moved.
- Restart protocol matters for reproduction (server/master restart per sample vs fresh `createdb`); state it.
  Confirm `read_bytes`/major-faults are 0 before ruling out I/O — don't argue disk from hardware specs.
- A control that changes hot bytes for a *different* reason (e.g. forced `noexcept`) is a **separate**
  variant, not evidence about layout: compare its hot-symbol hashes to B before interpreting its timing.

## MEAS-09 — An A/B is valid only under isolated, like-for-like conditions (P1)

- Isolate with `env -i`, warm up, and take the median of N runs (for example warmup 2 + median 5).
- Both sides have the same conf and the same build type (`CMakeCache.txt`). Confirm the effective parameters with `cubrid paramdump` (for example `sort_buffer_size`).
- A run that stopped on an error has no time to report. A cold cache, a config-load error of the run before, and a polluted `PATH` each look like a structural difference.
- Each variant is a release build in its own `INSTALL_PREFIX` (`cubrid-build`), or a copy by `just install-copy`, never a bare `cp -a` (MEAS-14).
- Never build on an install that a measurement or parity run uses (cubrid-build P4/P6).

## MEAS-10 — Attribute a regression by profile and counter-experiment, never by assumption (P2)

- Use a profile (by file: VTune, perf, strace) **and** a counter-experiment that turns the suspected element off.
- Judge new code against a control with its path disabled.
- Do not trust a median without a CoV ≤ 15 %.
- Attach valgrind, VTune and stress tools only during the measured query, never during load or setup.
- Name a function of a diff as the cause only after you read its callers and the builds between the two ends.

## MEAS-11 — A gate margin comes from the measured variance (P3)

- Before you fix a gate, measure the CoV and the paired standard deviation in a pilot run. Calculate the number of pairs that resolves the margin at that variance.
- A non-inferiority pass needs an upper bound of the bootstrap CI ≤ the margin.
- A FAIL without that power holds the merge, but does not prove a regression. Build no attribution by commit on it.
- When the median cannot resolve the margin, the verdict is "unresolved".
- A count of losses is a sign test: it finds a small effect regardless of the margin. Say so.

## MEAS-12 — Large index-build timing is a page-cache regime, not a code delta (P4)

In a large CREATE INDEX or loaddb index phase, the wall clock depends on whether the OS page cache absorbs the temp writes of the sort.

- Force neither cold nor warm. Balance the order in a campaign (AB/BA). Never pool numbers of different regimes.
- Compare the work by the victim-flush counts ("Flush victim candidates … finished (count: N)", also in the release log), summed over the timed window.
- `cubrid statdump` `Num_*` count only while a perfmon watcher is attached (`perfmon_is_perf_tracking`). All zero means that the collection was off.

## MEAS-13 — Benchmarks run on the host as it is (P5)

- Do not wait for a quiet host. SMT stays on.
- Give the run its own cpuset on one NUMA node (`tools/bench-env`, cubrid-diagnose P46). Leave those of other sessions and containers alone.
- Interleave base and fix. Record `uptime` for each chunk and report it with the numbers.

## MEAS-14 — Host measurement traps (this host)

Check these before you trust a number (P6):

- **A bare `cp -a` copy of an install** runs the libraries of the original prefix (`DT_RPATH`, cubrid-build P4). Two builds with different code for each row but equal exact counts (±0.05 %) are the same binary.
- **`perf stat -p` on `cub_server`** never belongs in a timing run: the attach overlaps the first executions and misses later threads. Count in `csql -S` under `perf stat` from the start of the process. Run the variant 1× and N×; one execution is the delta / (N − 1). With six events and the NMI watchdog, multiplexing is about 66 %, so the values are estimates.
- **A background job of a script ignores SIGINT**: `perf stat -p <pid> & ...; pkill -INT perf; wait` never ends and holds the test lane. Give perf the client as its command, `perf stat -p <pid> -o <file> -- csql ...`, under a `timeout`.
- **Sampling is throttled** (`kernel.perf_event_max_sample_rate` 25000): `-c 100003` on a busy thread drops samples. Use `-c 1000003`, compare builds only inside one run, and take absolute counts from `perf stat`. At `-c 2000000`, ±20 samples are noise.
- **The exact cost of a function** comes from callgrind: `valgrind --vgdb=no --tool=callgrind`, R=1 and R=N, `callgrind_annotate --auto=no`, ((bN − b1) − (dN − d1)) / (N − 1).
- **SA runs on one database** go one after another, or each lane has its own database directory (cubrid-diagnose P26). A second `csql -S` ends at once, and its total (thousands of Ir) is the error path.
- **JDBC `SHOW TRACE` returns NULL** for a statement prepared before `SET TRACE ON`. Read the trace text, not a "0 plan differences" count. Compare the "Trace Statistics" tree without digits.
- **`addr2line -f`** gives an inlined instruction the name of the inlined function (`RESOLVED_CELL`, `__bswap_32`). That is the cost of the inlined code, not a missed inline.
- **A gdb breakpoint on a libcubridsa function** stops first on its `@plt` stub. `<MULTIPLE>` counts every location: read `info breakpoints` before you compare hit counts.
- **Profile only installs with an equal sha256 of `lib/libcubrid_all_locales.so`.** An optdebug archive has none; without it, en_US.utf8 compares execute other instruction counts.
- **`bpftrace` tracepoints fail here** (no kernel BTF). Use `kprobe:__x64_sys_fsync` / `__x64_sys_fdatasync` with `pid == $1`.
- **A `%64` phase change** alone gives unchanged storage functions 4–10 % more samples. Do MEAS-08 first.

## MEAS-15 — Inlining decisions are proven with a single-TU IPA dump (P7)

1. Take the SERVER_MODE line of the TU from `build_preset_release/compile_commands.json`. Point its source and include paths to the target tree, drop ccache, and send `-o` to scratch. Keep its compiler: that is the compiler of the CI (cubrid-build P15), so the sizes match to the byte.
2. Add `-fdump-ipa-inline-details`. In the `.079i.inline` dump, read `Considering`, `Inlined … into`, `not inlinable: … <reason>` and `IPA function summary`.

- GCC 8 splits `-fopt-info-inline-all=<file>` on `-`, so a dash in the path fails.
- Count real calls with callgrind (`calls=` lines of `callgrind_annotate`), a counter in a scratch build, or a uprobe (`perf probe -x`, bpftrace) on the release binary.

## MEAS-16 — JCC-erratum padding is not a CUBRID build flag (P8)

- Never propose `-mbranches-within-32B-boundaries` as a build flag, and never use it for a measurement pair. The release defaults of MySQL, PostgreSQL, MariaDB, Fedora/RHEL and Debian do not have it.
- Record layout noise of this host's Cascade Lake as noise, and judge by exact instruction counts. If necessary, build both sides with `-falign-functions=64` as a control.
