# CBRD-28201 — parallelism 0 and 1 run a statement without a PARALLEL hint single-threaded, subqueries included

Code: develop `fcf619e9b6` (engine-identical to `132b68bc7f`, which only moves the `cubrid-cci` submodule); the fix is worktree `CBRD-28201` on `132b68bc7f` (`px_parallel.cpp`, one line of the SUBQUERY arm).
`SubqueryDegree.tla` is a decision table over one parallel operation: `parallel_query::compute_parallel_degree ()`
and, for `SUBQUERY`, the reservation in `qexec_execute_mainblock_internal ()`. `Rule = "develop"` is the code of
develop; `Rule = "fix"` is the candidate fix (the `SUBQUERY` arm returns 0 while `parallelism < start_degree`).

## Claim and sources

| # | Claim | Kind | Source |
|---|---|---|---|
| C1 | With `parallelism` 0 or 1 and no `PARALLEL` hint, every parallel operation, subqueries included, runs single-threaded: no worker is reserved and the trace shows no `parallel workers`. | safety | manual `en/admin/config.rst:779` (`ko:778`) "If this parameter is set to 0 or 1, all queries without the PARALLEL hint are executed in single-threaded mode"; `en/sql/parallel.rst:308` (`ko:311`); CBRD-26104 병렬 처리 조건 ("parallelism이 2 이상 ... 이거나 parallel(2) 이상"); CBRD-28201 Expected Result. Settled 2026-12-04 (D1); supersedes CBRD-26104 최종 스펙 "켜고 끄기" bullet 1 and its 2026-11-04 comment (parallelism=1 keeps it on, fix the manual). |
| C2 | A parallel subquery execution reserves exactly one worker (trace `parallel workers: 2`), whatever `parallelism` or the hint degree is. | safety | CBRD-26199; CBRD-26104 최종 스펙 동작 bullet 2; `query_executor.c:26690` `assert (n_workers_to_reserve == 1)` |
| C3 | `PARALLEL(n)` with n >= 2 on the main query (the top-most block) turns parallel subquery execution on whatever `parallelism` is (0 and 1 included). | safety | `en/sql/parallel.rst:308` "... or if the degree of parallelism is specified to 2 or higher using the PARALLEL (degree) hint"; `ko/sql/parallel.rst:25` "힌트로 지정한 값은 parallelism 파라미터 설정보다 우선한다"; CBRD-26104 최종 스펙 켜고 끄기 bullet 2 |
| C4 | `PARALLEL(0)` and `PARALLEL(1)` turn every parallel operation off. | safety | `en/sql/tuning.rst:1012` "When set to 0 or 1, parallel processing is disabled"; CBRD-26104 최종 스펙 켜고 끄기 bullet 2 |
| C5 | A server with two CPU cores or fewer runs every operation single-threaded. | safety | CBRD-26104 최종 스펙 켜고 끄기 (CBRD-26311); `px_parallel.cpp:111` |
| C6 | A statement inside a system operation runs single-threaded. | safety | CBRD-26104 최종 스펙 켜고 끄기 (CBRD-27492); `px_parallel.cpp:118` |
| C7 | When no worker can be reserved, the statement runs its subqueries serially. | safety | `en/admin/config.rst:753`; CBRD-26104 최종 스펙 켜고 끄기 |
| C8 | With `parallelism` >= 2 and no hint, parallel subquery execution stays on (one worker). | safety | `en/admin/config.rst:779` "When set to 2 or higher, the optimizer automatically applies parallel execution to operations (scan, hash join, sort, subquery, etc.)"; CBRD-26104 최종 스펙 동작 |
| C9 | SCAN, HASH_JOIN, MERGE_JOIN and SORT get the degree develop gives them, for every input. | equivalence | CBRD-28201 Analysis ("스캔, 해시 조인, 정렬은 ... parallelism=1 에서 병렬이 되지 않는다. 부속 질의 경로만 다르다") |
| C10 | Whether a statement's subqueries run as parallel subquery jobs is decided by the main query's hint and `parallelism` only: a `PARALLEL` hint written inside a subquery block sets the degree of that block's own scans and sorts and nothing else; `PARALLEL(0)` on the main query keeps every subquery under it serial. | safety | the user, grilling 2026-12-04 ("부속질의의 힌트는 그 질의 내부의 스캔의 병렬화에 관여할 뿐 ... 본질의에 parallel(0)이 있다면 그 아래 부질의들은 병렬부질의로 실행되면 안되지만, 부질의 내부 힌트는 그 부질의의 병렬실행에 영향을 주지 않아"); D8 |

