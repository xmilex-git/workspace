# PITFALLS: the measurements behind MEAS-09..16, PAR-17, CC-05 and usage protocol 13

Each `P<n>` is the case of the rule that carries `(P<n>)` in a rule file. Add a new case under its number, in the session that hit it. A new rule gets a MEAS/PAR ID in the rule file and a `P<n>` here in the same commit.

### P1 — like-for-like A/B
- Case (SSOT §2 실수 7): cold cache, a previous run's config-load error and PATH pollution together were read as a structural performance difference; a `just build` during a parity run repointed the shared install and collided with the common master's port.
- Source: CUBRID_SSOT.md §2 실수 7

### P2 — attribution needs a counter-experiment
- Case (SSOT §2 실수 8): a regression cause was named from assumption; the profile and the on/off experiment pointed elsewhere.
- Case (2026-11-29, PR 8808): the gap left against the pre-change build (11c +22.4M Ir, 27c +15.6M) was reported as "batched outer handling, `eb_raw_kid`, malloc/free, memoize" from a per-function diff of two builds 50 commits apart. Split by caller and by build: every extra `malloc` came from memoize (`vector::reserve`, `put_nullptr`, `put`), so memoize was 49–62 % of the gap; `eb_raw_kid` cost 26,116,553 Ir on the pre build and on the regression build alike and 29,269,099 only after a develop sync, so it was another PR's; the outer loop named first was 0.3–0.4 % of the query; and 7,541 index objects read twice (a key larger than one OID buffer, collected for the batch and dropped) showed as `readkeys: 1` against `2` in a trace already on disk. A function in a diff is named a cause only after its callers and the build between the two ends were read.
- Source: CUBRID_SSOT.md §2 실수 8

