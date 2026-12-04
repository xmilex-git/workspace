# ReaderDomain — the readers of a function's value take its decided domain (CBRD-28629)

Code: branch `CBRD-28629` at `1ac0cac9df` on develop `a76b0c0f68` (three commits: `adc166c366` the reader clause,
`9501565837` the bind-retyped declared strings, `1ac0cac9df` the unnested IN order; the first design at `78a1c7b390` on
develop `d480ee4768` (worktree `~/dev/cubrid-worktree/CBRD-28629`;
the design was read at develop `132b68bc7f`, whose `xasl_generation.c` the rebase did not change). The design is the
clause of `pt_function_reader_domain` (`src/parser/xasl_generation.c`) that gives a reader whose parse tree domain
left the collation to the values the decided domain when it is of no string type; the model is the decision table
XASL generation applies to the readers of an aggregate's or analytic function's value, and the plan's load check.

One behavior is one client session: typed plans compiled per bind type signature, loaded and run by the server.
Every step is a pure function of the plan's input class on one thread (see the fault model).

trace-exempt: design spec of a compile-time decision table, written before the change is committed; the change is
tied to the code by the runtime probes in `## Runtime evidence` (the load check's undecided-domain count by gdb, and
the ticket's statements on develop, 11.4 and the change), not by a TLATRACE run.

## Claim and sources

| # | Claim | Source |
|---|---|---|
| C1 | No plan XASL generation compiles for an aggregate or analytic function over a decided operand holds a domain left to the values, so the load check refuses none: the application never sees -1383 for it. | CBRD-28629 Expected Result ("응용이 -1383을 받지 않습니다"); CBRD-27817 C6 / C7 (`docs/tla/CBRD-27817/MAP.md`: the load check is a net for what compilation misses) |
| C2 | A run answers as it did without the load check (11.4, and develop before CBRD-27510): without rows an analytic query gives no row and an aggregate one NULL row; with a row, an operand whose operator rejects its operands' types raises that error (Incompatible code sets). | CBRD-28629 Expected Result ("결과 행이 없으면 0행 … 행이 있으면 Incompatible code sets"); probe on 11.4.7.1995 (`## Runtime evidence`) |
| C3 | A plan develop loads whose readers have the type of its values keeps every domain develop gives it: the change alters plans develop refuses, and plans whose readers develop typed against the values (Q8). | CLAUDE.md "A statement that runs on develop keeps running"; CBRD-27510 ("답은 현행과 같고"); Q8 |
| C4 | The function's domain and every reader of its value have the type of the values the function yields (a MIN / MAX or copy function its operand's values), or any type when it yields only NULLs. | CBRD-27510 Description (컴파일이 모든 식의 결과 타입을 정해 실행 계획에 싣는다); `qexec_analytic_evaluate_offset_function` coerces a LEAD / LAG default into `func_p->domain`; `fetch_convert_regu_value` asserts a value is in its regu's original domain |
| C5 | An argument every signature of a string function takes as a string reads a value type checking typed a string, which the bind made a number or a date, as that string, converted from the values' type: CONCAT, LPAD, LENGTH over MAX (t.s + ?) answer as over t.s + ? written directly. | CBRD-28629 body after Q8 (Expected Result: "문자열 함수와 NVL, IFNULL, COALESCE, NVL2는 이 값을 문자열로 받습니다"); type checking casts an operand it could not type there (`pt_coerce_expression_argument`) |
| C6 | NVL, IFNULL, COALESCE and NVL2 over such a value are a string, the type the client reads them in (11.4: '3'). | CBRD-28629 body after Q8; 11.4.7 probes |
| C7 | An argument of any type (TYPEOF, CAST, arithmetic, GREATEST) reads the values as they are: `typeof (max (t.s + ?))` with 1 stays 'double'. | CLAUDE.md "A statement that runs on develop keeps running"; 11.4.7 and develop answer 'double' |
| C8 | An IN, = ANY or NOT IN subquery unnested into a SEMI / ANTI JOIN raises its select list item's error only when a row its WHERE keeps raises it. | CBRD-28629 body after Q8 (p8, p9); the subquery's meaning (the item is computed over the WHERE's rows); 11.4.7 answers |
| C9 | Such a probe matches exactly when a row the WHERE keeps matches. | the subquery's meaning |

## Refinement map (model -> code)

| Model | Code (`132b68bc7f`) | One step because |
|---|---|---|
| `Compile(fn, kind, pt, op)` | XASL generation of a select list function: `xasl_generation.c` `pt_to_buildlist_proc` (analytic lists, 22120-22260), `pt_function_to_regu` (aggregate value reader), packed by `xts_process_*` | the parser's private tree on one thread; no shared state |
| `op` | `pt_decide_node_domain` (8692-8772): a rejecting rule (`ER_QSTR_INCOMPATIBLE_CODE_SETS`, `ER_QPROC_INVALID_DATATYPE`, `ER_QSTR_INVALID_DATA_TYPE`, `ER_QSTR_INCOMPATIBLE_COLLATIONS` without a merge) sets `arith->fails` and `&tp_Null_domain` (`fail`); a NULL operand gives NULL (`nullval`); a string node whose collation type checking left to the values (`t.s + ?`) is decided by the bind: VARCHAR for a string (`str`), DOUBLE for a number and DATE for a date (`num`) | input class |
| `pt` | `pt_xasl_node_to_domain (parser, function)`: VARIABLE, a string type LEAVE / ENFORCE, or a fixed one | input class |
| `Retyped` | `pt_extreme_operand_retyped` (8928) | pure |
| `Decision` | `pt_decide_function_domain` (8943): NULL for a fixed compiled domain not retyped, else `domain_resolve` over the operand | pure |
| `FRD` | `pt_function_reader_domain` (8916); the change adds the clause `TP_DOMAIN_COLLATION_FLAG (parse_tree) != TP_DOMAIN_COLL_NORMAL && !TP_IS_CHAR_TYPE (TP_DOMAIN_TYPE (decided))` (mutant `null_only`: the first candidate, `TP_DOMAIN_TYPE (decided) == DB_TYPE_NULL` alone) | pure |
| `PRD` | `pt_reader_domain` (7472), whose NULL producer clause is CBRD-28134's | pure |
| `Readers` aggregate | `pt_function_to_regu` (9998-10019): a MIN / MAX whose `agg->domain` type differs takes it; else a domain not fixed takes `pt_function_reader_domain (regu->domain, agg->domain)` | pure |
| `Readers` analytic `r0` | `pt_decide_analytic_domains` (9158-9205) readers `a_outptr_list_ex->valptrp`, `a_scan_regu_list`: `retyped ? domain : pt_function_reader_domain (...)`, skipped when `pt_decide_function_domain` returns NULL | pure |
| `Readers` analytic `r1` | `pt_set_list_position_domains (a_regu_list, a_val_list, NULL, a_outptr_list_ex)` (22234): positions and their `a_val_list` slots | pure |
| `Readers` analytic `r2` | `pt_to_regu_variable` PT_POINTER branch (11535-11577): a reference of `a_outptr_list` / the block's `outptr_list` into `a_val_list` takes the slot's domain when fixed, the parse tree's else | pure |
| `Refused`, `Exec` | `stream_to_xasl.c` `stx_unpack_domain` counts a VARIABLE or LEAVE / ENFORCE domain; `stx_map_stream_to_xasl` (267) refuses the plan with `ER_QPROC_DOMAIN_UNRESOLVED` (debug `assert (false)`); the run computes the operand per row in the scan (`a_scan_regu_list`), where `arith->fails` raises | the unpacking thread's private copy |
| `Ref` | the answer without the load check (11.4.7.1995; develop `a9940d67a` per the ticket) | — |
| `Retyped` copy clause | `pt_extreme_operand_retyped`: FIRST_VALUE, LAST_VALUE, NTH_VALUE, LAG, LEAD compiled into a string type, over an operand decided of no string type and not NULL (`9501565837`) | pure |
| `ValType` | the operand's values the function copies (`qdata_evaluate_analytic_func`, the aggregate MIN / MAX): their type is the operand's decided domain's | pure |
| `Consumers`, `ConsumerReader` | a select list or WHERE expression over the function: `pt_to_regu_variable` (PT_EXPR) reading the aggregate's reader (`pt_function_to_regu`) or the analytic final reference (PT_POINTER into `a_val_list`) | pure |
| `Converts` | `pt_read_retyped_strings` (before `pt_decide_node_domain` in `pt_to_regu_variable`): `pt_retyped_string_domain` (a CHAR / VARCHAR argument, the pointed node for a PT_NODE_POINTER, its regu fixed of no string type and not NULL) and `pt_is_string_argument` (`type_checking.c`: every overload takes CHAR / VARCHAR or GENERIC STRING / STRING_VARYING / CHAR there) set `pt_set_operand_conversion (VARCHAR, DOMAIN_CONVERT_ASSIGN)`; the fetch converts in `fetch_convert_regu_value` | pure |
| `BranchDom` | `pt_decide_node_domain` for T_NVL, T_IFNULL, T_COALESCE, T_NVL2 (`pt_is_branch_cast_op`): such an operand is described to the rule as its declared VARCHAR; develop's `domain_character_result` gives NULL when no operand carries a collation (`collation_id < 0`); `pt_decide_branch_casts` converts the operand returned | pure |
| `InOrder` `WhereFirst` | `qo_rewrite_exists_semi_anti` (`query_rewrite_subquery.c`): `pt_set_pred_order (parser, info.on_cond->next, 1)` on the subquery's WHERE conjuncts when the IN form synthesizes `lhs = item` (`1ac0cac9df`); the term takes it (`query_graph.c` `QO_TERM_PRED_ORDER`) | the rewrite runs on the parser's tree on one thread |
| `InOrder` `RowEval` | `make_pred_from_bitset` (`plan_generation.c`) orders a scan's AND list by pred_order descending, then selectivity ascending; `eval_pred` stops an AND at its first false conjunct; the item's operator raises at the row (`arith->fails`, a division by zero) | one row's evaluation on the scanning thread |
| `InOrder` `Scan` | the semi join's inner scan (`XASL_NL_SEMIJOIN`) ends at the first match | the scan's private state |

## Properties

| Name | Kind | Statement | Claim |
|---|---|---|---|
| `TypeOK` | invariant | variable types | — |
| `LoadDecided` | invariant | no compiled plan holds an undecided domain | C1 |
| `NoRefusal` | invariant | no run is refused | C1 |
| `SameAnswer` | invariant | every run answers `Ref` | C2 |
| `DevEquivalent` | invariant | a plan develop loads has develop's domains | C3 |
| `ReaderTypeOK` | invariant | every reader's type is the function's decided type, or the function yields NULLs only | C4 |
| `StringArgsReadStrings` | invariant | a string argument reads a declared string as a string, converted from its values' type | C5 |
| `BranchDeclared` | invariant | NVL, IFNULL, COALESCE, NVL2 over a declared string of number or date values are a string | C6 |
| `AnyReadsValues` | invariant | an argument of any type reads the values' type | C7 |
| `IndInv` | inductive invariant | plans meet the input classes, outs are their answers, and C1-C7 | C1-C7 |
| `InOrder!NoDroppedRowError` | invariant | an error only from a row the WHERE keeps | C8 |
| `InOrder!SameMatch` | invariant | a match exactly when a kept row matches | C9 |
| `InOrder!IndInv` | inductive invariant | the answer is the scan's, and C8-C9 | C8-C9 |

## Fault model and environment assumptions

| Item | Modeled as |
|---|---|
| error return | the operand's row error is modeled (`op = "fail"`, C2); an allocation failure in XASL generation fails the compile (`PT_ERROR`) before any plan exists |
| interrupt / query cancel | not applicable: no decision is taken at the row |
| lock timeout, deadlock victim, conditional latch failure | not applicable: no decision reads a lock or a latch |
| OOM | as error return |
| crash / `kill -9` | not applicable: no durable state; the plan cache is volatile |
| spurious wakeup | not applicable: no condition wait |
| concurrent DML | not applicable: the decision reads the plan, not the rows |
| vacuum, checkpoint, page flush, HA log apply | not applicable: no page or log state |
| nested statement (SP SQL from the client) | not applicable: no snapshot is read |
| row error of the IN subquery's item (`InOrder`) | modeled: every inner row may raise (`raises`), kept or dropped by the WHERE |
| concurrent DML on the inner table (`InOrder`) | not applicable: the claims are over the rows one scan reads |

## Mutants

| cfg | Change | Expected | Kills |
|---|---|---|---|
| `mutant-dev-function-reader` | develop: `pt_function_reader_domain` without the NULL clause | `LoadDecided` violated | C1 |
| `mutant-dev-refused` | the same, runs | `NoRefusal` violated (the ticket's -1383) | C1 |
| `mutant-dev-answer` | the same, answers | `SameAnswer` violated | C2 |
| `mutant-no-null-producer` | `pt_reader_domain` without CBRD-28134's NULL clause | `LoadDecided` violated | C1 |
| `mutant-final-from-parse-tree` | the final outlists' references take the parse tree's domain, not the slot's | `LoadDecided` violated | C1 |
| `mutant-no-row-raise` | a rejecting operator gives NULL at the row without its error (`arith->fails` dropped) | `SameAnswer` violated | C2 |
| `mutant-producer-str` | the alternative of typing a rejecting string operator in its first string operand's collation (as `pt_incompatible_collation_domain`) instead of NULL | `DevEquivalent` violated | C3 |
| `mutant-reader-takes-operand` | a reader typed by the operand instead of the function | `ReaderTypeOK` violated | C4 |
| `mutant-null-only` | the first candidate: the clause for a NULL decided domain only | `LoadDecided` violated (FIRST_VALUE (t.s + ?) with 1: the readers keep VARCHAR LEAVE beside a DOUBLE function) | C1 |
| `mutant-option-reader-str` | Q3's alternative: the readers take the parse tree's string type in a NORMAL collation | `ReaderTypeOK` violated (a VARCHAR reader of a DOUBLE function) | C4 |
| `mutant-no-copy-retype` | `adc166c366` alone: a copy function compiled into a NORMAL string keeps it over a number operand | `ReaderTypeOK` violated (`concat (first_value (t.s + ?) over (...), 0)`: a VARCHAR function of DOUBLE values; debug `qdata_strcat_dbval` assert) | C4 |
| `mutant-no-string-read` | develop: a string argument reads the number | `StringArgsReadStrings` violated (CONCAT "Invalid data type referenced", LENGTH 0) | C5 |
| `mutant-no-branch-declared` | develop: NVL, IFNULL, COALESCE, NVL2 typed by the character rule without a collation | `BranchDeclared` violated ("Cannot coerce value of domain "double" to domain "*NULL*"") | C6 |
| `mutant-conv-any` | convert at every argument (the alternative of typing MAX (t.s + ?) as MAYBE in type checking) | `AnyReadsValues` violated (`typeof` would answer 'character varying') | C7 |
| `InOrder.mutant-eq-first` | develop: the synthesized equality first (its lower selectivity) | `NoDroppedRowError` violated (p8, p9) | C8 |
| `InOrder.mutant-where-after-join` | the subquery's WHERE as a filter over the semi join's output instead of a term of its inner scan | `SameMatch` violated (the scan stops at a dropped row whose equality holds, a later kept match is never read: 'nomatch') | C9 |

## Witnesses

| cfg | Outcome reached |
|---|---|
| `witness-analytic-fail-error` | an analytic function over a rejecting operand with a row raises the operand's error (the ticket's p2) |
| `witness-analytic-fail-empty` | the same without rows gives no row (p1, p3, p4) |
| `witness-collated` | a reader of a collation left to the values takes the decided one |
| `witness-copy-number` | a copy function over `t.s + ?` with a number bind gives its readers the number type |
| `witness-dev-refused` | develop's rules refuse the ticket's plan |
| `witness-string-arg-converted` | a string argument over MAX or a copy function of `t.s + ?` with a number bind reads a string |
| `witness-copy-str-retyped` | a copy function compiled into a NORMAL string over a number bind gives its readers the number type |
| `witness-dev-branch-null` | develop types NVL, IFNULL, COALESCE, NVL2 over such a value NULL |
| `InOrder.witness-dropped-raise-quiet` | a row the WHERE drops would raise, and the probe answers without an error |
| `InOrder.witness-kept-raise-error` | a row the WHERE keeps raises: the item's error |

## Bounds

Main: `NComp = 2` (every claim is a property of one plan, so one compilation already enumerates every input class
of `Meets`: 3 function kinds × 2 reader paths × 4 parse tree domains × 4 operand classes, and each run over 0 or 1
rows; the second compilation checks that plans and runs of different classes do not interact). Scale: `NComp = 3`.
IndInv's inductiveness is checked by Apalache for every value of `NComp`. The consumer claims C5-C7 quantify over the
three consumer kinds inside the invariants, so they add no state. `InOrder`: `NRows = 3` (every order of a kept,
a dropped and a raising row), scale `NRows = 4`; Apalache checks its IndInv at `NRows = 3`. Dead expressions: none reported by
`tla-check` for the pass cfgs.

## Model errors and counterexamples

| Date | What | Classification | Fix |
|---|---|---|---|
| 2026-12-04 | `Meets` assumed a string node whose collation is left to the values is decided only a string type or NULL (`pt = "leave" => op # "num"`) | model error, found at runtime: the JDBC smoke ran `first_value(t.s + ?) over (order by t.id)` with `setInt(1)` and develop `132b68bc7f` answered -1383; gdb on develop `19d436cc48` optdebug at load: the analytic function DOUBLE (`ANALYTIC dom type=3`), seven readers VARCHAR LEAVE | the assumption dropped; the first candidate (NULL only) became `mutant-null-only`, which the class kills; Q7 |
| 2026-12-04 | C4 was encoded against the function's domain (`r.fd`), not the type of the values it yields: a copy function compiled into a NORMAL string over a number operand (`pt_decide_function_domain` returns NULL for a fixed compiled domain) kept a VARCHAR domain over DOUBLE values and passed | model error, found at runtime: `concat (first_value (t.s + ?) over (order by t.id desc), 0)` with 1 on the optdebug build of `adc166c366` + the string read aborts in `qdata_strcat_dbval` (a DOUBLE operand of a VARCHAR reference); gdb: the `a_val_list` slot VARCHAR NORMAL | `ValType` added, C4 restated over it; the copy clause of `Retyped`; `mutant-no-copy-retype` |

## Decisions (grilling ledger)

| # | Decision | Date | Model |
|---|---|---|---|
| Q1 | C1-C4 are the claims | 2026-12-04 (user: "응") | the claims table |
| Q2 | the rule lives in `pt_function_reader_domain`, shared by the aggregate and analytic readers; not the producer (`pt_decide_node_domain`) | 2026-12-04 | `mutant-producer-str` violates C3 |
| Q3 | the readers take the decided domain, not the parse tree's string type in a NORMAL collation | 2026-12-04 | `mutant-option-reader-str` violates C4 once the number class is in |
| Q4 | no generation-time assert: the load check is the net (debug assert, release -1383) | 2026-12-04 | — |
| Q5 | an empty IN / ANY subquery over a rejecting operator raising its error (develop; 11.4 answers no row) is out of scope: a separate issue draft | 2026-12-04 | — |
| Q6 | a sql TC after the engine PR (cubrid-tc-author) | 2026-12-04 | — |
| Q8 | the two side findings are fixed in this ticket, not filed: the string consumers of a bind-retyped declared string (the COALESCE finding, widened to its class by the house rule that a regression the change turns worse is fixed here: `adc166c366` turned FIRST_VALUE's -1383 into LENGTH 0 and CONCAT NULL) and the unnested IN subquery's order (which also covers statements without binds: a division by zero); C3 is restated to exclude develop's plans whose readers contradict their values; Q7's refusal to retype copy functions is narrowed, not reversed: only a string compiled domain over a number or date operand (a recursive CTE's integer column keeps 'integer'); the JIRA body, design.md and test.md are re-drafted and uploaded | 2026-12-04 (user: "별도이슈 등록 안하고 여기서 수정한다. jira pr 본문 수정하면서 올려서 run all 다시해.") | C5-C9, `mutant-no-copy-retype`, `mutant-no-string-read`, `mutant-no-branch-declared`, `mutant-conv-any`, `InOrder` |
| Q7 | the number and date class is fixed in this ticket by the clause for every decided domain of no string type (not by retyping FIRST_VALUE, LAST_VALUE, NTH_VALUE, LEAD, LAG as MIN / MAX are: a recursive CTE column's `typeof (first_value (n) over (order by n))` is 'integer' in develop and 11.4); the JIRA body is re-drafted to this scope | 2026-12-04 (user: "다 이티켓에서 고쳐. jira도 다시써서 올리고.") | `ReaderDomain.cfg` (the clause), `mutant-null-only`, `witness-copy-number` |

## Runtime evidence

SA probes run in namespace jobs (`tools/fast-gate/fast-sa.sh`, fresh `en_US.utf8` database), CS probes through
`fast-cs-csql.sh` / `fast-cs-jdbc.sh`; scripts and outputs under `.git_ignored_dir/scratch/cbrd28629/`.

| Build | libcubrid / libcubridsa sha256 (head) | What |
|---|---|---|
| develop `132b68bc7f` release (11.5.0.3226-132b68b) | — | the defect: ticket 4 statements -1383; census5 58 of 80 executed statements -1383; census6 9 of 750 |
| develop `19d436cc48` optdebug | — | gdb at load: `stx_unpack_domain` counts 7 undecided VARCHAR LEAVE domains for p1 (BIT) and for FIRST_VALUE with 1; the function and `t.s + ?` decided NULL resp. DOUBLE; CS `fast-cs-csql`: the server asserts at `stream_to_xasl.c:269` |
| 11.4.7.1995-f39ab8c release | — | the reference answers (`Ref`): census5 80 statements, test.md SQL, JDBC 30 statements |
| `78a1c7b390` optdebug (11.5.0.3231-78a1c7b) | `4c46f4ed0f25…` / `abdb6f925f02…` | gdb: 0 undecided for p1 and FIRST_VALUE with 1 (function DOUBLE); SA ticket, census 1-6, retyped, sessvar, setbind (1,177 statements): 0 asserts, 0 -1383; CS csql and JDBC: 0 -1383, 0 server asserts; the same with `use_system_malloc=yes`, `MALLOC_CHECK_=3`, `MALLOC_PERTURB_=165`: no output difference |
| `78a1c7b390` release | `308a563783c8…` / `01f1f6514d9d…` | the same SA probes and JDBC: output identical to the optdebug build |
| `3803f0e9ba` (rebased on develop `7ec8a510cd`) optdebug (11.5.0.3233-3803f0e) | `c083a1d67c67…` / `098bfd98c3e2…` | SA probes (incl. the test.md SQL), CS csql and JDBC, the memory-check variants: output identical to `78a1c7b390`, 0 asserts, 0 leaks, no core; CTP sql (16 shards, testcases develop `b90027c50691`) 17,981 / 17,982 OK, the NOK `_13_issues/_26_2h/cases/cbrd_28239.sql` fails with the same 45-line diff on the develop `9629301d02` optdebug archive (the case's own merge, 2026-12-04); CTP medium 975 / 975 OK |
| `3803f0e9ba` release (11.5.0.3233-3803f0e) | `e0e20a9c03ec…` / `ad0b9ef26798…` | CS csql and JDBC: output identical to the optdebug build |
| `1ac0cac9df` (round 2: string read, branch typing, copy retype, IN order; rebased on develop `a76b0c0f68`) optdebug | `4bbac4e55440…` / — | SA k_agg, k_ana, k_fv, k_dir (string and NVL consumers over MAX, MAX OVER, FIRST_VALUE, derived column, scalar subquery, census of the consumer kinds), sub, shapes, inplan2, coal, div, tc2: results equal the same function over `t.s + ?` directly (k_dir, the direct form, is unchanged against develop and 11.4.7); typeof unchanged; CS csql: 0 asserts, no core; memory check (`use_system_malloc=yes`, `MALLOC_CHECK_=3`, `MALLOC_PERTURB_=165`): SA probes, DDL/INSERT multi-compile statements and 27 sampled sql-suite files, no output difference; CTP sql 17,984 / 17,985 OK (NOK cbrd_28239, 0 differing lines against develop `a76b0c0f68`), medium 975 / 975 |
| `a5b758a1a3` (the same three commits rebased on develop `eb4b7a676a`) optdebug (11.5.0.3242-a5b758a) | `b5089577fc56…` / `75e01f46768c…` | the 13 probe files: 0 differing lines against `1ac0cac9df`; memory check rerun (41 SA files, 10 CS files): 0 differing lines against the plain build, 0 asserts, 0 cores; CTP sql (16 shards, testcases `tc/pr-8938` merge `45315af91` with develop `98f686e7d`) 17,985 / 17,986 OK, the NOK cbrd_28239 fails with the same 45-line diff on the develop `eb4b7a676a` optdebug archive; medium 975 / 975; the TC cbrd_28629 NOK on develop `eb4b7a676a` (the server asserts in `stx_map_stream_to_xasl`), OK x3 and CCI OK on this build |
| `a5b758a1a3` release | `599970a340a5…` / `9da449981c8c…` | the 13 probe files: output identical to the optdebug build (timings aside) |

Against the references: census5 (80 executed statements) equals 11.4.7 in all; census6 (750) differs from develop in
the 9 statements develop refuses, each equal to 11.4.7; census 1-4 differ from develop only in its -1383 statements;
the recursive CTE, session variable and NULL bind probes equal develop; the test.md SQL equals 11.4.7 (0 differing
lines) and is refused by develop in 12 statements. JDBC result column type names: develop's VARCHAR / DOUBLE stay;
the newly running BIT statements without rows report the NULL type (an empty name, as 11.4 reports for every
analytic statement over a bind).

## Result

- 2026-12-04 (round 2), `tools/tla/tla-check docs/tla/CBRD-28629/` → `RESULT: OK`, run dir
  `.git_ignored_dir/scratch/tla/CBRD-28629-20261204-223853-2552748`.
- `ReaderDomain` (main, NComp 2): 132,056 states / 24,201 distinct, depth 7. `scale-3`: 13,299,716 / 1,727,221,
  depth 10, 390 s. Mutants: 14 of 14 rejected (round 1's 10 plus `no-copy-retype`, `no-string-read`,
  `no-branch-declared`, `conv-any`; `null-only` and `option-reader-str` also remove the copy retype, cubrid-tla P74).
  Witnesses: 8 of 8 reached. Apalache `apalache-indinv`: IndInv inductive (205 s).
- `InOrder` (main, NRows 3): 1,536 / 1,024, depth 2; `scale-4`: 12,288 / 8,192. Mutants: 2 of 2 rejected (`eq-first`
  violates C8, `where-after-join` violates C9). Witnesses: 2 of 2 reached. Apalache `apalache-indinv`: IndInv inductive.
- Spec sha256 (`summary.txt`): `ReaderDomain.tla` 37ed7bad53b92316c473e96626138ffe92f89e346a8248313def14bf44b7a606,
  `InOrder.tla` bb75b5b5c23e2a060fbb2ad5e6e69b82de4169c6ed8f4ab069cef54995160aee.
- Engine: round 1 `78a1c7b390` / `3803f0e9ba`; round 2 `1ac0cac9df`, rebased as `a5b758a1a3`, optdebug and release
  (`## Runtime evidence`); trace-exempt (design spec, see the top).
- Round 1 (2026-12-04, run `CBRD-28629-20261204-162131-1490198`): ReaderDomain C1-C4, 5 witnesses.

TLA+ 검증: 통과 — docs/tla/CBRD-28629/
- 속성: C1 safety TLC 통과 (CBRD-28629 Expected Result), C2 safety TLC 통과 (Expected Result, 11.4.7 실측), C3 safety TLC 통과 (develop 실행 문장 유지, 값과 읽는 자리가 어긋나던 계획 제외), C4 safety TLC 통과 (읽는 자리 타입 = 값 타입), C5 safety TLC 통과 (문자열 인자는 문자열로 읽음), C6 safety TLC 통과 (NVL 계열은 선언 문자열로 타입 결정), C7 safety TLC 통과 (문자열만 받지 않는 자리는 값 그대로), C8 safety TLC 통과 (풀린 IN은 WHERE가 버린 행의 오류를 내지 않음), C9 safety TLC 통과 (일치 결과는 그대로); IndInv 귀납성: Apalache (두 모듈), TLAPS 요청 없음
- 결함: 없음 (develop의 결함은 `mutant-dev-*`, `mutant-no-string-read`, `mutant-no-branch-declared`, `InOrder.mutant-eq-first`로 재현, 런타임 develop 132b68bc7f, a76b0c0f68, eb4b7a676a에서 재현)
- mutant: 16개 모두 위반 검출 (ReaderDomain 14, InOrder 2) / 살아남은 mutant: 없음
- 경계: NComp 2, scale 3; NRows 3, scale 4; IndInv 귀납성은 Apalache; liveness 주장 없음
- trace validation: trace-exempt (구현 전 설계 스펙; 코드와는 gdb 미결정 계수와 런타임 비교로 연결)
- 반례: 2건, 모두 모델 오류(`Meets`의 잘못된 가정, JDBC 실측으로 발견; C4를 값 타입이 아니라 fd 기준으로 적은 것, FIRST_VALUE concat assert로 발견) — 수정 후 Q7, Q8 결정