## Settled decisions

| # | Decision (2026-12-04, the user) | Written into |
|---|---|---|
| D1 | Fix the code, not the manual: below `parallelism = 2` a subquery without a hint gets no worker, as every other parallel operation (grilling Q1 = a). | C1 locked; `Rule = "fix"` is the main cfg; `mutant-code-develop` is the defect |
| D2 | `PARALLEL(n >= 2)` keeps parallel subquery execution on at `parallelism` 0 and 1 (Q2): the fix changes only the no-hint case of the SUBQUERY arm. | C3 locked; `mutant-early-return` |
| D3 | C2 and C4-C9 are locked as written (Q3). | the claim table |
| D4 | The `UPDATE STATISTICS` histogram scan, which passes `2 x parallelism` as its hint (`histogram_sampler_sr.cpp:972`), stays out of this issue and gets no issue of its own (Q4). | Bounds, "Not in the model" |
| D5 | A shell TC (private-ex, `shell/_06_issues/_26_2h/cbrd_28201/`) is written through `cubrid-tc-author` after the engine PR opens (Q5). | — |
| D6 | The CBRD-28201 body is re-drafted from this spec and replaced, with `design.md` and `test.md` attached, after the user reads the draft (Q6). | `.git_ignored_dir/jira/CBRD-28201/` |
| D8 | The hint scope (C10): only the main query's `PARALLEL` hint, with `parallelism`, decides parallel subquery execution; a subquery's own hint governs only its own scans and sorts. With D1 and D2 this reads: no main hint → on only from `parallelism = 2`; main `PARALLEL(0|1)` → off; main `PARALLEL(n >= 2)` → on, at `parallelism` 0 and 1 too (Q8 statement; Q9 confirmed 2026-12-04). | C10; `mutant-sub-hint-decides`; scope smoke M1-M5 |
| D7 | The CBRD-26104 final-spec bullet ("parallelism=1이어도 켜집니다") and item 1 of its 2026-11-04 comment are corrected when the engine PR merges (Q7). | — |

## Refinement map (model -> code)

Coordinates are develop `fcf619e9b6`.

