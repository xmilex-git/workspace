# BindCopyPosition — PR 8891 (CBRD-28563) at 317b40eea9

One user position of a prepared statement and every occurrence of it: the user's `?` ("orig"), the bind copies
`qo_reduce_equality_terms` puts where the column was ("copy"), and the copies a later translation's own reduction
makes ("lcopy"). Model of the PR head; the merge-base behavior is `Mutant = "dev"`.

## Claim and sources

| Claim | Property | Kind | Sentence | Source |
|---|---|---|---|---|
| C1 | `OrigReadsOwn` | equivalence | The reduced equality reads the bound value as its literal would be compared: a number as it is, a string against a number column by the comparison rule, a value against a string column cast to the string. | PR description TO-BE ("바인드 값을 그대로 비교해 리터럴과 같은 결과"); JIRA Expected Result |
| C8 | `NoRoundedRow` | safety | A fraction bound against a number column is never read as an INTEGER (or a string) by the equality, so no rounded row is returned. | JIRA CBRD-28563 Expected Result (`EXECUTE s USING 0.9` gives no row) |
| C2 | `CopyReadsWant` | safety | A copy whose context needs a domain (its own expected domain, or its rule's target) reads the value in that domain. | PR description ("놓인 자리의 연산자가 기대하는 형이 있으면 그 형의 파생 위치로"); CBRD-27583 derived positions |
| C2b | `TypedCopyDerived` | safety | A copy whose context types it reads a derived position of that type, whatever the user position's domain. | PR description, same sentence |
| C3 | `NoMissingDerived` | safety | No translation asks for a derived position it cannot make (`assert (false)` in `pt_derive_host_var_position`). | PR description ("첫 수정 c3a71faba ... assert 로 죽었습니다"); code comment in `pt_derive_host_var_position` |
| C4 | `PlainLaterKeepsUser` | equivalence | A later translation without `host_var_derive_later` (MERGE's) reads its copies at the user position as develop does and makes no derived position. | PR description ("파생 위치를 만들지 않는 나중 번역에서는 develop 처럼 사용자 위치를 읽고"); comment in `pt_assign_host_var_position` |
| C5 | `UntypedCopyReadsUser` | equivalence | A copy whose context needs nothing reads the user position, as on develop. | PR description ("문맥 형 없는 복사본 ... 같음") |
| C6 | `PadsReadChar` | safety | A copy of an equality with a CHAR column reads the column's CHAR(n) padded (CBRD-27583, unchanged). | PR description ("CHAR 열의 pads_to 경로 ... 그대로") |
| C7 | `CopyNeverTypes` | safety | A bind copy neither presets, records nor decides the user position. | `parse_tree.h` comment on `bind_copy`; PR description ("축소된 등호만 형을 정해") |
| C9 | `DecidedOnce` | safety | In every compilation with values the first walk decides the user position once. | `pt_assign_host_var_position` (walk->seen) |

## Refinement map

All steps run on the client in one thread on one `PARSER_CONTEXT`; no latch, lock or other thread touches the
arrays. One step = one call (or one branch of one call) that the trace logs; the arrays it writes are owned by the
parser.

| Action | Code site | Variables written | One step because |
|---|---|---|---|
| `Reduce` | `query_rewrite_term.c:qo_reduce_equality_terms` (bind_copy set on `arg2`, copied into every place by `pt_lambda_with_arg`) | `flag` | one rewrite call marks the copied node before substitution; a copy of a copy is marked again (MarkCopy per reduction) |
| `TypeStep` (preset) | `type_checking.c:pt_preset_hostvar_domain` (`host_var_expected_domains[index]`) | `expDom`, `presetBy` | one call per typed node; skipped for `bind_copy`, `pads_to`, auto parameters; writes only while `host_var_derived_from == NULL` |
| `TypeStep` (record) | `type_checking.c:pt_record_host_var_bind_domain` from `pt_preset_hostvar_domain` and `pt_collation_rule_cast` (`host_var_bind_domains[index]`) | `bindDom`, `bindBy` | one call; skipped for `bind_copy`, `rule_cast`, `pads_to`, a position with `PT_HOST_VAR_BIND_DOMAIN` |
| `Decide` | `parser_support.c:pt_assign_host_var_position` (pads branch, the PR's bind_copy branch, the seen block) | `pend`, `sub`, `expDom`, `seen`, `seenBy` | the branches are pure reads of the arrays up to the first write; the seen block writes `host_var_expected_domains[i]` and `walk->seen[i]` |
| `Rest` | `parser_support.c:pt_assign_host_var_position` below the seen block (`position`, `need`) | `pend`, `sub` | a read of the arrays and a comparison |
| `Derive` | `parser_support.c:pt_derive_host_var_position` (search, realloc, `pt_grow_host_var_positions`, `pt_set_derived_host_variable`, clears `bind_copy`) | `derived`, `okind`, `odom`, `flag`, `assertFail`, `laterNew` | one call; the search and the append are on the parser's arrays only |
| `SkipDerived` | `parser_support.c:pt_visit_host_var_occurrence` (index >= host_var_count: `pt_check_host_var_occurrence` only) | `j` | a derived node reaches no decision |
| `WalkDone` | `pt_assign_host_var_positions` end; `parse_dbi.c:pt_host_var_bind_domains_differ`, `pt_take_host_var_bind_domains` (the retake compilation, a fresh parser) | `comp`, `bd`, reset of the parser's position state | one decision after the walk |
| `LaterDone` / later walk | `execute_statement.c` MERGE's XASL-generation statement; `execute_schema.c:execute_create_select_query` (`host_var_derive_later = 1` around `mq_translate`) | `phase` | a second walk on the same parser (`walk->assign == false`) |

Callers: `qo_reduce_equality_terms` (macro in `query_rewrite.h` and its own recursion after `qo_fold_or_factors`);
`pt_preset_hostvar_domain` (`pt_preset_hostvar`, `pt_type_null_signature_binds`); `pt_record_host_var_bind_domain`
(`pt_preset_hostvar_domain`, `pt_collation_rule_cast`); `pt_assign_host_var_position` (`pt_visit_host_var_occurrence`
only); `pt_derive_host_var_position` (three calls in `pt_assign_host_var_position`, one in
`pt_derive_column_host_var_position`).

## Properties

| Property | Claim | cfg |
|---|---|---|
| `OrigReadsOwn` | C1 | main, scale-3, IndInv conjunct |
| `NoRoundedRow` | C8 | main, scale-3, IndInv conjunct |
| `CopyReadsWant` | C2 | main, scale-3, IndInv conjunct |
| `TypedCopyDerived` | C2b | main, scale-3, IndInv conjunct |
| `NoMissingDerived` | C3 | main, scale-3, IndInv conjunct |
| `PlainLaterKeepsUser` | C4 | main, scale-3, IndInv conjunct |
| `UntypedCopyReadsUser` | C5 | main, scale-3, IndInv conjunct |
| `PadsReadChar` | C6 | main, scale-3, IndInv conjunct |
| `CopyNeverTypes` | C7 | main, scale-3, IndInv conjunct |
| `DecidedOnce` | the walk's first-node rule | main, scale-3, IndInv conjunct |
| `IndInv` | all of the above plus well-formedness | main (TLC on every reachable state), apalache-indinv |

## Fault table

| Fault | Where | Modeled |
|---|---|---|
| error return | `pt_derive_host_var_position` OOM (realloc, `pt_grow_host_var_positions`), `pt_set_derived_host_variable` | not applicable: the error stops the walk (`walk->error`) and the statement fails; no position state is read after it; the PR adds no call that can fail except `parser_copy_tree`, whose NULL gives up the reduction of that term (`*wherep = save_where_next; continue`) as the existing copy branches do |
| OOM in the PR's `parser_copy_tree` | `qo_reduce_equality_terms` | not applicable: the term stays unreduced (no copy, no flag); the user position is decided as for `col = ?` alone |
| interrupt / cancel, lock timeout, latch failure, crash, spurious wakeup, concurrent DML, vacuum, checkpoint, HA apply | — | not applicable: client-side compilation on one thread, no shared server state |
| nested statement (SP SQL) | PL/CSQL static and dynamic SQL | not applicable as a fault: a nested statement is its own compilation with its own parser; runtime probe R04 (PL/CSQL `f28563` / `f28563d`) answers as the literal |
| a later translation's string value in a number argument | MERGE's statement with a CHAR bind | not modeled as an lcopy: that translation's type checking refuses it with -621 before its walk (trace `merge-char`: later walk with no occurrence, then `ERROR: Invalid data type`); pre-existing, CBRD-28603 |
| a copy whose rule target is the value's own type in a statement whose equality is compile-typed | — | not in the input set (`CopyRecs`): no recorded run had one (every `needderive` event has `need # posdom`, every `read` of a copy has `need=-1`); see Bounds |
| multiple user positions | multi-position statements | one position modeled; positions share only the derived array, whose search is keyed by the user index (`host_var_derived_from[k] == user_index`) |
| `pt_derive_column_host_var_position` | DML comparison with a derived column | not touched by the PR (passes `hv = NULL`, never reads `bind_copy`) |

## Mutants

Model mutants (each re-enables one guard the PR adds, or the merge-base):

| cfg | Mutant | Removes | Claim | Killed by |
|---|---|---|---|---|
| `mutant-dev` | `dev` | the marking (merge-base) | C1 | `OrigReadsOwn` |
| `mutant-dev-rounded` | `dev` | the marking (merge-base) | C8 | `NoRoundedRow` (the JIRA defect) |
| `mutant-presetonly` | `presetonly` | `|| bind_copy` in `pt_preset_hostvar_domain` (the record guard kept) | C2 | `CopyReadsWant` |
| `mutant-preset` | `preset` | the preset skip and the record guard together (P74: two protections of `bindDom`) | C1 | `OrigReadsOwn` |
| `mutant-record` | `record` | `!bind_copy` in `pt_record_host_var_bind_domain` (collation path) | C7 | `CopyNeverTypes` |
| `mutant-seen` | `seen` | `!bind_copy` in the seen rule | C7 | `CopyNeverTypes` |
| `mutant-devassign` | `devassign` | the flag at the assignment (both the branch and the seen guard) | C1 | `OrigReadsOwn` |
| `mutant-noderive` | `noderive` | the PR's bind_copy branch | C2b | `TypedCopyDerived` |
| `mutant-later` | `later` | `(walk->assign || host_var_derive_later)` in the branch (c3a71faba) | C3 | `NoMissingDerived` |
| `mutant-later-plain` | `later` | the same, where the first translation already made the derived position (reused, no assert) | C4 | `PlainLaterKeepsUser` |
| `mutant-noown` | `noown` | `own != NULL` in the branch | C5 | `UntypedCopyReadsUser` |
| `mutant-nopads` | `nopads` | the CHAR pad branch (unchanged by the PR; shows C6 is live) | C6 | `PadsReadChar` |
| `mutant-noseen` | `noseen` | the first-node rule for every node | C9 | `DecidedOnce` |

The same mutants as code, env-gated (`CUBRID_TLA_MUTANT`) in the instrumented build, run through `just ctp sql`
on the review copy of `cbrd_28563` plus the 24 + 6 probe statements (`.git_ignored_dir/scratch/pr8891/instr/mut/`),
differing lines against the unmutated build:

| Code mutant | TC lines | probe lines | multi lines | Observed |
|---|---|---|---|---|
| mark | 19 | 23 | 8 | the merge-base answers (0.9 reads 1) |
| presetonly | 0 | 8 | 0 | `-621` for a string bind `'1'` (P14, P20): an earlier copy compares its need with the copy-preset INTEGER and reads the CHAR value in SUBSTR (trace `p14-presetonly`) |
| preset | 19 | 27 | 8 | the merge-base answers through the bind-domain retake |
| record | 0 | 0 | 0 | no run had a collation-cast copy: the structural claim C7 alone kills it |
| seen | 0 | 0 | 0 | answer-neutral: a typed copy returns in the bind_copy branch before the seen block; an untyped copy decides the same value-typed position (C7 alone kills it) |
| devassign | 13 | 6 | 0 | `-21019`/`-21024` and wrong rows |
| noderive | 0 | 0 | 0 | answer-neutral: in a compilation with values the rule below derives the same position (`need = own`); CTAS's derive_later translation gives its copy no context domain (trace `ctas-none`, 262 events identical under the mutant); C2b alone kills it |
| later | 6 | 4 | 0 | `Error:-21019` (debug assert) on MERGE |

## Witnesses

| cfg | Outcome reached |
|---|---|
| `witness-dev-rounded-row` | on develop, a NUMERIC fraction read as INTEGER by the reduced equality (the JIRA defect) |
| `witness-copy-derived-int` | a SUBSTR copy reads a derived INTEGER position |
| `witness-plain-later-user` | MERGE's later copy in SUBSTR stays at the user position |
| `witness-retake` | the bind-domain retake compilation (under `preset`; never on the head: IndInv `comp = 1`) |
| `witness-typed-position` | a string-column equality decides a typed position that an untyped copy reads |

## Trace validation

Instrumented scratch worktree `~/dev/cubrid-worktree/pr8891-instr` at 317b40eea9, added lines only
(`git diff | grep -E '^-[^-]'` prints nothing; 3 files, 146 insertions), built optdebug into
`/home/cubrid/optdebug/CUBRID-pr8891-instr` (worktree and install deleted after the review; the diff is
`.git_ignored_dir/scratch/pr8891/evidence/instrumentation.diff`) (libcubrid.so.11.5 sha256 ec5ad43a2574de0a…, libcubridsa.so.11.5
a50e3503d0d52eb8…). Runs through `csql -S` on a scratch database, `CUBRID_TLA_TRACE=<log>`:

| Run | Statements | Events | cfg |
|---|---|---|---|
| `RunIssue` (`traces/issue.log`) | `? = n and substr(c, n, n) …` with 0.9, 1, `'1'`; the JIRA query with 0.9; `n = ? and n + 1 > 0` | 98 | `witness-trace-issue` |
| `RunTypedEq` (`traces/typed.log`) | VARCHAR column equality with `'01'` and 1; CHAR column (pads); `n = ? and substr(c, n, 1) = 'a' and n is not null` with 1.0 | 124 | `witness-trace-typed-eq` |
| `RunMerge` (`traces/merge-char.log`) | MERGE with `'1'`, 1, 1.0 (later translation) | 42 | `witness-trace-merge` |
| `RunCtas` (`traces/ctas-none.log`) | CTAS with 1.0, `'1'`, 0.9 (derive_later translation; internal multi-position statements) | 262 | `witness-trace-ctas` |

Corrupted runs (one outcome flipped, seq kept): `BadSeenCopy` (a copyderive logged as the copy deciding the
position, event 6) stops at depth 6; `BadNew` (a reused derived position logged as new, event 9) stops at depth 9;
`BadPos` (the equality's read at an INTEGER position after the NUMERIC compile, event 25) stops at depth 25.

Actions the runs do not reach: the retake (`WalkDone` THEN branch: unreachable on the head, IndInv `comp = 1`;
reached by code mutant `preset`), `DeriveMissing` (C3; reached by code mutant `later`), the collation record of a
copy (no probe made a collation-cast copy). An event of another user position (pos or user # 0) belongs to another
instance of the model and is skipped.

## Dead expressions

- `BindCopyPosition.tla:256`: `Apply`'s `seen` arm when `Rest` applies it; `RestRes` never returns `seen`
  (only `DecideRes` does, and its result reaches the same arm from `Decide`).
- `BindCopyPosition.tla:301`, `BindCopyPosition.tla:302`, `BindCopyPosition.tla:303`, `BindCopyPosition.tla:304`:
  the retake compilation in `WalkDone`; on the head no copy records a bind domain and the equality's own record
  equals the planned domain (IndInv `PositionOK`: `comp = 1 /\ ~bd`, `bindDom = OrigCtxDom`); reached by
  `witness-retake` under `Mutant = "preset"`.

## Bounds

- Main: `NCopy = 2` (1..2 copies, the equality anywhere in walk order, 0..1 later copy), every value type
  (`int`, `num` with and without a fraction, `char`), both column classes (number, string; CHAR with pads), all
  three later kinds. Scale: `NCopy = 3`.
- IndInv: Apalache with `NCopy = 3` fixed in `CInit` (the slot range must be constant); TLC checks it on every
  reachable state of the main and scale cfgs.
- Not covered: several user positions in one model (independent but for the derived array, keyed by user index);
  a copy whose rule target equals the value's type under a compile-typed equality; NULL binds (a NULL compares
  UNKNOWN in every domain); a driver prepare without values (no plan: the trace spec covers its walk, act=untyped).
- TLAPS 요청 없음.

## Result

- Date: 2026-12-05. `tools/tla/tla-check .claude/review/PR-8891/tla/bind-copy-position` -> `RESULT: OK` (28 cfgs
  PASS), run dir `.git_ignored_dir/scratch/tla/bind-copy-position-20261205-172604-3809174`.
- Main `NCopy = 2`: 40818 states / 36138 distinct, depth 19. Scale `NCopy = 3`: 270302 / 236930, depth 23.
- Mutants: 13 cfgs, every one violates its claim (C1 x3, C2, C2b, C3, C4, C5, C6, C7 x2, C8, C9).
- Witnesses: 5 reached.
- Apalache `apalache-indinv` (`NCopy = 3` in CInit, `--length=1 --no-deadlock`): PASS; groups 1/3, 2/3, 3/3 passed
  with `tools/tla/apalache-split` before the record run.
- Trace validation: 4 runs accepted (98, 124, 42, 262 events), 3 corrupted runs refused at the corrupted event
  (6, 9, 25); engine 317b40eea9 plus 146 added lines, optdebug, libcubrid.so.11.5 sha256 ec5ad43a2574de0a…,
  libcubridsa.so.11.5 a50e3503d0d52eb8….
- TLAPS 요청 없음.
- Spec sha256: `75a504ea1aed63aa6d9a9cb95d1e0adc4e73ce8cf4ebd3a26ae72fd9afe0c35a  BindCopyPosition.tla`,
  `d614d0aa838a7f6990828d60867a1a4768703765ca42200f59ab4bcbab340ca9  BindCopyPositionTrace.tla`,
  `4f5c713378cf34b8249bd34c1355effebbd0e84089bc349e6216eb125174a460  BindCopyPositionTraceData.tla`.
- Counterexamples on the head: none.