### P3 — gate margins from measured variance
- Case (2026-07-24, PR #7504 minimal-branch gate): the gate was fixed at "median ≤ +3 % AND losses < 6/8" while the measured per-run CoV was 8.7 % and the paired sd 14.0 pp; the paired-median bootstrap 95 % CI was −1.05 %..+14.42 % (contains 0) and the loss axis alone had a 0.145 false-FAIL probability. Resolving 3 pp at that variance needed about 171 pairs.
- Source: CUBRID_SSOT.md §2 실수 9

### P4 — index-build timing is a cache regime
- Case (2026-07-25, 20 G / 341 M-row CREATE INDEX): prewarming the 22.9 GiB data volume turned the same workload from 110 s to 365 s and the process's real writes from ~1.2 GB to 119 GB (`sda` %util 98 %). The victim-flush count gave 0.2 % resolution between lanes at zero overhead.
- Source: CUBRID_SSOT.md §2 실수 10

### P5 — bench on the host as it is
- Case (2026-10-19, CBRD-27664): the first run turned SMT off at load 13, then the load rose to 43 on 32 CPUs; a "wait until load < 16" step would have blocked for hours (other sessions' CTP keep the host at 30–50). The user: "걍 성능 테스트 해라 그리고. 부하 높더라도 그냥 해. … 부하 높을땐 SMT 끄지 말고, 그냥 돌려서 비교해." The earlier "SMT off + release" rule holds only when the host is quiet for the whole run.
- Source: memory:bench-on-busy-host-no-wait

### P6 — this host's measurement traps
- Case (2026-09-28, #345/#372): `cp -a` install copies loaded the build prefix's current libraries (DT_RPATH), so "commit 1 has no measurable gain" compared a build with itself; `perf stat -p` on cub_server drifted short cells 0.65 → 0.18 ms; sampling at `-c 100003` lost samples non-reproducibly (client functions identical in both commits moved by −112k instructions); storage functions nobody changed ran 4–10 % more samples from a `%64` phase change.
- Case (2026-10-20, CBRD-27583 upd-31): a sampled profile put +104K instructions/exec in `intl_identifier_casecmp_w_size`; gdb showed the same 2389 calls with byte-identical arguments; callgrind R=1/R=11 matched `perf stat` (+166,908 vs +166K) and named each new function exactly.
- Case (2026-10-26, #468): `tracepoint:syscalls:*` died with "BTF is required"; kprobes on `__x64_sys_fsync` with `pid == $1` gave per-process fsync counts.
- Case (2026-11-29, PR 8808): four callgrind `csql -S` runs started at once on one database; one profile totalled 7,167 Ir for a query of 218M (the second SA process cannot mount a database in use). Rerun one after another.
- Case (2026-12-04, CBRD-28627): a gha-ci release archive of develop `9506a1b8e2` (no `lib/libcubrid_all_locales.so`) against a local `just build` of the fix put a one-row-per-key join at +0.9 % / +1.1 % instructions:u; a local `just build` of the same develop sha gave +0.75 % / +0.91 % (the archive's own counts 0.1–0.35 % lower on that shape, equal on the 10-row shape). Base and fix are built the same way.
- Source: memory:bench-measurement-pitfalls

### P7 — inlining proof
- Case (2026-10-21, PR 8196 item 3): `heap_attrvalue_read` stopped being inlined into `heap_attrinfo_read_dbvalues` (release 0x83c → 0x1f3); the dump's "--param max-inline-insns-auto limit reached" vs "big_speedup" lines explained it, and the single-TU sizes matched the CI libraries (`readelf -p .comment`).
- Source: memory:gcc-inline-decision-single-tu-dump

### P8 — JCC padding
- Case (2026-09-28, #372): the bench host's Xeon Silver 4216 made timing swing ±5–10 % with layout alone; the user: "다른데도 안하면 우리도 그 옵션넣어서 빌드하지말고 그냥 이런 이유다~ 만 기록하고 넘어가자". Findings: MySQL `-ffunction-sections -fdata-sections` only; PostgreSQL `-fno-strict-aliasing -fwrapv -fexcess-precision=standard`; 0 hits for the flag in the three repos; Intel advises selective use after measuring; Mozilla closed its JIT mitigation WONTFIX. Front-end counts showed equal MITE shares for dpin and develop, so the uop-cache mechanism was not supported either.
- Source: memory:jcc-mitigation-not-a-release-flag

### P9 — worker stats merge once
- Case (2026-10-11, workspace#428 trace-accuracy survey): the user: "그 누락들 고치는 코드 추가할때 thread local 집계 -> 끝나고 전체 집계에 merge 패턴을 사용해. /cpp-perf-rules 를 참고해서." `pstat_Global.tran_stats[tran_index]` written by workers with a non-atomic `+=` lost counts; sort workers' `m_px_stats` were destroyed with the worker.
- Source: memory:parallel-stats-thread-local-then-merge

### P10 — a perf finding carries its number
- Case (2026-10-04, PR 8022 review, self-caught): `domain_key_pairs_make` grepped for `free|return` read as 2·n²·72 B left allocated; its last lines `realloc` the pool down — gdb showed 141 KB resident, 0.8 ms build. It would have been the report's top efficiency item.
- Case (2026-10-21, PR 8196 item 3): objdump of `eb_raw_kid` showed per-row reloads and a jump table (A59/A61 shapes); perf annotate gave 1.5–3.8 % of the function's samples on the loads and 0–1 % on the jump (< 1 % of the query), so the finding was dropped; the real cost was an out-of-line NUMERIC decode via PLT.
- Case (2026-10-30, CBRD-27819 #568): `instructions:u` per row showed `n = d` +2.8 % and `bind n = ?` +6.7 % against develop in two builds sharing one refactor; `perf record` put the extra in `mr_data_readval_numeric` (5.24 % -> 8.27 %), and its disassembly had a `rep stos` (178 -> 216 lines) because a per-size `switch` of constant-length `memset`/`memcpy` had become one variable-length pair. Restoring constant lengths per case removed the `rep`.
- Case (2026-11-28, PR 8808 review): callgrind gave memoize `get ()` 379.5M of 1,277.5M Ir on a join whose outer values are mostly NULL, and it was reported as "30% spent on a lookup a null value does not need"; with `memoize_memory_limit=0` the same join cost 2,265 against 2,263 instructions an outer row, because the lookup stood for an index scan start of equal cost. The user had already ordered the "fix"; the real change was a new shortcut ahead of both (-29.5%), whose first form returned 1 of 288 null rows of a LEFT OUTER JOIN.
- Source: memory:measure-before-claiming-perf-waste

### P11 — a split-out loop helper in libcubrid stays out of line
- Case (2026-11-12, CBRD-28031 PR #8490): the parallel index scan's key loop moved from `scan_next_slot` into `leaf_slot_walker::next_key`, called by `scan_next_slot` and `evaluate_ahead`; a covering scan that never looks ahead cost +1.2% hot `instructions:u` against develop (639.5M -> 647.4M, ~90 instructions a key). `__attribute__ ((ALWAYS_INLINE))` on the declaration failed the build ("might not be inlinable", "function body can be overwritten at link time"); `inline` alone left the 1,888-byte function out of line (two callers); `inline __attribute__ ((ALWAYS_INLINE))` on the definition removed the symbol and the covering scan came to +0.3% (another covering query -0.1%). The inlined code then raised two `-Wmaybe-uninitialized` errors on fields of the struct it fills, fixed with default member initializers.
