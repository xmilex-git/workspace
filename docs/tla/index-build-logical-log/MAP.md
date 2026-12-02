# Index build with a logical start/end log instead of page images (TLA+ ledger)

Goal (the user, 2026-11-25): an index build logs no page content, only a build-start record (which class, which
columns, which index definition) and a build-end record; commit, rollback, crash recovery, media recovery and
point-in-time recovery all work from those two records; every index build (loaddb, CREATE INDEX from csql in SA and
CS mode) runs this way, not only `loaddb --no-logging-index`.

trace-exempt: design before implementation (no code yet); the refinement map names the code the design changes
(origin/develop 424cab5ef6, which holds CBRD-27298 / PR #8119, merge 268a2ed4d3 of 2026-11-23).

## History: why the earlier attempt stopped where it did

| # | Earlier blocker | Source | Status in this design |
|---|---|---|---|
| H1 | Media recovery cannot replay page content, so restoredb refuses at the barrier | CBRD-27071 body; log_recovery.c `log_recovery_refuse_no_logging_index_replay` | replaced by the rebuild at the end of media recovery (round 1 Q2) |
| H2 | The 2026-07-19 version had a pending/identity/publication machine with restore cleanup (drop the index after restore); removed on 07-20 for size (-5.1k) and scope | CBRD-27071 comments 07-19, 07-20 | the rebuild replaces "drop after restore"; the identity question returns (round 2) |
| H3 | Index identity: VFID reuse or a re-create in the same second could make recovery act on the wrong index; fixed then by (file id, create LSA) | CBRD-27071 comment 07-19 item 2 | open (round 2) |
| H4 | Old log consumers and the new record | CBRD-27071 comment 07-19 (2nd) | settled then: a new rcvindex in LOG_REDO_DATA is skipped by applylogdb/copylogdb; an old binary restoring a new chain stays unsupported |
| H5 | 2PC: commit classification of a build in the informing-participants state | CBRD-27071 comment 07-19 item 1 | open: an in-doubt build at the end of recovery is neither committed nor aborted (round 2) |
| H6 | HA, distributed transactions, mixed versions were kept out by limiting the surface to loaddb | CBRD-27071 comment 07-20 | HA replicates CREATE INDEX as a statement (CBRD-27298 side note), the slave builds by itself |
| H7 | The durability gate flushes the whole buffer pool and syncs every volume (`pgbuf_flush_all`, `fileio_synchronize_all`): acceptable only with no concurrent traffic | btree_load.c xbtree_load_index gate comment | open: a gate limited to the build's file is needed for CS traffic (round 2) |
| H8 | Vacuum notifications (RVBT_MVCC_NOTIFY_VACUUM, one per row whose MVCC ids are not all-visible) capped at 64 MB, -1377 | CBRD-26678 final spec; btree_load.c `bt_load_*vacuum*` | open (round 1 Q4) |
| H13 | The catalog is logged physically (class records and representation pages as images), so recovery cannot learn an index's definition from catalog log records, and the definition at the build may differ from the one after a later ALTER | the user, 2026-11-25 (heard objection) | D1 rebuilds after redo and undo, when the catalog is committed-consistent, and reads the definition there (`mutant-desc-from-start`: a definition taken from the build record misses the rows of a class added later); round 2 |
| H14 | The server has no entry that builds an index by itself: `xbtree_load_index` has two callers, the network handler `sbtree_load_index` and the SA client stub, and every argument is computed by the client (schema_manager.c `allocate_index`) | the user, 2026-11-25 (heard objection); code-index callers | a new server entry is needed; its inputs exist on the server (OR_INDEX: atts, asc_desc, prefix lengths, filter `pred_stream`, function `expr_stream`, fk, type, btid; key domain heap_file.c:14608, locator_sr.c `locator_make_midxkey_domain`; classes `heap_get_class_subclasses`, `partition_get_partition_oids`); round 2 |
| H9 | Serial builds (n_shards < 2), SA mode, WITH ONLINE, n_classes > 1 fall back to the fully logged build | CBRD-27071 spec; btree_load.c `bt_load_demote_to_logged`, `bt_load_parallel_enabled` | open (round 1 Q3) |
| H10 | Incremental backup chains: replay starts at the level-0 checkpoint, so a build after level 0 always reached the refusal; build/backup overlap leaves pages out of a backup | CBRD-27298 (merged, PR #8119): the refusal now fires only when the barrier is not before the top-level backup's page-copy start (`start_log_end_lsa` in the backup header, log_recovery.c `log_rv_no_logging_index_is_covered_by_backup`); a no-logging build and a backup's page copy exclude each other (`logpb_no_logging_index_build_begin`, a build during a backup falls back to logging) | the rebuild replaces the remaining refusal; the exclusion and the covered judgment are round 2 questions |
| H11 | A refused restoredb has already overwritten the volumes and the DB starts without recovery | CBRD-28047 | the refusal disappears; a rebuild that fails at the end of recovery is the new failure point (round 2) |
| H12 | Forced checkpoint before every online full backup (CBRD-27197, CBRD-27293 side effects) | CBRD-27298 | already removed by PR #8119 (`logpb_backup_ensure_fresh_checkpoint` is gone on origin/develop) |

## Claim and sources

| Claim | Kind | Sentence | Source | Status |
|---|---|---|---|---|
| C1 | safety | After crash or media recovery to any stop point, an index that exists holds an entry for every live row of the recovered heap. | the user's goal (recovery and point-in-time recovery work) | confirmed round 1 (Q1) |
| C2 | safety | Recovery never applies a physiological index log record to a page image other than the one it was written on. | WAL redo contract (page LSA, slot-relative redo) | confirmed round 1 (Q1) |
| C3 | safety | After recovery the index exists exactly when its build committed at or before the stop point. | the user's goal (commit, rollback) | confirmed round 1 (Q1) |
| C4 | safety (cost) | The build logs no record whose count grows with the index's pages or rows: a build-start and a build-end record only (the root page's own WAL record and the file's sector reservation stay). | the user's goal ("로그에는 2개만"), round 1 Q4 | confirmed round 1 (Q4) |

## Decisions

| # | Decision | Round | Model |
|---|---|---|---|
| D1 | Media recovery marks an index rebuild-pending when it replays its build-start or build-end record, skips redo and undo of that index's pages, and rebuilds every committed pending index from the recovered heap after redo and undo (at the stop point for a point-in-time recovery). Rebuilding at the build-end record and replaying later records on it is rejected: vacuum removes a row the build loaded while the build runs, so the rebuilt page differs from the page later records were written on. Copying the built pages into the log archive is rejected: no point-in-time recovery inside the window. | 1 (Q2) | correct variant; `mutant-replay-at-end`, `mutant-no-skip`, `mutant-no-rebuild`, `mutant-pending-on-start-only` |
| D2 | Every index build except WITH ONLINE runs this way: serial and parallel, CS and SA, csql and loaddb, ADD PRIMARY KEY/UNIQUE/FOREIGN KEY, an index spanning several classes. The `--no-logging-index` option of loaddb is removed (not kept as an ignored option). WITH ONLINE is a follow-up ticket. | 1 (Q3) | the model's build holds SCH_M |
| D3 | Strict: the per-page records (RVBT_GET_NEWPAGE, per-page file allocation) become a sector reservation of the build's file; the per-row RVBT_MVCC_NOTIFY_VACUUM records and the 64 MB cap (-1377) go away, the build-end record tells vacuum to pass over the index once when its log block is vacuumed; the sticky root keeps its WAL record. | 1 (Q4) | `BuildLogConstant`, `mutant-per-row-record`; `VacuumLate` is the pass |
| D4 | The rebuild at the end of media recovery is done in place: the same file and the same sticky root page, so the BTID the catalog holds (the class's own entry, a foreign key's `ref_class_pk_btid`, a primary key's `self_btid` list in other classes) stays valid. An ordinary build still creates a new file. New code: a file-manager operation that empties a file but its sticky first page, a build variant that loads into an existing BTID (four `btree_create_file` sites), no file destroy when the rebuild fails, the overflow-key file destroyed and re-created. | 2 (Q3) | `Rebuild` (the BTID is not modeled) |
| D5 | The exclusion between a build and a backup's page copy (`logpb_no_logging_index_build_begin`) is removed. A build-end record before the top-level backup's page-copy start (`start_log_end_lsa`) is covered and is not rebuilt; one at or after it is rebuilt. The build stamps its pages with the build-start record's LSA so an incremental backup selects them. | 2 (Q5) | `Covered`, `mutant-covered-by-start`, witnesses `covered-used`, `overlap-rebuilt` |
| D6 | A build whose transaction is prepared (2PC in-doubt) at the end of media recovery stays pending under the transaction's reacquired locks (lock_manager.c `lock_reacquire_crash_locks`); the commit decision rebuilds it, the abort decision destroys it. | 2 (Q6) | `rindoubt`, `ResolveCommit`, `ResolveAbort`, `mutant-indoubt-dropped` |
| D7 | The durability gate flushes only the build file's dirty pages and syncs only the volumes that hold them. | 2 (Q7) | `Gate` (the model has one index, so the scope of the flush is not distinguished) |
| D8 | One rule decides between the disk pages and a rebuild. The build's order is start record, page writes, gate, end record, commit, so an end record in the log means the pages reached that disk. Restart after a crash never rebuilds: an uncommitted build is undone (file destroyed), a committed one is used from the disk. restoredb rebuilds exactly the committed indexes whose end record is at or after the backup's page-copy start (D5). | 2 Q1, confirmed round 3 | `CrashRebuild = FALSE` is the design; `IdxBuildLog.crash-rebuild.cfg` is the comparison of the option not taken; `mutant-no-gate` |
| D9 | The build records carry the identity only (class OID, BTID); the rebuild reads the index definition (attribute ids, order, prefix, function expression, filter, classes) from the catalog after redo and undo. A BTID the catalog no longer lists (index or class dropped, build not committed) leaves the pending set with its destroyed file. A pending file that still exists while the catalog does not list its BTID cannot arise from a correct recovery; if met, the file is kept, the BTID goes to the error log and recovery continues. | 2 Q2, confirmed round 3 | `mutant-desc-from-start`, `Drop`, witness `dropped-while-pending`; the orphan case is not modeled (no reachable state) |
| D10 | The rebuild runs after redo and undo, in the boot of restoredb, before the database opens. The pending mark is durable: a rebuild that fails or is killed leaves it, the next start tries again, and the database does not open while a committed index is pending. The way out of a rebuild that cannot succeed is a restore to a point before that build's commit (C3 drops the index). | 2 Q4, confirmed round 3 | `BootRebuild`, `BootRebuildFail`, `Open`, `mutant-fail-clears-pending`, `mutant-no-rebuild`, witness `retried-after-fail` |
| D11 | The per-row vacuum notifications are replaced: the build-end record says whether the build loaded an entry that still carries an MVCC id, and vacuum, when it processes that log block, passes over the index's leaves once. After a restore, vacuum's older records may name an entry the rebuilt index does not hold; vacuum skips it (the delete case does today, btree.c `btree_key_delete_remove_object`, BTREE_OP_DELETE_VACUUM_OBJECT; the insert-id case is [VERIFY]). | 2 Q8, confirmed round 3 | `VacuumLate` is the pass |

## Counterexamples

| Run | Counterexample | Class |
|---|---|---|
| main cfg, depth 9 | a checkpoint taken while the committed index has an unflushed change, crash, the change is before the replay start | model error: a checkpoint's redo start is the smallest oldest_unflush_lsa (log_page_buffer.c `logpb_checkpoint`); `Checkpoint` and `BackupBegin` now require `~Unflushed` |
| main cfg, depth 15 | a point-in-time stop before the backup's end, with index pages copied after later changes | model error: log_page_buffer.c `logpb_check_stop_at_time` refuses a stop time before the backup's end; `MediaStart` now stops at `bk.epos` or later |

| main cfg, depth 12 | DROP INDEX after a checkpoint, crash, redo of an older index record on a page the drop deallocated | model error: a deallocated page carries its deallocation record's LSA (page_buffer.c:15996 RVPGBUF_DEALLOC), so the older redo is skipped; `Drop` now advances `dlsa` |

## Refinement map (design over origin/develop 424cab5ef6)

| Model action | Code | One step because |
|---|---|---|
| `Ins`, `Del` | locator_sr.c `locator_insert_force` / `locator_delete_force` -> btree.c key insert / MVCC delete, each logged physiologically | one log record per page change under the page latch |
| `Advance` | vacuum.c oldest visible MVCCID moves | not logged |
| `Vacuum` | vacuum.c `vacuum_process_log_block`: index entries, then the heap record | one log record per page change |
| `VacuumLate` | the build's RVBT_MVCC_NOTIFY_VACUUM processed by vacuum | as `Vacuum` |
| `BuildStart` | btree_load.c `xbtree_load_index` (file create, heap scan with `oldest_visible_mvccid`, sort, leaf build with `btree_log_page (no_redo)`) | the content is not logged, so its internal steps are invisible to recovery |
| `Gate` | btree_load.c gate: `pgbuf_flush_all` + `fileio_synchronize_all` | one durability point |
| `BuildEnd` | btree_load.c `log_append_postpone (RVBT_NO_LOGGING_INDEX_DURABLE)` today | one log record |
| `BuildCommit`, `BuildAbort` | log_manager.c commit / abort; the abort undo destroys the file (`file_create` undo) | one log record |
| `Alter` | the catalog change that adds a class to a spanning index (class record and representation pages, logged as images) | one committed change |
| `Flush`, `Checkpoint` | page_buffer.c flush, log_page_buffer.c `logpb_checkpoint` | the disk copy and the replay start move |
| `BackupBegin`, `BackupCopy` | log_page_buffer.c `logpb_backup`: the replay start, then the page copy and the backup's end | two points of one backup |
| `BuildPrepare`, `ResolveCommit`, `ResolveAbort` | log_2pc.c prepare and the coordinator's decision after recovery | one log record each |
| `Drop` | DROP INDEX commit: the file destroy postpone | one committed change |
| `BootRebuild`, `BootRebuildFail`, `Open` | new: boot_sr.c `boot_restart_server` after `log_initialize` (recovery), before clients are accepted | the rebuild is invisible until it ends; the pending mark is the only state a failure leaves |
| `MediaStart`, `CrashStart`, `ReplayStep`, `RecoverFinish` | log_recovery.c `log_recovery` redo, undo; the rebuild is the new end-of-recovery step | one log record per step |

## Fault table

| Fault | Status |
|---|---|
| crash / `kill -9` | modeled as an image at any log position (`Backup`) with recovery from it |
| concurrent DML | modeled before and after the build; not during it (SCH_M); WITH ONLINE is round 1 Q3 |
| vacuum | modeled at every point, during the build included |
| error return, interrupt, OOM in the build | the build aborts (`BuildAbort`) |
| error in the rebuild at the end of recovery | not modeled yet (round 2) |
| 2PC in-doubt build | not modeled yet (round 2) |
| lock timeout, latch failure, spurious wakeup, HA log apply, nested statement | not applicable at this abstraction: the build holds SCH_M, recovery is single-threaded, HA replicates the statement |

## Mutants

| Mutant | Claim | Expect |
|---|---|---|
| `replay_at_end` | C2 | violation NoCorruptRedo |
| `no_skip` | C2 | violation NoCorruptRedo |
| `no_rebuild` | C1 | violation RecoveredCoversLive |
| `no_gate` | C1 | violation RecoveredCoversLive |
| `covered_by_start` | C1 | violation RecoveredCoversLive |
| `indoubt_dropped` | C3 | violation ExistsIffCommitted |
| `fail_clears_pending` | C1 | violation RecoveredCoversLive |
| `keep_loser` | C3 | violation ExistsIffCommitted |
| `desc_from_start` | C1 | violation RecoveredCoversLive |
| `per_row_record` | C4 | violation BuildLogConstant |

## Witnesses

| Witness | Outcome |
|---|---|
| `skipped-then-rebuilt` | redo of index records skipped while pending, then the rebuild covers a live row |
| `redo-on-image` | an image taken after the gate: later index records redo on it normally |
| `pitr-dropped` | a point-in-time stop before the build commits drops the index |
| `crash-redo-on-disk` | restart after a committed build: later index records redo on the disk pages, no rebuild |
| `overlap-rebuilt` | a backup that began while the build ran: the index is rebuilt |
| `covered-used` | a build that ended before the backup's page copy: the image is used, no rebuild |
| `widened-rebuilt` | the rebuild holds a row of a class added after the build |
| `indoubt-commit-rebuilt` | a prepared build resolved as commit after recovery is rebuilt |
| `dropped-while-pending` | an index dropped later in the replayed log leaves the pending set |
| `retried-after-fail` | a rebuild that failed once is rebuilt at the next start |

## Dead expressions

| Line | Why |
|---|---|
| IdxBuildLog.tla:115, 116 | dead only in the `BuildNote` instance of `Append` (the other instances evaluate them): `BuildNote` is the `per_row_record` mutant's action |
| IdxBuildLog.tla:192, 193 | `BuildNote` body, mutant only |
| IdxBuildLog.tla:301 | dead only in the `vidx` instance of `IdxRedo`: `VacuumLate` requires a committed index, so a `vidx` record always has `hasIdx` (the code: vacuum's pass works on the index the build-end record names) |
| IdxBuildLog.tla:311, 312 | the C2 violation branch; reached only by mutants |
| IdxBuildLog.tla:348-351 | the `replay_at_end` mutant branch |
| IdxBuildLog.tla:364 | the last ELSE: replay never reaches a `nop` or `note` slot in the correct variant (rstop <= len, `note` is mutant only) |

## Bounds

N = 2 rows, MaxLog = 7 records; scale N = 3, MaxLog = 7.

## Result

Not verified yet (round 2 open). 2026-11-25: main cfg `IdxBuildLog` pass, 78,564,708 states / 63,680,525 distinct,
depth 25, run `.git_ignored_dir/scratch/tla/index-build-logical-log-20261125-132932-384404/`; mutants, witnesses and
the `crash-rebuild` comparison passed on the spec before the two model-error fixes and are being rerun; scale and
IndInv (Apalache) not run. TLAPS: not requested.