| Model | Code | One step because |
|---|---|---|
| `in.type`, `in.pages`, `in.hint`, `in.thr` | the arguments of `px_parallel.cpp:83 compute_parallel_degree (type, num_pages, hint_degree)`; for `SUBQUERY` the only call is `query_executor.c:26683` with `num_pages = 0` and `hint_degree = xasl->parallelism` (`xasl_generation.c:22505-22514`: the hint degree, -1 without a hint, 0 for a MERGE query's SELECT); `in.thr` is `MAX (parallel_{scan,hash_join,sort}_page_threshold, start_degree)` (`px_parallel.cpp:100-102`, `:173`), MERGE_JOIN reading the hash join's | arguments of one call |
| `in.sub` | the `PARALLEL` hint of a block under the top-most one: its `xasl->parallelism`, read only by that block's own scans (`px_scan.cpp:441`, `:933`, `:1479`) and sorts (`query_executor.c:4873`, `:9186`, `:31394`); the decision (`query_executor.c:26663-26700`) reads the top-most block's only, and `make_parallel_query_executor_recursively ()` (`px_query_executor.cpp:365-430`) reads no block's `parallelism`. A top-level set operation has no hint position: its `UNION_PROC` keeps the allocation default -1 (`xasl_regu_alloc.cpp:61`) | an input of the decision the code never reads |
| `in.par` | `prm_get_integer_value (PRM_ID_PARALLELISM)`, read once (`std::call_once`, `px_parallel.cpp:94`); not dynamic (`PRM_CLEAR_DYNAMIC_FLAG`, `system_parameter.c:5165`) | constant for the server's life |
| `in.cores` | `cubthread::system_core_count ()`, read once (`px_parallel.cpp:96`) | constant for the server's life |
| `in.sysop` | `px_parallel.cpp:57 is_under_system_operation ()` | read of the calling thread's own transaction descriptor |
| `in.elig` | `query_executor.c:26663-26678`: not `XASL_NO_PARALLEL_SUBQUERY`, `XASL_TOP_MOST_XASL`, no `px_executor` yet, and an aptr that is a job (not `XASL_LINK_TO_REGU_VARIABLE`, initial status, not a subquery-cache hit, not `HASHBUILD_PROC`) | one thread's own XASL |
| `in.resOk` | `query_executor.c:26694-26696`: `worker_manager::try_reserve_workers (1)` returns a manager and `make_parallel_query_executor_recursively ()` returns true (it makes an executor only for a block with two job aptrs) | the reservation is one atomic request of the worker pool; the executor build is the thread's own |
| `Decide`: `deg` | the return value of `compute_parallel_degree`: `DevDegree` is `px_parallel.cpp:106-227`, `FixDegree` the candidate | a pure function of its inputs |
| `Decide`: `execd` | `query_executor.c:26684-26706`: `xasl->executed_parallelism` = `n_workers_to_reserve + 1` or 0; printed as `parallel workers: N` by `query_dump.c:3706` | the thread's own XASL |

Callers: `compute_parallel_degree` has 13 call sites in 12 functions (code-index `callers`). `parallel_type::SUBQUERY` is passed only at
`query_executor.c:26683`. The other sites pass SCAN (`px_scan.cpp:434`, `:904`, `heap_file.c:10610`, `btree.c:10931`,
`histogram_sampler_sr.cpp:1006`), HASH_JOIN (`query_hash_join.c:2038`, `:2145`), MERGE_JOIN (`px_merge_join.cpp:132`) and SORT
(`query_executor.c:9064`, `:9182`, `external_sort.c:5074`, `:5114`); the fix leaves their arm untouched (C9).

## Properties

| Name | Kind | Statement | Claim |
|---|---|---|---|
| `TypeOK` | invariant | input and output shapes | — |
| `SerialBelowStart` | invariant | no hint and `par < 2` => `deg = 0` and `execd = 0` | C1 |
| `OneSubqueryWorker` | invariant | a SUBQUERY degree is at most 1 and `execd` is 0 or 2 | C2 |
| `HintTurnsOn` | invariant | hint >= 2, cores > 2, no system operation, eligible, reserved => `execd = 2` | C3 |
| `HintLowOff` | invariant | hint 0 or 1 => `deg = 0` and `execd = 0` | C4 |
| `FewCoresOff` | invariant | cores <= 2 => `deg = 0` and `execd = 0` | C5 |
| `SysopOff` | invariant | inside a system operation => `deg = 0` and `execd = 0` | C6 |
| `ReserveFailSerial` | invariant | SUBQUERY whose reservation fails => `execd = 0` | C7 |
| `AutoOnFromStart` | invariant | SUBQUERY, no hint, `par >= 2`, cores > 2, no system operation, eligible, reserved => `execd = 2` | C8 |
| `OthersUnchanged` | invariant | a non-SUBQUERY type's `deg` equals `DevDegree` | C9 |
| `SubHintIgnored` | invariant | a SUBQUERY decision equals the one with `sub = -1` | C10 |
| `IndInv` | inductive invariant (Apalache, `SubqueryDegreeInd`) | `TypeOK`, `NotDoneOK`, `DoneOK` and C1-C10 | C1-C10 |

## Fault model and environment assumptions

| Fault | Modeled as |
|---|---|
| error return | `in.resOk = FALSE`: `try_reserve_workers` returns null or `make_parallel_query_executor_recursively` fails; every other call in the mapped code returns no error |
| interrupt / query cancel | not applicable: the decision checks no interrupt; the executor that runs afterwards is unchanged |
| lock timeout, deadlock victim | not applicable: no lock request in the mapped code |
| conditional latch failure | not applicable: no page fix in the mapped code |
| OOM | inside `in.resOk = FALSE` (the executor allocation fails) |
| crash / `kill -9` | not applicable: no durable write |
| spurious wakeup | not applicable: no condition wait in the mapped code |
| concurrent DML, vacuum | not applicable: the decision reads no row |
| checkpoint, page flush, page replacement | not applicable: no page fixed |
| HA log apply | not applicable: no replicated state read |
| nested statement | not applicable: the decision does not read the statement snapshot; a nested statement decides for itself with its own `xasl->parallelism` |
| system operation | `in.sysop`, every value |
| worker pool exhausted | `in.resOk = FALSE` |

Environment assumptions: `parallelism <= system_core_count` (`px_parallel.cpp:98` assert; `prm_tune_parameters` caps it), `hint_degree`
is -1 or in `0..PRM_MAX_PARALLELISM` (`px_parallel.cpp:116` assert). No liveness claim, no fairness.

## Mutants

| cfg | Change | Expected | Kills |
|---|---|---|---|
| `mutant-code-develop` | `Rule = "develop"`: `MIN (1, parallelism)` for a subquery without a hint (the code of develop) | `SerialBelowStart` violated | C1 |
| `mutant-degree-from-param` | a subquery without a hint reserves `parallelism - 1` workers | `OneSubqueryWorker` violated | C2 |
| `mutant-early-return` | `if (parallelism < start_degree) return 0;` at the top of the function | `HintTurnsOn` violated | C3 |
| `mutant-hint-low-on` | `PARALLEL(1)` on a subquery is taken as no hint | `HintLowOff` violated | C4 |
| `mutant-no-core-check` | the core-count check is dropped | `FewCoresOff` violated | C5 |
| `mutant-no-sysop-check` | the system-operation check is dropped | `SysopOff` violated | C6 |
| `mutant-reserve-fail-parallel` | `executed_parallelism` is set although the reservation failed | `ReserveFailSerial` violated | C7 |
| `mutant-auto-off` | a subquery without a hint never runs in parallel | `AutoOnFromStart` violated | C8 |
| `mutant-sub-hint-decides` | a `PARALLEL` hint inside a subquery block replaces the main query's for the decision | `SubHintIgnored` violated (main without a hint, `parallelism = 0`, subquery `PARALLEL(2)` → degree 1) | C10 |
| `mutant-generic-degree-one` | the generic arm keeps a degree of 1 (`degree < 1 ? 0 : degree`) | `OthersUnchanged` violated | C9 |

## Witnesses

| cfg | Reached state |
|---|---|
| `witness-auto-on` | a subquery without a hint runs with `parallel workers: 2` |
| `witness-hint-on-low-param` | `PARALLEL(n >= 2)` with `parallelism` 0 or 1 runs with `parallel workers: 2` |
| `witness-reserve-fail` | a subquery degree of 1 whose reservation fails runs serially |
| `witness-scan-parallel` | a scan without a hint gets a degree of 2 or more |

## Dead expressions

`tools/tla/tla-check` reports none for the pass, scale, mutant and witness cfgs.

## Bounds

- TLC: `parallelism` 0..3, hint -1..3, pages 0..8, cores {2, 4}, page thresholds {2, 3}; `scale-4`: `parallelism` 0..4, hint -1..5, pages 0..16, cores {1, 2, 4, 8}, page thresholds {2, 3, 5}; trace cfgs: the logged values (cores 32, thresholds 2 and 256, pages up to 494).
- Apalache (`SubqueryDegreeInd.apalache-indinv`): every `parallelism`, every hint up to 32, every page count below 128, cores {1, 2, 3, 4, 8, 16, 32}, page thresholds {2, 3, 4, 1024}.
- Not in the model: which statements make an aptr a job (`in.elig` is free); the jobs the executor runs afterwards; the `UPDATE STATISTICS` histogram scan's explicit hint of `2 x parallelism` (`histogram_sampler_sr.cpp:972`, out of scope by D4).

## Trace validation

Instrumented build: worktree `CBRD-28201-instr`, `132b68bc7f` + the fix `783dfe29d2` + `TLATRACE` events (54 added lines, no line
removed), optdebug, `libcubrid.so.11.5` sha256 `368dfe60188bfd2440334e27a41ebd8ef762b3f561c489b3d5b96762d06e9c58`. The develop variant
is the same worktree with the fix line put back to `MIN (auto_degree, (UINT32) parallelism)` (the diff against `132b68bc7f` only adds
lines), rebuilt incrementally: sha256 `ba4a4467564e196cc09a7d7a54a1f4ead35e1eb571f2d1c9c58cea12c8251b44`.

Events (`CUBRID_TLA_TRACE_FILE`): `a=Degree` is one SCAN, HASH_JOIN, MERGE_JOIN or SORT decision, logged around a nested call at the top
of `compute_parallel_degree ()` with the page threshold the type reads; `a=SubqueryExec` is the SUBQUERY degree, the reservation outcome
(`resok`: 1 reserved and executor made, 0 refused, -1 not tried) and `executed_parallelism`, logged in `qexec_execute_mainblock_internal ()`
after the decision. One event is one behavior of the spec (`SubqueryDegreeTrace.tla`: Init with `in` = the logged inputs, then Decide).
CS mode, a fresh `en_US.utf8` database per run, the 9 statements of the smoke (`UNION ALL`, two `GROUP BY` derived tables, `INTERSECT`
without a hint; `UNION ALL` with `PARALLEL(1)` and `PARALLEL(2)`; derived tables with `PARALLEL(2)`; `USE_HASH`; one derived table;
`NO_PARALLEL_SUBQUERY`) after `UPDATE STATISTICS`.

| Run | Build, conf | Events | Trace |
|---|---|---|---|
| `fix-p1` | fix, `parallelism=1` | 94 (5 SubqueryExec: 3 no hint `deg=0 execd=0`, `PARALLEL(1)` `deg=0`, 2 `PARALLEL(2)` `deg=1 resok=1 execd=2`) | accepted |
| `fix-p0` | fix, `parallelism=0` | 94 (the same SubqueryExec outcomes as `fix-p1`) | accepted |
| `fix-p2` | fix, `parallelism=2` | 95 (3 no hint and 2 `PARALLEL(2)` `deg=1 resok=1 execd=2`) | accepted |
| `fix-noworker` | fix, `parallelism=2`, `max_parallel_workers=0` (the server lowers `parallelism` to 0) | 94 (2 `PARALLEL(2)` `deg=1 resok=0 execd=0`) | accepted |
| `dev-p1` | develop variant, `parallelism=1` | 94 (3 no hint `deg=1 resok=1 execd=2`: the defect) | accepted by `Rule = "develop"`, refused by the fix at event 59 (`reject-develop-run-on-fix`, depth 59) |
| `fix-p1` | — | — | refused by `Rule = "develop"` at event 59 (`reject-fix-run-on-develop`) |

Branches no run reaches: `in.cores <= 2` (the host has 32 effective cores; `os::resources::cpu::effective ()` reads online CPUs and the
cgroup cpuset and quota, not the thread affinity), `in.sysop` (no statement of the runs runs inside a system operation), MERGE_JOIN (no
sort-merge join of list inputs above the threshold), `in.elig = FALSE` (not logged: the event sits inside the job check). The fix does not
change these branches; they are checked by the model only.

C10 is not in these traces (the events log the top-most hint only). Its runtime evidence is the scope smoke (CS, optdebug fix and develop
`fcf619e9b6`, `UNION ALL` of the two tables and two `GROUP BY` derived tables, `parallel workers` under `UNION` / `SUBQUERY (uncorrelated)`):

| Statement | `parallelism=4` fix = develop | `parallelism=1` develop | `parallelism=1` fix |
|---|---|---|---|
| M1 main `PARALLEL(0)` | off (branch scans 2, by their own rule) | off | off |
| M2 `PARALLEL(0)` inside each branch | on (branch scans serial) | on | off |
| M3 `PARALLEL(2)` inside each branch | on (branch scans 2) | on | off (branch scans 2) |
| M4 main `PARALLEL(2)` | on | on | on |
| M5 `PARALLEL(0)` inside each derived table | on | on | off |

The same runs record the `UPDATE STATISTICS` histogram scan at `parallelism=1`: `SCAN pages=493 hint=2 par=1 deg=2` (D4, out of scope).

## Counterexamples

| cfg | Trace | Classification |
|---|---|---|
| `mutant-code-develop` | `in = [type SUBQUERY, hint -1, par 1, cores 4]` → `deg = 1` | the defect: every step maps to `px_parallel.cpp:153` `MIN (auto_degree, parallelism)`; reproduced on develop `fcf619e9b6` release and optdebug (`parallel workers: 2` at `parallelism=1`) and by `dev-p1` |
| every other mutant | the violation its row names | expected; no counterexample from a correct-variant cfg |

## Result

- 2026-12-04, `tools/tla/tla-check docs/tla/CBRD-28201/` → `RESULT: OK` (24 cfgs), run dir `.git_ignored_dir/scratch/tla/CBRD-28201-20261204-165101-1660925`.
- TLC: main 19320/12880 states, depth 2; `scale-4` 146160/97440, depth 2; 10 mutants each violate the property their row names; 4 witnesses reached; 5 recorded runs accepted, 2 cross runs refused at event 59.
- Apalache: `SubqueryDegreeInd.apalache-indinv` passed (IndInv, C1-C10 included, inductive for every `parallelism`, every hint up to 32, every page count below 128, cores {1, 2, 3, 4, 8, 16, 32}, thresholds {2, 3, 4, 1024}).
- TLAPS 요청 없음.
- Engine: fix `783dfe29d2` on develop `132b68bc7f`; trace builds as in "Trace validation"; C10 runtime evidence: the scope smoke table above.

```
spec sha256:
54788be6295b0799dbc4bf2a55a151a355473057da030f37f975cd583a8d7898  SubqueryDegree.tla
c024d6043bba269cbb3d8714a0cfaf62d09afb1e9e428c64dffc14c086ce9927  SubqueryDegreeInd.tla
21efacbda68df4c540220dcae265f0776fe1763a27d95bdfd37ac709ce9709b9  SubqueryDegreeTrace.tla
29095e71d1e1a214f233635ca824d538e5f282351f1fb1acc97919ea0b851cb8  SubqueryDegreeTraceData.tla
695e8b85539f5a2a14bbf37a028efef2fb8bc1e2bcf055c2b40abc5fd0714f43  SubqueryDegree.cfg
f3bce86b3d7895e1dd4e26420d6a843a5cdf5b8d9c65c6e76f6437ad070404d9  SubqueryDegree.mutant-auto-off.cfg
5cd7085487fcfdfa0d433345442af88ff0fe6544dc7520e60afae7ccdcaf9610  SubqueryDegree.mutant-code-develop.cfg
f438661d391f323db24740f5879817e34038b420c01703ac6a71f2fd167678f1  SubqueryDegree.mutant-degree-from-param.cfg
5f9bbe06ad594b08a784793707d4490e07d20787159adddf3076060ae2ae28e5  SubqueryDegree.mutant-early-return.cfg
0e7db5ad5c81bd16c7dc0f0842f6401ad07b51500ab73cb4df311c77e4aa07bd  SubqueryDegree.mutant-generic-degree-one.cfg
0fc11cd6f14f79699206dc0eec5712e0ce607a9efd68cde518f545d13fea197a  SubqueryDegree.mutant-hint-low-on.cfg
e45c047a7404303ef1666d03c85cfafcb68f00d5898b406a8ff52d9394fd6e95  SubqueryDegree.mutant-no-core-check.cfg
b6cb52eab133983bcef5f6bffad8f27b02253c3b1cd64c84d9aa9f1244253c7b  SubqueryDegree.mutant-no-sysop-check.cfg
22895ab1298f29425d98520bbee6fee5a7013ef72c0ba5f3cdaed4eb6182d926  SubqueryDegree.mutant-reserve-fail-parallel.cfg
5bcbf2bd81ee5276ec88681a49c5b6a77cba20fd79c21556d0051a2ce80d6a74  SubqueryDegree.mutant-sub-hint-decides.cfg
3773b3ec2914d1e853e0f0549dd03d85bec7085fcbef7e319762b3b00cad8fe4  SubqueryDegree.scale-4.cfg
1c52406ca4c837d7c009c280242173fa97ad5142e0490a7d534e8f44f15b5768  SubqueryDegree.witness-auto-on.cfg
4f1c042b7f8d4e7a3afd0858441719bc9d1c5d07db1ec4471354d4ce9f8dad56  SubqueryDegree.witness-hint-on-low-param.cfg
cfad611083cee26443815b2d06a8f4cd71d43be92288457d24e244050619ac27  SubqueryDegree.witness-reserve-fail.cfg
fe63b4819fc20d167d9c5c6969e86ecc4e79cf4737526424dda2c6ecfd655318  SubqueryDegree.witness-scan-parallel.cfg
0d313364830eb0d88926c3c4073a6715cce7e6811b734ed6be62f6a339ce0a1f  SubqueryDegreeInd.apalache-indinv.cfg
128e422c4fe5ffc4fa3a50a8d749f87f896b5d31eb5a5e9e377ff39875b0a286  SubqueryDegreeTrace.reject-develop-run-on-fix.cfg
a820f83c79e821cd52598841092278ac85aa632a07d6770e4b3440eaa61b0a3a  SubqueryDegreeTrace.reject-fix-run-on-develop.cfg
cd3e67f5109cca048de6becdc25009dbb992dd335eda9212fd9f7100bc3793ec  SubqueryDegreeTrace.witness-trace-code-develop.cfg
8d09aaa8975dd855c39a57966af6c769801f0b236c3133613258491a9e853810  SubqueryDegreeTrace.witness-trace-fix-noworker.cfg
c545c26ac10510a338dd9d16bdae06ae6b8539aff218629b87756443bd729abc  SubqueryDegreeTrace.witness-trace-fix-p0.cfg
0f5f80d9542f5d1f16dcfeb4e7cf0ed40764e555ea97b13d397fa5fbd8650fb8  SubqueryDegreeTrace.witness-trace-fix-p1.cfg
798912cd0949623d298aa36a7f191cd0b7e91fdb9f3a3cbe32ceb3bc77ce1083  SubqueryDegreeTrace.witness-trace-fix-p2.cfg
492e738c5e3be22e6d3d08ac70124533dac4dc358a733bf07c048536c096fc1e  MAP.md
```
