# PITFALLS — the cases behind the rules

`### P<n>` holds the cases that paid for the rule marked `(P<n>)`. The rule itself is only in `SKILL.md` or a file that `SKILL.md` names.

For a new case, add one `- Case (YYYY-MM-DD):` line under its rule. For a new rule, write the rule in `SKILL.md` and its entry here in the same commit. A `Case (reason)` line gives the why of a rule.

## Context (Step 2)

### P1 — develop drift since the merge-base
- Case (2026-10-08, PR 8085): the PR's CI and the fail-before run both used its merge-base; #8051 had merged that morning into the same memoize code. `tc/pr-8085` on the latest develop tarball showed two runtime-decided answers that would flip after the sync — a blocking TC finding the merge-base evidence could not show.
- Case (2026-10-13, PR 7834): the user on skew NOKs: "어차피 자기 버전에 맞는 tc 커밋따라갈거니까 리뷰달지말고".
- Source: memory:review-check-develop-drift, memory:unspecified-order-change-needs-spec-note

### P2 — a TC-only PR is reviewed on local containerized CTP, never a draft CI engine PR
- Case (2026-10-06, cubrid-testcases#3642 / private-ex#4312): I proposed skipping CI because a local optdebug run already showed the result; the user: "Q3 작업 생략하지말고 하고, CI가 optdebug로 도니까, 이게 크래시가 나면 안되거든? Q3 작업을 증거로 리뷰 하자." A case that crashes cub_server on CI's optdebug build is a problem for the TC PR even when the crash is a known engine defect (CBRD-27557).
- Case (2026-10-14, #8163): pushing `tc/pr-<M>` during the bot's ~73 s clone made its `--force-with-lease` fail ("TC Branch Sync Failed") and no private-ex draft PR appeared. Wait for the bot's init commit first. Closing the engine PR makes the bot close its TC PRs and delete both `tc/pr-<M>` branches.
- Case (#4431): the author's develop merge resolved the planned Blocking item during the hours-long CI wait; the item was dropped only because the head was re-fetched before posting.
- Case (2026-11-26, private-ex#5139 / closed #8769): supersedes the draft-PR workflow above; after opening draft CI-only engine PR #8769 per the old rule, the user instructed: "이거 다시는 하지말고 연 pr닫아." Containerized `just ctp` against the downloaded develop CI tarball (`optdebug` and `release`) provides CI-parity optdebug coverage without opening upstream draft PRs or triggering gha-ci.
- Source: memory:tc-only-pr-review-ci-evidence

### P26 — release-line TC PRs have no optdebug build
- Case (reason): `CMakePresets.json` had release, debug, coverage and profile only before CBRD-27049 (`dab6cf7c38`).
- Case (2026-10-30, cubrid-testcases#3948 / private-ex#4648, backports to release/11.4): a worker was launched for an optdebug build of `52d4301a2`; the user: "optdebug 빌드 안될텐데근데". The worker was stopped before building and relaunched on release; both TC PRs passed there (sql 2/2, shell 3/3).
- Case (2026-12-16, cubrid-testcases#5134, CBRD-26889 TC-only): `just build optdebug` of the pre-fix parent `ffdfdf749d` (2026-06) failed with `No such preset ... "optdebug"`; a release build of it showed Case 1 as sscan and an incremental release build of the fix `b9450b981e` showed iscan, matching the PR's 2248/2251 table.

## Reading the diff (Step 3)

### P3 — an assert is a claim about every call site
- Case (2026-10-04, #377 gate 1, self-caught): `assert ((item->flags & DOMAIN_PLAN_ITEM_COMPARES) != 0)` inside a helper the stream walk calls for every arith node; items without compares are the normal case. I called it "belt and braces" and passed it; release was unaffected, the optdebug CTP gate found it at once — one full gate (~45 min, 190 GB of cores).
- Source: memory:review-asserts-are-claims

### P4 — "inside its own or a re-entered sysop → serial" is settled
- Case (reason): PR 8424 (CBRD-27938) ended the serial decision that another thread's short system operation (a sibling's temp file) used to cause.
- Case (PR 8046, CBRD-27492 grill): I proposed narrowing `compute_parallel_degree()`'s `is_under_sysop()` gate to the statement-level sysop because sibling workers' internal sysops (temp file creation) also fire it. The user: "걍 sysop 랑 엮여있는 작업중에 병렬질의를 안하는게 근본적으로 맞는 처리임", and on the plan-level MERGE block: "직렬로 막는게 맞는데, 그럼 이걸 논의할 필요가있나?"
- Case (2026-11-06, PR #8424 CBRD-27938 grill): the PR narrowed the gate to the owner being this thread, empty, or a thread registered in the PL session; TLA+ (`px-sysop-gate`, TLAPS 641/641) and instrumented runs (base 7 serial-by-sibling decisions in 15 runs, head 0 in 16) showed it safe. The user accepted the narrowing: "응 전부 추천대로".
- Source: memory:no-parallel-under-sysop-principle

### P5 — worker → leader error handoff
- Case (2026-10-11, CBRD-27592): the no-logging index build's worker swapped its -670 into the leader while the leader served page refills; optdebug `file_header_sanity_check` (`er_stack_push`/`pop` inside `file_alloc_multiple`) dropped it in the pushed level, and `sbtree_load_index` hit `ASSERT_ERROR` with no error (1 of 5 runs, 3 M rows). The user, approving the holder redesign: "px scan 쪽 방식이 맞는거야."
- Source: memory:px-error-handoff-store-then-adopt

### P6 — XASL streams are an on-disk format
- Case (2026-09-22, map #312 / #318): both facts were found while charting the domain-pin campaign (`class_object.c:847`, `db_vdb.c:2277`); Strategy A (domains in the stream) rested on the first, the verification-boundary design on the second. Adding a bit to the already-packed `regu->flags` int is layout-neutral.
- Source: memory:xasl-stream-layout-is-on-disk-and-invalid-xaslnode-recompiles

### P33 — shared mutable PT_NODE flags and deleted defensive guards
- Case (2026-11-25, PR #8627, CBRD-28032): `qo_plan_mark_bitmap_heap` marked the shared `PT_NODE *spec` during `START WITH` planning and a later commit removed `ACCESS_SPEC_UNSET_FLAG`; the `CONNECT BY` iterative scan reused that spec and executed `SCAN (bitmap heap lookup)` 4,001 times even though `EXPLAIN` showed a key-order `iscan`.

### P7 — Windows is not a constraint on develop
- Case (reason): CBRD-26051 removed the CircleCI and Jenkins Windows jobs.
- Case (2026-10-08, PR 8120): the first fix bound a NUL-terminated copy because `cascci.def` does not export `cci_bind_param_ex`; a reviewer proposed `_ex`; the user pointed out Windows is EOL, so the copy had no justification left. The CCI sub-drivers (ODBC, OLEDB, ADO.NET; APIS-1006) still ship for Windows — client only.
- Source: memory:windows-unsupported-from-guava

### P8 — prototypes sit in definition order
- Case (2026-09-22, PR 7866, youngjinj: "함수 선언 위치가 적절하지 않아 보이는데"): I moved the prototype to the end of the block; the user: "그게 기존 큐브리드 코드 컨벤션과 맞아?? 좀 자세히 보고 처리하지". An amend, a force-push and a reply edit to fix. Check: dump `^static .*\(` order against `^[a-z_0-9]+ \(` order with awk.
- Case (2026-12-08, PR 8943 r3, hgryoo 4836899282: "이러한 구조체는 헤더의 중간에 들어가지 않고 ... 헤더 시작 지점에 정의합니다"): `LOG_TRAN_CLIENT_NAMES` sat among the `logtb_*` prototypes of `log_impl.h` since r1; rounds 1 and 2 ran the Step 3b scan and did not look at where a new type was defined. Check: list the new `struct`/`typedef` lines of each changed header and compare their position with the header's other type definitions.
- Source: memory:prototype-placement-follows-definition-order

### P9 — develop's behavior is a measurement
- Case (2026-10-25, PR 8213 Q19): I claimed "develop cuts 35203 to '3'" without testing; the user: "develop이 숫자를 저렇게 잘라서 비교한다고??", then "뭐 자꾸 안한게 생기냐, 근본원인코드 파악해서 develop이랑 스펙 맞춰". The claim and its rationale (numeric compare) were both false.
- Source: memory:verify-develop-claims-before-stating

### P10 — a truncated diff proves nothing
- Case (2026-10-20, CBRD-27583 7c): `diff | head -8` showed only the two expected `typeof` lines; lines 22–34 — analytic MAX/MIN over the retyped column returning NULL in release, a real wrong answer — were cut off and found one build later.
- Source: memory:truncated-diff-hides-defects

### P11 — an order SQL does not define is not a defect
- Case (2026-10-13, PR 7834): the user asked "connect by가 어떤 순서를 지키는게 db의 스펙아니야?"; Oracle, Db2, Informix and the CUBRID manual guarantee only the hierarchical order. Then: "내리지만, jira에 spec 변경에 추가해달라고 작성하자."
- Source: memory:unspecified-order-change-needs-spec-note

### P12 — a regression-fix PR restores, it does not repair
- Case (2026-10-12, PR 8130 / CBRD-27590): bot reviews flagged a LIMIT shortfall and rows moved out of the key range; both gave the same answer on develop's heap-reading index scan. I had approved a recheck and coded a LIMIT give-back (dead: the btree clears its position at key limit) — a wasted gate round. The user: "이 pr에서 고치려고 하는건 그 전 pr 때문에 영향받아 동작이 바뀌는것을 고친거잖아 … develop에도 이미 있던 결함을 고치려고 하는거 아냐? 그러면 처리할 필요가없어."
- Case (2026-10-12, PR 8140): a qlist-count mismatch on the clone-failure path the PR added; fault injection showed the server died there first on a develop-old `QFILE_FREE_AND_INIT_LIST_ID`. I called it out of scope; the user: "따로 등록이 아니라 어디 이슈에서 같이고쳐야하는거아냐?" — fixed in the PR.
- Source: memory:regression-pr-scope-excludes-preexisting

## Runtime verification (Step 3c)

### P13 — verdicts on query output
- Case (SSOT §1.1, §1.3): raw-stdout md5 and `MD5(GROUP_CONCAT())` flagged row-order and format differences as corruption, and `;trace on` lines mixed into the rows made timing differences look like mismatches; an aggregate-only harness missed rows dropped on the client transfer path, and a hash-match miss in a 1:1 join never showed in the aggregate.
- Source: CUBRID_SSOT.md §1 실수 1, 3

### P14 — parallel must be proven
- Case (SSOT §1.2): "serial == parallel passed" when both sides were serial — `parallelism=1` alone left the parallel sort at 8 workers via `max_parallel_workers`; an aggregate wrapper (`COUNT(*) FROM (SELECT DISTINCT …)`) silently serialized the inner operator and dropped its ORDER BY.
- Source: CUBRID_SSOT.md §1 실수 2

### P15 — races and fixes are counted
- Case (SSOT §1.4, §1.5): a single PASS was used to clear a nondeterministic regression; a fix landed without a prior failure capture and the wrong root cause stayed on record for the next worker.
- Source: CUBRID_SSOT.md §1 실수 4, 5

### P16 — what each verification tool cannot see
- Case (reason): The resource tracker's leak checks are per-request in CS mode only, so an SA `csql -S` pass proves nothing about leaks.
- Case (SSOT §1.6): a selftest passed in SA mode while the same query crashed a live server; heap corruption in release was a silent SIGSEGV with a 0-byte core. 2026-08-06: a gdb attach session itself produced a `core.cub_server` during CBRD-27181 QA — live attach banned since; offline core reading stays allowed. Without 64-bit libasan the ASAN gate is `valgrind --leak-check=full --track-origins=yes`.
- Case (2026-12-15, PR 8848 CBRD-27791 OOS read-ahead): `cubrid statdump <db>` printed 0 for every counter (`Num_data_page_fetches` included) around a live query, so the read-ahead counter could not prove the path fired. The per-query counter came from csql itself: `communication_histogram=yes` in the conf, then in the `-i` file `;.hist on`, and `;.clear_hist` before / `;.dump_hist` after each query; on a buffer warmed by an earlier run every query showed `Num_data_page_read_ahead = 0` with `ioreads = 0`, and only a server restart (cold buffer) showed 2246 and 1597 hinted pages against 0 with the feature off.
- Source: CUBRID_SSOT.md §1 실수 6

### P17 — gha-ci flakes
- Case (2026-10-01 → 10-27, PRs 8022/8034/8106/8137/8159/8213/8235): recurring PR-independent shell cases — `bug_bts_14305` (`kill 1` on a background csql), `temp_enc_06` (two server starts straddle a minute boundary, so the two TDE lines land in two `.err` files; 8 of 161 runs), `bug_bts_15156` (`cub_server` > 18 % CPU in a 5 s `top` sample), `bug_bts_15489` (vacuum sleep 60 s), `cbrd_20759/hide_cubrid_replay` (55 runs), `issue_11202_temp_volume_create` (41), `bug_bts_6199`, `cbrd_23768`, `bug_bts_13242` (lockdb dump timing), `cbrd_26564` (8 of 14 runs across six PRs), `cbrd_23842_cdc/oper03` (LSA arithmetic), `cbrd_23990_qcache_overflow` (a TC assumption: `qfile_list_cache_cleanup` skips entries another transaction holds open), `cbrd_26123` (`grep -o "0.00"` matches a pid containing 0000), `_enhance_1006` (loaddb error-report race, 3 of 5600), `cbrd_26280` (loaddb -C status-poll race), `cbrd_21506_backupdb` (`restrack_assert` MIDXKEY leak during online index × backupdb, 12 of 1460 runs), `cbrd_27120` (CBRD-27263 `pgbuf_fix` fast path vs vacuum waiters, 1 of 122). sql: `_01_no_data_filter.sql` (heap order of a LIMIT-offset subquery without ORDER BY), `cbrd_25717` ×9 + two shell cases (TC answers made on an older build + a develop core, every run since 2026-10-02 until fixed). CI "stuck" with the build contexts pending after a cancelled run: `gh api repos/CUBRID/cubrid/commits/<sha>/statuses`, then post `/run all` again.
- Case (2026-10-10, PR 8022 b3dca26dd): `cbrd_25717_agg_inline_view_parallel` `memory+hybrid` → `memory` failed 4/4 in CI on that head and 0/13 on other heads (Fisher p≈0.0004) while 8/8 passed locally on 64 CPUs. I first called it the flake. Resolved by the 32k TC (#3661); a local pass on 64 CPUs does not clear a head that fails in 8-CPU CI pods.
- Case (2026-10-14, PR 8159): `cbrd_27401` ran 907 s alone, so a loaded 50-shard run crossed CTP's 1200 s limit (13 of 30 runs); reverted and resubmitted without `--check-btree-entries`.
- Case (2026-10-29, PR 8311 8f644ec56): all 11 `sql/_36_guava/cbrd_27381/*` cases NOK in run 40824940519. The TC had merged into testcases develop (876b70cb1, 05:18Z) while its engine PR #8209 was still open, so every PR whose `tc/pr-N` synced develop after that fails the whole dir; #8318 (run 40827759161) failed the same 11. A whole-dir NOK of one CBRD: look up that CBRD's engine PR state before reading traces.
- Source: memory:gha-ci-shell-flaky-cases, memory:gha-ci-cancel-leaves-build-pending

### P30 — a head past its last CI runs the TC dirs locally
- Case (reason): A later commit that changes plan shapes leaves existing answers stale, and neither the author's last CI nor an approving TC review shows it.
- Case (2026-11-06, PR 6466 r3 at f1f4f21ea): the last `/run all` was 10-29; commit 0cb8b988a (11-05) let a non-covering function index scan keep key filters, so 8 existing answers (`bug_bts_7088`, `cbrd_25164`, `cbrd_24795`, `cbrd_26266`, four `function_based_index_select_basic_*`) turned `sargs` into `filtr`, one also changing the chosen index. TC #3865 was already approved by another reviewer; only the local 8-dir run (675 cases, 9 NOK) showed it.
- Source: session 2026-11-06 PR 6466 review

### P32 — differential runs prove nothing without path activation and EXPLAIN/TRACE agreement
- Case (2026-11-25, PR #8627, CBRD-28032): early differential fuzzing rounds returned 0 row diffs while queries silently fell back to serial scan or tiny LZ4-compressed tables and never hit the target path; conversely, a `CONNECT BY` query returned identical rows on BASE and HEAD while `EXPLAIN` showed key-order `iscan` and `SHOW TRACE` revealed 4,001 iterations of `SCAN (bitmap heap lookup)`.
- Case (2026-12-18, PR #9212 r6, CBRD-28710): probe P1 aimed a forwarding view y (20000 rows) at the build input of `/*+ ORDERED USE_HASH(y) */` under an ordered x (5000 rows); the trace's `HASH BUILD` scanned x, not y, and y's scan of its ordered list stayed serial, so P1 tested the probe side; a Python simulation of the join output over the table's data matched the order signature only with y as the probe. Shrinking the build side (y to 5000 rows, x to 20000) put y under `HASH BUILD` with `parallel workers` on its scan, the shape the review needed.

### P34 — CUBRID test-data and CLI traps that silently invalidate repros
- Case (2026-11-25, PR #8627, CBRD-28032): `REPEAT('x', N)` compressed below `parallel_scan_page_threshold` (100) under LZ4 and B-tree prefix compression, silently serializing `PARALLEL(4)` until replaced by concatenated `MD5(...)` strings; multi-statement `csql -c` and `csql -S` returned `NULL` for `SHOW TRACE`; `USING INDEX` before `GROUP BY` failed syntax; `index_scan_key_buffer_pages` and `parallel_scan_page_threshold` failed `SET SYSTEM PARAMETERS`; default auto-commit hid MVCC snapshot reuse; and normal MVCC headers capped live slots below 640 without `DONT_REUSE_OID` plus delete/insert churn.
- Case (2026-12-18, PR #9274, CBRD-28753, work session cbrd-28753): to count how many ascending VSID runs a heap scan's page bitmap had, `select t from t` on a `DONT_REUSE_OID` table ran 6 minutes over 1,850,000 rows and printed `dba.t` per row in every csql output mode (plain, `-q`, `-l`), never an OID; `cubrid diagdb -d 1 -o <file>` in SA mode dumped the heap's partial and full table entries in table order in seconds (2 runs for the reused-sector heap, 1 for the grown one).
- Case (2026-12-21, PR #9333, CBRD-29150, work session cbrd-29150): the author compared 435 TC files with a NULL in an IN list by running them through `csql -S` on develop and on the fix, and found all equal; `cbrd_28283.sql` Case 17 (`cb in (1, null, 9)`) prints its plan with SET TRACE ON, which `csql -S` returns as NULL, so the plan change went unseen. `just ctp sql` over 565 case files picked by an IN-list grep (host variable, NULL, ENUM) on both builds showed it: merge-base 565/565, head 564/565 — the key range's OR terms came out in written order, results unchanged, answer lines 607 and 609 stale.

### P37 — the TC verdict reads the sql_by_cci list too
- Case (reason): The CCI driver prints other digits for DOUBLE and FLOAT than the JDBC run of `test_sql`.
- Case (2026-11-30, PR #8620 r2, CBRD-28183, TC #4310): gha-ci run 45948258705 passed `cbrd_28183` in `test_sql` and failed it in `test_sql_by_cci` on two result lines (`avg(o_amount)` 49.74812240235277 vs 49.748122402, a FLOAT key 1.6777216E7 vs 16777216.0); the first round had judged the TC from a local `just ctp sql` run only.
- Source: session 2026-11-30 PR 8620 review

### P62 — a TC case reused a cache entry an earlier recompile had replaced
- Case (reason): A pass on develop does not show that the case reached the cached plan.
- Case (2026-12-17, TC PR CUBRID/cubrid-testcases#5066 r3, CBRD-27485, work session cbrd-27485): rounds 1 and 2 approved Case 11 "on the plans cached without trace", but Case 6 had run the same text with `/*+ recompile */` and trace on, so the entry Case 11 reused was the traced one (plandump: same sha1, Recompiles 0 -> 1); bagus-kim caught it. The fixed case (alias `r`, its own untraced runs first) aborted 3/3 on a local d4385858be optdebug build in `pruningset_to_spec_list` via `parallel_scan::task::initialize`, the defect's second path, while the old order died earlier at Case 6 in `scan_reset_scan_block` (`s_id=0x118`), the first path.
- Source: review session judgment
- Case (2026-12-21, TC PR CUBRID/cubrid-testcases#5259 r1, CBRD-27588, work session cbrd-27588): Case 8 runs Case 1's text without `/*+ recompile */` (plandump: same sha1 `6ec6862e`), but the `drop serial s_seq` between them removes every plan that uses the serial (`xserial_decache` -> `xcache_remove_by_oid`, plandump Deletes 2), so Case 8's first run compiled a new entry and its second reused it (reference count 6 -> 12, 5 clones); the header held. An earlier statement of the same text is cut off by a DDL on an object its plan lists (a serial, a table) between the two.

### P63 — a case added for a review-found defect passed on the head that had the defect
- Case (reason): A covering index scan left by an earlier `create index` skips the sort, so the case can step around the defect's path; a pass on the fixed head or on develop proves nothing.
- Case (2026-12-17, PR 9191 r2 / TC PR CUBRID/cubrid-testcases#5015, CBRD-28839, work session cbrd-28839): Hamkua found a wrong result of the correlated subquery result cache on f29cb75024; the author fixed it in 7f6e99a405 and added Case 17 "to guard" it. `just ctp sql _36_guava/cbrd_28839` passed on the f29cb75024 debug tarball too: Case 17 ran after Case 16's `create index i28839_a_v (v, id, g)`, so its block read `t28839_a` by a covering index and skipped the ORDER BY (trace `covered: true`, no ORDERBY), and the moved item and the cache key never came into play. With `drop index i28839_a_v` before Case 17 and one `0` block in the answer, an adhoc run failed on f29cb75024 (rows id 2, 3, 5) and passed on the head merge build b067b26d38; review 6385478938 asked for it.
- Source: review session judgment

### P64 — a read-ahead gain measured on one layout read as a gain on every layout
- Case (reason): The kernel's own readahead already reads a contiguous run, so a hint gains only where the named pages have gaps and costs its look-ahead everywhere else, cold included.
- Case (2026-12-17, PR 8848 r2 / CBRD-27791, work session cbrd-27791): the author's cold numbers came from a fixture with three OOS columns of which the query reads one (`perf_overflow_22000`, 32.89s on develop -> 3.68s on perf-node0). A table with one OOS column loaded in row order read at disk speed on develop (2.62s cold, 1329MB) and the head was 2.77s, its range disjoint over 4 rounds; the OS-cached state cost +2.8-7.6% on every layout. A three-line variant that returns no hint for a window whose sorted VPIDs form one run (local release builds, same run) kept the overflow gain (3.64s) and removed the contiguous-layout cost (2.63s cold, OS-cached 0.925s -> 0.87s), and only then went into the inline (review 6388403376).
- Source: review session judgment

## TLA+ verification (Step 3d)

### P27 — the TLA+ step ends at RESULT: OK
- Case (2026-11-06, PR #8356 CBRD-27866): while the per-row partition walk model had its first TLC passes and no inductive check or proof yet, the user asked "tla+ 모델링만 하는게 아니라 그걸로 검증까지해야하는건 알고있지?" and "1.6버전으로 하고잇는건알고잇지?".
- Case (2026-11-06, rule review): the user took TLAPS out of the default gate ("내가 명확히 검증해줘 라고 하지 않는 이상 TLAPS는 빼자"); a review proves only when the user's own message asks for it (`cubrid-tla` P48, ADR 0046).

### P28 — every engine PR's model carries a trace
- Case (2026-11-06, PR #8356 CBRD-27866): the per-row partition walk touched a lock only through a re-granted IS_LOCK, yet the four recorded runs of the instrumented 60058202c build found three model errors (a re-executed subquery builds a new memo, ANTI is entered again after its row goes through, the first outer row is rewound twice) and one behavior the PR text did not state (an out-of-range range key walks every partition), posted as Q2. The user: "trace validation은 필수로 해서 커밋+푸쉬좀".

### P29 — an optimization is not turned off to fill a value develop never had
- Case (2026-11-06, PR #8364 CBRD-27870 r3): to put a value into the hidden ODKU column, the head cleared `agg_optimized` at generation, skipped the count-only scan and set `CANNOT_PARALLEL_SCAN` for the flagged BUILDVALUE; the r3 draft called it Non-blocking and only asked for a JIRA line. The user: "AGL이나 MINMAX 최적화안되는거자나", then "C로가야돼 다막으면 그 기능 deprecate한다고하던가". Release, 1,000,000 rows, `insert into tt (id) select max(s.g) + 1 from big s on duplicate key update c = s.c`: develop 1.31G instructions:u with `c` NULL, head 4.0G with `c` = 'v999739' (the last scan row, not the MAX row). Posted REQUEST_CHANGES 5794917472: fast path and parallel stay develop, only the page-batch decline (the #8196 regression) and the per-row copy stay.

## Writing the report (Step 5)

### P36 — verify the report-template.md heading skeleton before saving
- Case (2026-11-25, PR #8627, CBRD-28032): after multi-round investigation and context compaction, a draft report drifted from `report-template.md`'s exact `##` heading order until checked line-by-line against the template.

## Rendering and posting (Step 6)

### P18 — `NIT:` marks trivia only
- Case (PR 8046): following the old Step 6 mapping ("every Non-blocking → `NIT:`"), the index-scan coverage comment went out labelled `NIT:`; the user, before posting: "2번째는 NiT가 아냐. 그것만 수정하고 제출해줘 리뷰."
- Source: memory:nit-only-for-trivial-review-items (this rule replaced the earlier mapping on 2026-10-28)

### P19 — no process asks to other teams
- Case (2026-10-20, PR 8215 / CBRD-27670, beyondykk9): the user struck the attachment ask ("달지마. 다른팀 컨벤션은 달라."), both author questions, the regression-TC ask (both TC PRs were empty drafts) and the "/run all, gha-ci has not run" ask ("둘다 달지 마").
- Source: memory:review-no-process-asks-other-teams

### P20 — an alternative-architecture proposal gets an issue, not a promise
- Case (2026-10-08, PR 8022, shparkcubrid's compile-time bind-type-signature plans): "리팩토링 하면 된다는 식" read as a promise to do the work; the user wanted the proposer to own the evaluation and the merge unblocked. Filed by the user as CBRD-27583 (assignee shpark).
- Source: memory:design-proposal-reply-issue-and-assign

### P21 — "it looks cut off" is about the user's client
- Case (2026-09-28, TC PR #3590): 39 comments verified byte-identical through REST, GraphQL and body_html, reported "not cut"; the user answered with a phone screenshot: "이게 안잘린거라고??".
- Source: memory:check-display-where-user-reads

### P25 — heads are re-fetched right before posting
- Case (2026-10-30, PR #8318 CBRD-27794): between analysis and posting the author rebased the engine PR (c75b1c11a -> 72ad4e886, range-diff all `=`) and pushed TC commit a5fc0dd91 that deleted the stray file behind the planned Request changes; the TC was approved after a one-case `just ctp sql` PASS with 0-line diff on the new answer.
- Case (2026-12-17, PR #9278 r3, CBRD-28844): between the r3 runs on c0af23dff and posting, the author merged develop (05d21083, private-ex #5886 be944eac) to resolve a `system_parameter.c/.h` conflict with CBRD-27508; range-diff showed the four PR commits all `=`, and only the effective-diff comparison showed what the merge changed in the PR (2 lines: the two parameters went before develop's HA parameters, so `PRM_LAST_ID` stayed develop's), which the enum, `prm_Def` and the TC answers were then checked to follow.
- Source: session 2026-10-30 PR 8318 review

### P35 — paginate PR comments and deduplicate local peer-session handovers
- Case (2026-11-25, PR #8627, CBRD-28032): unpaginated `pulls/<N>/comments` stopped at 30 items and missed a newer reviewer comment on page 2; during live handover to a peer Claude session editing the PR worktree, checking `git -C <peer> log`/`status`/`diff` and paginated PR comments first avoided duplicating already-fixed or externally-reported items.

## Replying on your own PR

### P22 — replies read like a CUBRID reviewer
- Case (2026-10-27, PR #8213 round 10): after the decisions the user said "말투는 /cubrid-pr-review 말투" — the tone, not the review procedure.
- Source: memory:pr-replies-use-pr-review-voice

### P23 — an external review is verified before it is acted on
- Case (2026-09-27, map #312 review): the user first asked to register the review as a ticket, then mid-turn: "리뷰 검토 및 실제 결함이 맞는지 원래 어떤 의도로 코드를 작성했고 그때 뭘빼먹었는지 검토해서 나한테 보고해". Verification changed the picture: F2 was 31× slower than develop at K=1024 (heavier than the review's P2), Q1 was a lost handover (#336 → #340), and a new boundary surfaced.
- Source: memory:verify-external-review-before-acting

### P24 — reviewer-suggested asserts
- Case (2026-10-06, PR 8022 round): the user: "일단 넣어보고 assert 터지면 빼는걸로 하자. ctp sql 돌려보고 리뷰어 추가제안한 assert 가 터지는 건의 sql 케이스를 가져와서 이 건에서 터지니 안넣겠다. 라고 반박하고 안터지면 넣고." and "assert를 넣었을때 optdebug 기준으로 core 가 발생하는 sql tc가 있는거아냐? 그거 넣으면 내가 pr을 어캐머지하냐?" Upstream CI runs the TCs on optdebug, so one firing assert blocks the merge.
- Source: memory:reviewer-asserts-try-then-drop

### P31 — a leader-made result is checked in a parallel scan worker's clone
- Case (reason): A `px_scan` worker gets from the leader the precomputed scalars, the joined scans' lists and, since PR 8440, the CTE lists; a result that is not handed over reads as empty.
- Case (2026-11-25, PR 8440 2nd round, CBRD-27351): the PR moved a view read twice onto the statement's CTE (PR 8556's CTE-first path). On develop a worker of a parallel scan re-ran the whole view body in its clone and got the right rows; with the PR the same predicate subquery read the clone's never-run CTE: `t.k in (select b.k from v b) or t.x = -1` and a scalar pushed into a hash join input returned 0 rows (develop 300000 / 255151, optdebug CS 3/3). The WITH form failed on develop too. The user had the reviewer fix it in the PR (`capture_cte_lists` / `bind_cte_lists` / `unbind_cte_lists`, pushed as 15c85d03f1 with maintainer edits).
- Source: memory:pr8440-cbrd27351-review-state

### P38 — shell DIRs and review-only shell cases in just ctp
- Case (reason): ctp-run refuses `shell/_06_issues/...` as not in the scenario, and an adhoc tree has no `shell/config` exclusion list, hence `EXCLUDE=''`.
- Case (2026-12-02, PR 8873 CBRD-28503): `just ctp shell shell/_06_issues/_26_2h/cbrd_28503` stopped with `--only path not in the scenario` for both the merge-base and head runs; the same run with `_06_issues/_26_2h/cbrd_28503` went through. The review-only shell cases for the TLA+ trace recording then stopped with `exclusion list unreadable: <tc-adhoc>/shell/config/daily_regression_test_excluded_list_linux.conf` until `EXCLUDE=''` was added.
- Source: this review

### P39 — TLA+ only for a change that touches concurrency
- Case (reason): Outside the boundary: single-thread query semantics, parser and optimizer, type and domain decisions, error messages.
- Case (2026-12-06, user decision with the orchestration skills, ADR 0082 superseding ADR 0044): Step 3d had covered every engine PR that changes an executable statement and took most of a review's time. The user: "리뷰도 동시성 관련있는 경우만 pr-review skill에서 tla 쓰게해줘. tla가 너무 오래걸려." The boundary is a diff fact so the step does not shrink to reviewer discretion, the concern ADR 0044 had recorded.
- Source: cubrid-orchestrate grilling session, 2026-12-06

### P40 — two reviews held back to wait for the authors' CI
- Case (2026-12-07): the incremental reviews of PR #8862 (r2) and PR #8855 (r3) were ready, verified on local optdebug builds (fail-before/pass-after of the new cases, a 252-case local CTP), and both sessions made posting conditional on the PRs' gha-ci runs 47735552319 and 47735179755, whose sql/sql_by_cci/shell shards sat queued. They reported `CI 대기` and asked the orchestrator to tell them when the runs ended; the orchestrator started two `gh run watch` background shells. The user: "리뷰하는 남의 PR의 CI의 통과여부는 리뷰항목이 아냐. 앞으로 이런짓하지마."
- Source: the user, to the orchestrator session

### P41 — severity questions kept going up to the user
- Case (2026-12-07): the r3 review of PR #8855 asked whether an INT-column overflow that develop does not raise is Non-blocking or Blocking, and the review of PR #8940 asked the same for a redo record that grows from 1,313 to 2,130 bytes per row against the issue's own "does not grow" criterion. The orchestrator carried both to the user. On the second the user said: "앞으로 물어보지말고 알아서 기준세워서 리뷰 올려." By this rule #8855 was Non-blocking (the error is what the integer column arithmetic already does; develop's row came from the same substitution that gives wrong division results) and #8940 Blocking (the PR's stated criterion fails on a reproducible update).
- Case (2026-12-07, PR #8943 r2): TLC found two counterexamples on the head's own claims: a transaction holding archives both ways named once more with the same count under the other kind (-1434 then -1433, C10), and a loaddb worker interrupted with no -1435 once its session's connection was already closing (C6). Neither changes a result: one more notice line; the session already got -1435, or its client ended the load. The session asked the user to narrow the two claims; the orchestrator answered by this rule, narrowed both with the source "review session judgment (P41)", and had the code comment C10 contradicts posted as one Non-blocking inline on the Approve.
- Case (2026-12-14, PR #8961 r6): the incremental review of private-ex #5468 at 67accd8f76 had no finding (the head fixed the r5 Non-blocking inline; base 4 NOK, head optdebug and release 5/5 OK), and the work session still sent a `확인 요청` asking whether to post the drafted Approve. The orchestrator: "이런 게시는 리뷰 세션이 정한다(P41). 다음부터는 바로 게시한다."
- Case (2026-12-14, PR #9157 r2): the incremental review of the author's fix 44f8dc851c had no finding (engine reply only, TC #4977 Approve at 0180977fb0, private-ex no review), and the work session, having read P41 before its 8961 case was added that morning, still sent a `확인 요청` with four posting questions, each with its recommendation. The orchestrator answered all four "권장대로" and repeated the rule; the session reads P41 again at the grill step of each round.
- Source: the user, to the orchestrator session

### P42 — a measurement table whose header misdescribed one row
- Case (2026-12-07, PR #8906 r2 -> r3, CBRD-28360): the r2 inline table on long common prefixes said its keys were `repeat('x', N) || md5(k)`, but the "245 bytes" row (develop 31,915 -> head 165,168 instructions per row) had been measured on `repeat('a', 245) || lpad(mod(k * 7919, 1000003), 9, '0')`, 254 bytes, not compressed, equal through the 240-byte normalized key. The author re-measured the header's form (277 bytes, compressed), reported -29.3% and called the row fixed; on the shape actually measured the head was still +45.2%, and r3 had to correct the r2 table in its top-level comment.
- Source: this review

### P43 — call counts: callgrind, a compiled counter, or a uprobe with the environment on the inner command line
- Case (2026-12-07, PR #8906 r3): counting `qfile_compare_all_sort_record` on 6M-row SA sorts, (1) `perf probe` with the mangled names from `nm` added nothing (`-q` hid "Probe point not found") and the demangled names worked; (2) `sudo perf stat ... sudo -u cubrid --preserve-env=...,LD_LIBRARY_PATH csql` ran csql without its library path ("libcubridsa.so: cannot open shared object file"), so ten runs counted 0; (3) `bpftrace -c "sudo -u cubrid ... csql"` printed no maps because only the sudo process was traced. A global bpftrace on `sort_run_sort` entry/return plus the comparator, started before csql and stopped with SIGINT, split the calls (INT 6M: 86,939,184 in-buffer, 46,241,777 merge).
- Case (2026-12-07, PR #8906 r4): the round-4 count script used `sudo -u cubrid --preserve-env=...,LD_LIBRARY_PATH` again and counted 0 for four sorts; the inner-command-line form of this rule counted them (head `qfile_sort_rec_nk`: 9,505,237 for `order by l_comment`).
- Case (2026-12-10): the host kernel (6.9.4-1.el8.elrepo, one kernel for every container of 6.2) panicked at 14:54:13 with a NULL dereference in `uprobe_dispatcher` (`uprobe_notify_resume`, `perf_trace_add` on the stack) while a csql hit a uprobe; every container stopped until a manual reboot 82 minutes later. The panicking csql most likely belonged to another team member's container (its debug csql cored six times from 14:52 to 14:54:13); our own runs at that time used `perf record` without probes, but this skill had prescribed uprobes and our reviews used them on 12-07 and 12-08 (PR 8906 r3/r4, PR 8985). The user asked for a guard against a recurrence.
- Case (2026-12-18): the user lifted the ban ("UPROBE 이제 써도 상관없어 규칙고쳐"); the guard hook `tools/hooks/no-uprobe.sh` and the AGENTS.md line were removed, and uprobes are again one of the three ways to count calls.
- Source: this review

### P44 — a target that held work outside the PR's code
- Case (reason): `LIMIT` of a merged derived table becomes an `inst_num()` term; a phase is told by what it calls because release inlines the static phase functions.
- Case (2026-12-07, PR #8906 r4): `order by l_partkey` on 6,001,215 rows adds 5,235 instructions per row. Inside `sort_listfile` it is 3,613 (comparator 583 in-buffer + 523 merge); 1,611 lies outside, because `ORDER BY` keeps the derived table from merging into the outer query and writes it to a list file (`qexec_end_one_iteration` 980), while the query without it runs as a batch aggregate at 377 per row. Removing every comparator call would leave 4,129, so asking the comparator work alone to reach 3,000 per row would have asked for something it cannot reach.
- Case (2026-12-07, PR #8906 r5): r4 posted that part as "outside the sort module 1,611 (derived-table list write etc.)", and the orchestrator read it as the write of the sorted result. Against `/*+ NO_MERGE */` on develop 9f39f237da it is the derived table kept as a list file: 1,584 per row for INT (the subquery's own list write 560), while the sorted result's write is inside `qexec_ordby_put_next` (856). A first base with `LIMIT 100000000` and no `ORDER BY` measured nothing of the kind: its plan showed one scan of `t` with an `inst_num()` term. VARCHAR's r4 outside part was 517 larger than the NO_MERGE difference, so "etc." had also hidden work that is neither the sort nor the list file.
- Source: this review

### P45 — the merge-prefix ask that the real data refuted
- Case (reason): A periodic reclaim that resets its baseline while the load still holds the memory it frees afterwards looks right on a load that ended before the first reclaim.
- Case (2026-12-07, PR #8906 r4): the planned ask "keep an 8-byte normalized-key prefix per merge head" was run on the 6,001,215 `l_comment` values in load order with 253 runs. The linear-insertion merge reproduced the measured counts (9.48 against 10.45 per row at 8 inputs, 7.96 against 8.42 at 4), and the 8-byte prefix told apart only 9.5% of the head comparisons, because merge heads sit next to each other in key order. A tree of losers with offset-value codes (2-byte value) decided 68.9% of them and was posted instead.
- Case (2026-12-17, PR #9278 r1 -> r2, CBRD-28844): r1 proposed trimming only when RSS grew 64 MB past the RSS right after the last trim, measured on perf-node0 with a 40-session burst that ended before the first trim. The author adopted it in 31a8e91c6, and r2 found that a trim during a load sets the baseline at the peak, so the memory the load frees afterwards stays: XASL cache filled with 2,000 queries then dropped by `cubrid plandump -d` kept 929,468 KB for 10 rounds, against 711,292 KB on 3b778ec8c. r2 requested changes against the reviewer's own r1 suggestion and posted a skip cap only after the same server demo showed it (704,676 KB).
- Source: this review

### P46 — the isolation failures QA listed were not all the affected cases
- Case (reason): ctltool runs only inside host CTP and writes client outputs in completion order, so a case whose DML now ends together with the sleeping SELECT passes by race; QA reruns a failed case up to 4 times.
- Case (2026-12-08, cubrid-testcases#4812, CBRD-28627): QA's 11.5.0.3266 isolation run listed 7 failing cases where a sleeping index-scan SELECT now holds its heap page. On the optdebug tarballs of 87306c1 and its parent, the other client's DML waited 1.7 to 29.0 s against 0.0 s. Timing 171 SELECT-with-sleep plus other-client-DML pairs of the isolation suite on both builds found 5 more cases (DML 1.7 to 28.0 s on 87306c1 only) that QA did not list: their DML ends when the SELECT's scan ends, so the answer order is a race the retries hide.
- Source: this review

### P47 — a Fix/Unfix delta that carried the insert path's offset
- Case (reason): A run that inserts or misses adds another path's offset (`xcache_insert ()` starts a new entry at fix count 1 without counting a fix), which reads as an imbalance that develop also has.
- Case (2026-12-08, PR #8968 r1 -> r2, CBRD-28602): r1 posted "one cached parallel run with 4 workers: develop Fix +7 / Unfix +8, PR Fix +3 / Unfix +8" from a run measured right after loading the database, with Lookups +5 and Hits +3 and Inserts not recorded. The finding was right (4 worker fixes uncounted), but develop looked unbalanced too. r2 on head b98ecba26e recorded Inserts: runs with Inserts +0 gave Fix +8 / Unfix +8 four times, a run after `cubrid plandump -d` gave Inserts +3, Fix +7, Unfix +10. The difference is the new entry's first fix, which `xcache_insert ()` sets as `cache_flag = 1` without `XCACHE_STAT_INC`, and the r2 reply had to explain the r1 number.
- Source: this review

### P48 — a holder that never registered still releases
- Case (2026-12-08, PR #8985, CBRD-28638): the main query recorded a cached subquery entry only when its lookup set `registered`, on the PR's premise that no other holder of the transaction then exists. `qfile_update_list_cache_entry` returns an entry other transactions use without the transaction's index (list_file.c:7039-7042) and `xqmgr_execute_query` still keeps it as `list_ent`; the subquery query's end, which the client defers past the main query, removed the index the main lookup had put and freed the entry an INSERT had marked, and `qmgr_end_use_of_sub_list_cache_entries` ended the freed entry: SIGSEGV on head 8 of 9 runs, 0 of 9 on develop. The TLA+ model found it only after `SubExec` was split into its lookup and update halves with the update's in-use branch.

### P49 — a word count chose the encoding LZ4 stores longer
- Case (reason): A log-size A/B over string-only rows ranks both counts the same way as LZ4 and shows nothing.
- Case (2026-12-08, PR #8940 r2, CBRD-28349): the fix for round 1's finding picks `log_diff` or the body-to-body XOR by the number of differing 8-byte words. Round 1's string-only shapes all came out at or under develop (`f9` cut by 16 characters: 1,313 = 1,313 bytes per row). A table of 40 BIGINT columns (`k*1000 + 7*i`), a 250-character `z` and a 20-character `a` stored before it, with `a` cut to 4 characters after vacuum, logged 772 bytes per row on develop and 865 on the head (release). The instrumented build logged both LZ4 lengths per record: all 2,000 records aligned (38 words against 47), with 254 nonzero bytes against 95 and LZ4 lengths 293 against 210 on average, because LZ4 stores a word that differs in its last byte in about 4 bytes and a word that differs in all 8 in more than 8. Counting nonzero bytes 8 at a time gave 775, 642, 490 against develop's 772, 642, 490.
- Source: this review

### P50 — the loser tree that removed comparisons and added instructions
- Case (reason): A decision that costs more than the comparison it replaces makes the phase slower while every call count falls. A PR build with the structure off keeps the PR's other changes (a wider merge fan-in).
- Case (2026-12-09, PR #8906 r6, CBRD-28358): 0cc66236aa replaced the linear merge with a tree of losers on offset-value codes, and the author reported merge comparator calls per row of INT 7.58 -> 0.86 and VARCHAR 8.94 -> 5.73. On 6,001,215 `lineitem` rows (release SA, `sort_buffer_size=2M`) uprobes counted 7.64 matches and 3.00 `sort_mt_next` calls per row for `order by l_partkey`; perf record gave `sort_mt_next` 623 and `sort_ovc_rebase` 125 instructions per row, 98 per match, against 62 for one develop INT comparison (400 / 6.43). The merge phase (comparator, tree, `sort_listfile` loop) went 933 -> 1,089 for INT and 2,626 -> 2,760 for VARCHAR, while NUMERIC (3,178 -> 1,263) and 3 columns (1,451 -> 880) fell. The PR body's own phase numbers came from truncated call chains that dropped the tree's frames and showed INT -19.7% inside `sort_listfile` where dwarf call graphs gave -8.4%.
- Case (2026-12-09, PR #8906 r7, CBRD-28358): a2e51a232f decided 88.4% of INT matches on one integer rank, and the author answered with a table of "tree minus develop merge" (INT -1.20G, VARCHAR -2.28G) where "develop merge" was the PR build with `use_tree = false`, i.e. the PR's linear merge at `SORT_MAX_HALF_FILES` 8 that r3 had measured at +20..27% merge comparisons. The develop build (9f39f237da) and the head on the same database, three dwarf records each, gave a merge phase of INT 909 -> 1,082 and VARCHAR 2,655 -> 2,821 per row; the fan-in-8 savings on run pages (INT -145, VARCHAR -107) were spent on the tree walk.
- Source: this review

### P51 — the guard the earlier rounds' shapes never reached
- Case (reason): A fix that closes the earlier rounds' shapes leaves another guard's skip untested.
- Case (2026-12-09, PR #8940 r4, CBRD-28349): round 3 found that `log_diff_recdes_split_lengths` skipped its probe when the body before the tail was under 128 bytes, and round 4 (634c3d7ee4) lowered that to 8; the round 3 and 4 shapes (27 release A/B shapes, the other reviewer's) all came out at or under develop. The same `if` also skips the probe when the redo body before the tail ends past the undo record (`rest > undo_length`), which no earlier shape reached: the first-stored column cut by the 16 bytes the header grows by and the last column grown by 7 logged 471 bytes a row on develop and 664 on the head (release), every one of 4,000 records split front and tail with LZ4 291 against `log_diff`'s 83. It had been there since 0e30e8d826.
- Source: this review

### P52 — the duplicate check every ORDER BY paid for
- Case (reason): The cost lands on every query through the shared path while the reason holds for one consumer.
- Case (2026-12-09, PR #8906 r8, CBRD-28358): 9e3b1cbd82 fixed a2e51a232f's debug assert in the merge of worker runs by comparing keys wherever a head coded SORT_OVC_EQUAL meets an unknown one, so that a merge dropping duplicates never outputs an equal head coded unknown. On 6,001,215 `lineitem` rows (release SA, `sort_buffer_size=2M`) `order by l_comment`, which drops nothing, made 50,019,475 comparator calls against a2e51a232f's 44,330,424, and its merge phase plus run pages rose 3,213 -> 3,310 per row (develop 3,156). A local build of the head with only that branch narrowed (`MIN (ra, rb) != SORT_OVC_EQUAL`), compared with a local build of the unchanged head from the same compiler, made 44,341,842 calls and 3,325 -> 3,038 per row; the review asked to keep the comparison to `SORT_ELIM_DUP` merges.
- Source: this review

### P53 — the probes that passed the build CI's existing case crashed
- Case (reason): The review's own probes do not reach every worker-run merge state.
- Case (2026-12-09, PR #8906 r7/r8, CBRD-28358): round 7 checked a2e51a232f with its own probes (95 queries over 2M, 64K and a parallel sort with `parallel workers: 4`, plus a system-malloc pass), all equal to develop, and posted. The PR's gha-ci run 48234862737 at the same head failed `_36_guava/cbrd_27802` with the debug assert in `sort_mt_play_slow ()` from `sort_put_worker_runs ()` (a head coded SORT_OVC_EQUAL beat an unknown head of equal key in the merge of worker runs), and the server crash failed `cbrd_27806` after it. Round 8's new probe of scattered duplicates and 17,005-byte records under a parallel sort did not reach it either; `just ctp sql _36_guava/cbrd_27802 _36_guava/cbrd_27806` on the a2e51a232f optdebug tarball reproduced the core locally.
- Source: this review

### P55 — a mixed-version log is not a review finding
- Case (reason): CUBRID upgrades in lockstep, and an unreleased format has no reader to protect.
- Case (2026-12-11, PR #8940 r7, CBRD-28349): the head aa3126f3ab dropped the redo length's 0x40000000 format bit. The review reproduced develop-written logs recovered by the head (200 rows corrupted, optdebug assert at vacuum.c:3099) and the reverse, and posted REQUEST_CHANGES 6294112225 with an inline proposing `disk_compatibility_level` 11.52 before the stop arrived. The user: "야 이런 리뷰좀 올리지마 우린 lockstep 업그레이드만 할거고 심지어 아직 릴리즈 전이란말이야." The inline was deleted, the review withdrawn and an Approve re-posted on the same-build evidence.
- Source: the user's feedback in the orchestrator session

### P56 — a review listed an out-of-scope gap the author noted as a follow-up for the user
- Case (2026-12-15, private-ex#5815): the PR body listed "SQL TC 쪽 빈틈 (이 PR 범위 밖)" (ROUND/TRUNC large negative scale missing from sql/_36_guava/cbrd_27819); the review report carried it as "후속 후보 (사용자 판단)", the orchestrator asked the user, and the user answered "우리 할 일 아니야. 냅둬. 명시적으로 우리한테 하라 그런것만 해야해."
- Source: the user, to the orchestrator session

### P57 — three rounds approved a parallelism gate without asking for the recorded order or its cost
- Case (2026-12-15, PR 9212 / CBRD-28710): r1–r3 approved `px_scan_checker.cpp` deciding from the XASL tree (`orderby_list`, `is_scan_order_result`, pass-through inheritance) whether a list scan reads an ordered list, and turning such scans and the hash probe exchange serial; no round asked whether the list's own `sort_list` already says which columns it is sorted by, and no round measured what the serial scans cost. The user: "list id 에 sort list 인가 그거로 어떤 컬럼 기준으로 정렬된 리스트임. 이게 적혀있지 않아? … 그리고 성능 생각했을때 어캐하는게 맞는지 검토하고 리뷰했어?"
- Source: the user, to the orchestrator session

### P58 — reviews judged whether a PR fixed its ticket, never whether the ticket was a problem
- Case (2026-12-16, user to the orchestrator): "jira이슈에 나와있는게 실제 문제는 맞아? 사이트에서 안쓰거나 실제 문제가 아니거나 (뭐 group by 를 했는데 순서유지가 안되는게 문제는 아니잖아 병렬이나) … 재현해보는 단계를 둔다." Approval Criteria began at "the JIRA Expected Result holds", so a ticket that asked for an unpromised row order (PR 9212 / CBRD-28710 rounds, parallel GROUP BY output) was reviewed only for whether the PR delivered it. Grilled answers: five verdicts; a costly change for 스펙상 문제 아님 or 재현 안 됨 is Blocking, 현장에서 안 쓰는 형태 a question; "스펙상 문제여도 postgres/oracle에서 그런 동작이라면 우리도 그렇게 바뀔수있는 여지가 있어" → the other-engine run and its verdict.
- Source: the user, grill-with-docs to the orchestrator session

### P59 — what a fix changes beyond its problem was checked only shape by shape
- Case (2026-12-16, user to the orchestrator): "실제 문제를 코드로 해결하는 과정. 필요이상의 제약조건이 생기거나, 원래 되던걸 안되게하거나, 영향받는 다른 기능이 이상해지면 안돼." P29 (a develop optimization turned off), P33 (a flag on a shared node) and P57 (a parallelism gate's cost) each caught one shape after a user remark; none made the reviewer list every difference from develop.
- Source: the user, grill-with-docs to the orchestrator session

### P60 — the criteria for a real problem are tacit and grow by deciding
- Case (2026-12-16, user to the orchestrator): "뭔가 기준이 모호할수 있으니 이건 내 암묵지를 계속 추출하면서 자기개선해", then "쌓지말고 오케스트레이션쪽으로 보내서 계속 스킬 자기개선해" and "리뷰스킬에만 쓴다" — no separate criteria file and no copy in the orchestrator's principles.md.
- Source: the user, grill-with-docs to the orchestrator session
- Case (2026-12-16, amended): the user chose "에이전트가 판정하고 사후 보고" for tacit criteria, with "기술판단은 에이전트가 하되, 회사와 개발자의 시선도 같이 고려하게끔".

### P61 — an engine review body named its TC PR as a bare number
- Case (2026-12-16, PR 9283 / CBRD-28926 review, work session cbrd-28926): the drafted engine review body said "private-ex #5891"; posted on CUBRID/cubrid it would have linked to cubrid#5891, an unrelated PR. Caught while building the payload and rewritten as `CUBRID/cubrid-testcases-private-ex#5891` before posting.
- Source: review session judgment

### P65 — a TC PR that rewrote a failure check was judged on runs that never fail
- Case (reason): The case passes on the fixed build and fails on the pre-fix build without reaching the changed branch.
- Case (2026-12-21, CUBRID/cubrid-testcases-private-ex#6011 / CBRD-27593, work session cbrd-27593): the PR moved the session-1 error check of `cbrd_27593.sh` from stdout `ERROR` to stderr `^ERROR: ` and said the old check "waited the whole 120 s" on a failed query. develop debug and release (11/11 OK) and the pre-fix optdebug build (case 2-9 NOK) never took that branch. A copy with `for updat` in case 2 showed the new wait ending at 1 s, and its stdout carried the `selected.` lines of `show trace` and `select sleep(10)` after the error, because csql in its default single-line mode runs each statement of a heredoc on its own and goes on after an error; the old condition was met when `sleep(10)` ended, about 10 s, and the review asked to correct the body.
- Source: review session judgment

### P66 — a TC author asked the developer whether the data may shrink
- Case (reason): The TC writing rules send a scenario change to the developer of its issue.
- Case (2026-12-21, CUBRID/cubrid-testcases#5261 / CBRD-27732, work session cbrd-27732): QA asked the author of CUBRID/cubrid#8262 whether the 262144-row large partitions (1805-1873 pages) of `cbrd_27732.sql` and `cbrd_27732_merge.sql` could go to 16384 rows. A copy without four doubling inserts (basic Case 9 offset `16382`) gave 117-121 pages against the 32-page CTP threshold and the same parallel case set; the pre-fix optdebug build `f6cac31231` failed the same cases plus basic Case 9, develop `a06e9f5af5` optdebug matched every twin, and the two files took 1.7 s + 1.2 s instead of 19.0 s + 11.6 s (8.6 s + 5.5 s in CI run 50750845574, ranks 218 and 297 of 19911). The review consented in its Approve 6436731378.
- Source: review session judgment

### P67 — a TC-only review of a long-merged fix had no pre-fix build to fail on
- Case (reason): The mutant also judges shapes that a historic pre-fix build cannot run because of another defect fixed later.
- Case (2026-12-21, CUBRID/cubrid-testcases#5262 / CBRD-27674, work session cbrd-27674): the archive had no tarball for `d6ca98121^`, and the borrowed `~/optdebug/CUBRID-cbrd27593-pre` was deleted by its owner session between two commands. `a06e9f5af5` minus `set_flag (result, CANNOT_BUILDVALUE_OPT)` in `sibling_check` failed all 22 parallel queries of the file with -588 (`gather: buildvalue`), the two Case 9 equality forms included, which the pre-fix 2747 build could not judge because CBRD-27759 (fixed after the fix) stopped their compile; the twins, Case 8 and the Case 11 heap control matched the answer. Approve 6437019224.
- Source: review session judgment

### P68 — replies on the user's PR did not tag the reviewer
- Case (2026-12-21, CUBRID/cubrid#9330 / CBRD-28848, agy cbrd-28848; CUBRID/cubrid#9349 / CBRD-29127): 15 replies on 9330 (5 to shparkcubrid, 8 to soheejung-cs, 2 to hornetmj) and 2 on 9349 (shparkcubrid) went out with no mention, the session reporting "@멘션 0건" as a virtue. The user: "리뷰 답변할때 리뷰한사람 태그해서 답변해야지 저렇게하면 누가아냐". soheejung-cs and hornetmj had re-reviewed; shparkcubrid had not, so the orchestrator posted 7906505458 (9330) and 7906506043 (9349) tagging him.
- Case (2026-12-27, CUBRID/cubrid#9574): the user saw untagged replies again. The order of the orchestrator named only `voice-guide.md`, which did not have the rule; the session never read SKILL.md. So `pr-reply.sh` sets the tag now, and the voice guide names it.
- Source: the user, to the orchestrator session

### P69 — a rule hinged on a VM daily setting nobody had checked
- Case (2026-12-21, CUBRID/cubrid-testcases-private-ex#5842 r4, work session pr-pex-5842): the rule under review let `gdb -p` attach unless VM daily's `ptrace_scope` was 1, a value the CUBRIDQA-1505 census and the r3 reply had left unknown. `cbrd_27494` attaches `gdb -p` to cub_master, a process gdb did not start, and aborts NOK when it cannot; `qaresu` showed it OK 30/30 on 17 VM daily machines from 12-03 to 12-19, so attach works there, and the review could state the fact instead of asking QA to check it.
- Source: review session judgment

### P70 — a trial fix did not need the engine build a loaded host could not give
- Case (2026-12-23, CUBRID/cubrid#9408 / CBRD-29195, work session cbrd-29195): with the host at load 470 a release build of the trial fix was still configuring third-party libraries after ten minutes. The two changed files compiled in 12 s and, preloaded over the CI release tarball, showed 1226 -> 234 and 578 -> 233 instructions per row; the unmodified pair gave 1222 and 563 against the tarball's 1226 and 578. The first try preloaded into `perf` too, failed on `lang_Collations`, and the script printed the counts of the earlier run: a measuring script deletes its old output first. Two `csql -S` runs on one database at the same time also gave negative counts, since SA mode holds the database alone.
- Case (2026-12-31, CUBRID/cubrid#9656 / CBRD-29556, work session cbrd-29556): a preloaded `LZ4_decompress_safe ()` that fails did nothing in `cub_server`, so the first control run passed and looked like proof that the PR stops the server. `object_primitive.c` of the head ran (its functions are called through the `tp_*` tables); `internal_lob_file.cpp` did not. The same three files with the merge-base header stopped the server at the same place.
- Source: review session judgment

### P71 — a fallback was tested only on a table too small for a parallel scan
- Case (2026-12-24, CUBRID/cubrid#9471 / CBRD-29073, work session cbrd-29073): the author's stress (20000 rows, 997 executions that gave up, 0 wrong) read the rows serially. On 100000 rows `max (a), count (*)` returned a doubled COUNT(*): the leader took it from the statistics, MAX gave up, and `finalize_node` added the counts of the workers. PR release 13 of 13 that gave up, develop release 2 of 227, because develop clears the plan flag at the first one. Per execution (8 and 5 of 150 against 1 and 1 of 150) the difference looked small.
- Source: review session judgment

### P72 — a borrowed cache object was tested only with statements that csql compiled again
- Case (2026-12-24, CUBRID/cubrid#9482 / CBRD-29335, work session cbrd-29335): our review was a COMMENT without a blocking finding. SELECT, UPDATE, triggers, PL and partition DDL ran in csql, and the TLA+ model took the class lock as given. hornetmj then stopped the debug server with one PreparedStatement in autocommit: INSERT ... ON DUPLICATE KEY UPDATE v = (SELECT MAX (x) FROM p WHERE k = 3), second execution. The first execution still holds the lock of the compilation; `class_oid_list` does not have `p`, so the second one enters `partition_take_partition_predicate ()` without a lock. MERGE has the same hole. The second review ran 38 statement kinds on the head without the guard: 15 stopped the server. Two of them were a plain SELECT over an object path (`SELECT h.r.x`), which nobody had named.
- Source: finding of another reviewer

### P73 — a lock was taken as constant over a call to a PL function
- Case (2026-12-24, CUBRID/cubrid#9482 / CBRD-29335, work session cbrd-29335): we approved `412505acbe`, which checked the class lock when it took a partition expression and only asserted it when it put the expression back. Our TLA+ model released the lock only at the end of the statement. hornetmj then stopped the debug server: on a `read_only=yes` server the function `f` reads `sr.NEXT_VALUE`, `need_to_abort_tran ()` takes ER_DB_NO_MODIFICATIONS as a reason to abort, and `log_abort ()` releases all locks while the outer nested loop holds the expression. A function that catches the error lets the query go on to the end. When that function reads the table again after a DDL of another session, `412505acbe` passed its assert and wrote the expression into the freed cache entry (uprobes). A check of the lock alone, the fix that was proposed first, has the same hole in the model (`mutant-lock-only`). The new head also compares the transaction id.
- Case (reason): a first run of the third function held nothing, because `a.k = 1` made the join term a constant and no per-row pruning context was open. Probes on take and put showed it; the query result did not.
- Source: finding of another reviewer

### P74 — a check that we proposed to move no longer saw what the code between the two places adds
- Case (2026-12-28, CUBRID/cubrid#9543 / CBRD-29405, work session cbrd-29405): we proposed to move the search for a session variable assignment before `pt_check_order_by ()`. Our trial build passed 883 query pairs, and the author took the change (98d3ca5607). `pt_check_order_by ()` also appends an ORDER BY expression as a hidden column, which the search saw before the move. `... group by a order by max ((@x := @x + 1 + 0 * a) + case ...) limit 1` with INDEX_LS then gave 2, develop 1. No pair of the matrix had an assignment in ORDER BY. The search of the `order_by` list in the same block corrects it.
- Source: review session judgment, found by the orchestrator

### P75 — finished reviews left their models and evidence
- Case (2026-12-28, CUBRID/cubrid#9489 / CBRD-29357, orchestrator): the orchestrator told the review session to commit its TLA+ model for later use. The user: "모델도 지우고 좀 리뷰끝나면 좀 정리해. 또만들면되자나". At that time `.claude/review` held 58 model directories and 52 evidence directories of old reviews.
- Source: user correction

### P76 — a clear that was correct at a normal end met a job that still ran
- Case (2026-12-28, CUBRID/cubrid#9584 / CBRD-29397, work session cbrd-29397): the PR made a worker clear a block that has a px_executor but ran inline. The query of the ticket and the TC passed on debug and release. A failing sibling subquery killed the server 3 of 3 times (develop: only the error), and a cancel 5 of 12 times (develop 0 of 12): the clear went into a job that another thread ran. The first cancel script reported 0 deaths, because the master had started the server again.
- Source: review session judgment

### P77 — a merge without a conflict did not compile, and a wait changed the error
- Case (2026-12-29, CUBRID/cubrid#9584 / CBRD-29397, work session cbrd-29397): the PR added `end_jobs_on_error ()`. Its call of `execute_job_internal ()` had the argument list of the merge-base. CUBRID/cubrid#9330 had added an argument on develop, so the merged head did not compile, while git merged it without a conflict. The same call set `ER_INTERRUPTED` over the conversion error when a job was still in the queue (5 of 5 runs, debug and release; develop gave the conversion error). The new TC cases passed, because no job was in the queue in them.
- Source: review session judgment

### P78 — our own proposal made a session compile a plan again at each execution
- Case (2026-12-31, CUBRID/cubrid#9580 / CBRD-29453, work session CBRD-29453): round 1 proposed to restore the LIMIT marks of a plan at each switch. It ran only for new connections. The `EXECUTE` path reads the marks before it chooses the plan, so (B500 A500) x 50 in one csql session compiled 50 times (develop 1). Another reviewer had compared the sum over 256 sequences of length 4, which was nearly equal (486 and 478). The first sequence that the review named from reading alone, (A10 B500), was the same on develop.
- Source: review session judgment

### P79 — a walk over the XASL tree read the NULL body of an always-false CTE
- Case (2026-12-31, CUBRID/cubrid#9506 / CBRD-28710, work session cbrd-28710): `is_unordered_list_source ()` read `proc.cte.non_recursive_part` without a NULL check. `with c as (select id, a from t where 1=0) select c.a from c` passed, because `do_prepare_select ()` ends an always-false query first. With `last_insert_id()` in the select list the csql process died on the default settings (develop: 0 rows). The sql, medium and sql_by_cci suites of the CI were green.
- Source: review session judgment

### P80 — "do not judge" for memoize was "one key for each outer row" for the cost
- Case (2026-12-31, CUBRID/cubrid#9652 / CBRD-29498, work session cbrd-29498): `qo_term_seg_of_node ()` stopped to accept a term with an expression, and the PR text named two users. A third one, `qo_nl_outer_key_ndv ()`, prices a partitioned NL inner. It took the unknown count as the number of outer rows (100 real keys). The plan changed from NL to hash join, and the query went from 21.8 ms to 30.7 ms with 1M inner rows. With 5M inner rows the hash join was faster. The CI suites were green for it.
- Source: review session judgment

### P81 — an ANTI JOIN share of 0 was read as "no statistics"
- Case (2026-12-31, CUBRID/cubrid#9680 / CBRD-29500, work session cbrd-29500): the PR took `1 - min (1, ndv ratio)` as the rows that an ANTI JOIN keeps. With a larger NDV on the other side the result was 0, and both callers test `<= 0.0` for "unknown". Two queries without memoize on develop got it back (hit 2,900 / miss 94,100; hit 1,450 / miss 48,550), and the cost of a partitioned NL inner went from 49199 to 179095. The new case of the author passed, because its ratio was 3 %.
- Source: review session judgment

### P82 — the floor that corrected one memoize decision broke the testcase of the PR
- Case (2026-12-31, CUBRID/cubrid#9680 / CBRD-29500, work session cbrd-29500): the outer cardinality has a floor of 1 row, the rows of the key table have none. After an ANTI JOIN estimated at 1 row, a dimension join that passes half gave 0.5 rows against 1 call. Memoize came back (hit 1,450 / miss 47,050; 390-397 ms to 443-473 ms). `MAX (1.0, rows)` corrected it, but the fan-out query of the testcase lost its memoize (hit 11,679 / miss 8,721): it had passed through the same gap. The review approved and proposed no floor.
- Source: review session judgment

### P83 — a fix for a failed INSERT made index lookups heavier
- Case (2026-12-31, CUBRID/cubrid#9689 / CBRD-29610, work session cbrd-29610): a leaf split took the whole compressed next key as the separator when the short prefix was longer than `max_key_len`. All repros passed. Each non-leaf search now decompressed keys: +17 % instructions and +10 % time on a three-level index, +9 % instructions on a two-level one (time within the spread). The PR text said that separators with enough room do not change. A trial that reserves 255 bytes for such a VARCHAR key kept the prefix, cost nothing, and also passed the debug assert on an index made by develop. The session planned Approve with a suggestion; the orchestrator changed the event to Comment.
- Source: decision of the orchestrator

### P84 — a comparison without a server printed "died 0" and no difference
- Case (2027-01-01, CUBRID/cubrid#9704 / CBRD-29649, work session cbrd-29649): the first final check ended with "died 0 of 37" for five builds and no differing file. No server had started: the install was under `scratch/pr9704/run/inst/`, and its socket path had 115 bytes. The four CTP runs beside it ran 0 cases, because `ulimit -c 0` in the script lowered the hard limit that the container sets again. The base debug build should have died, so the result was visibly wrong. The corrected run gave 24 deaths of 37 on the base and 0 on the head.
- Source: review session judgment

### P85 — an old index "that needs no REBUILD" failed checkdb with long keys
- Case (2027-01-02, CUBRID/cubrid#9706 / CBRD-29656, work session cbrd-29656): a BIT key column had a wrong code set, so its length was read as 8 times the real one. The issue said that an index with this column last is correct as develop release stored it. Keys of about 190 bytes passed. Keys of about 290 bytes, 10 rows for each key, failed checkdb on develop and on the head (`Found not vacuumed OIDs`) until a REBUILD, although SELECT and DELETE were correct. Reading the comparison code alone had given the verdict "correct".
- Source: review session judgment
