# SharedHeap: Option 5B named shared heap with THREAD_ENTRY tcache (CBRD-28848)

trace-exempt: model checks the Option 5B refill/free/reclaim/side-table protocol before migrating callers; trace validation is owed once callers migrate (before leaving Draft), together with runtime checks and `MALLOC_CHECK_=3` smoke.

## Claim and sources
| Claim | Kind | Sentence | Source |
| --- | --- | --- | --- |
| C1 | safety (`SideTableSafe`) | Lock-free `rtmem_side_table_lookup()` on a live or cached chunk never observes cleared or stale metadata | `src/base/runtime_memory.c` `rtmem_shared_free`, `rtmem_shared_free_fast`, `rtmem_shared_free_meta` |
| C2 | safety (`NoDoubleOrNonEmptyUnmap`) | An extent is unmapped at most once and only when unlinked, empty (`live == 0`), and holding zero cached or flushing chunks | `rtmem_shared_free_meta` |
| C3 | safety (`AccountingExact`) | `held_bytes` and `set_aside` match linked extents, shard `live` covers live + cached, monitor `liveCnt` excludes cached blocks | `rtmem_shared_add_held`, `rtmem_shared_alloc_by_ptr`, `rtmem_shared_free_meta`, `rtmem_shared_get_stats` |
| C4 | safety / no deadlock (`NoLockInSysOrLeak`) | `sh->lock` is never held during `mmap`/`munmap` and OOM never leaves `sh->lock` locked | `rtmem_shared_alloc_by_ptr`, `rtmem_shared_free_meta` (`PAR-05`) |
| C5 | safety (`HandleConservation`) | Every live slot is owned by exactly one thread, and every releasing slot belongs to one thread in `free_release` | `rtmem_shared_alloc_by_ptr`, `rtmem_shared_free_meta` |
| C6 | safety (`CacheSafe`) | Every cached slot belongs exclusively to one thread's `THREAD_ENTRY::shared_tcache` in a linked extent, and every tcache flush releases under `sh->lock` | `src/base/runtime_memory.c` `rtmem_shared_alloc_by_ptr`, `rtmem_shared_free_fast`, `rtmem_sh_tcache_flush_bin`, `rtmem_shared_tcache_flush` |

## Refinement map (`src/base/runtime_memory.c`)
| Model | Code | One step because |
| --- | --- | --- |
| `AllocCacheHit` | `rtmem_shared_alloc_by_ptr`: pop slot from `THREAD_ENTRY::shared_tcache`, unpoison (optdebug), update `cached_bytes` | single thread owns `THREAD_ENTRY::shared_tcache` |
| `AllocTryHit` | `rtmem_shared_alloc_by_ptr`: lock -> `rtmem_fl_alloc_reuse` -> update `live_bytes` -> unlock | holds `sh->lock` |
| `AllocMiss` | `rtmem_shared_alloc_by_ptr`: lock -> freelist empty -> unlock | holds `sh->lock` |
| `RefillMmapOk` / `RefillMmapOom` | `rtmem_os_mmap_aligned` outside `sh->lock` | unlocked syscall |
| `RefillPublishOk` / `RefillPublishOom` | `rtmem_boot_calloc` + `rtmem_side_table_set_range` outside `sh->lock` | extent unlinked, no caller can see it yet |
| `RefillLinkAndAlloc` | lock -> link `extents_head` -> `rtmem_extent_init_chunks` -> alloc -> update `held`/`live`/`set_aside` -> unlock | holds `sh->lock` |
| `Transfer` | caller passes pointer to another thread | ghost ownership transfer |
| `BumpReclaimEpoch` | `rtmem_shared_free_meta`: pressure/reclaim bumps `reclaim_epoch` | monotonic atomic epoch bump |
| `TcacheSyncEpoch` | `rtmem_shared_tcache_flush` / alloc-free epoch check updates `seen_reclaim_epoch` once cache is empty | single thread owns `THREAD_ENTRY::shared_tcache` |
| `FreeToCache` | `rtmem_shared_free_fast`: push small block to `THREAD_ENTRY::shared_tcache`, poison (optdebug), add `cached_bytes` | single thread owns `THREAD_ENTRY::shared_tcache`; shard `live` stays incremented |
| `TcacheFlushStart` | `rtmem_sh_tcache_flush_bin` / `rtmem_shared_tcache_flush` (idle trim, retire/exit, bin overflow, pressure/epoch): pop block, unpoison (optdebug), subtract `cached_bytes` | single thread owns `THREAD_ENTRY::shared_tcache` |
| `TcacheFlushRelease` | `rtmem_sh_tcache_flush_bin` -> `rtmem_shared_free_meta`: lock -> release chunk -> retain or unlink/clear/drain -> unlock | holds `sh->lock` |
| `FreeLookup` | `rtmem_shared_free`: `rtmem_side_table_lookup(ptr)` | atomic acquire load without lock |
| `FreeRelease` | `rtmem_shared_free_meta`: lock -> release chunk -> if empty & (`!pressure` & (`empty_extent == NULL \|\| empty_extent == meta \|\| !rtmem_extent_is_empty(empty_extent)`)) retain, else unlink, clear side table, decrement `held`/`set_aside` -> unlock | holds `sh->lock` |
| `FreeUnmap` | `rtmem_os_munmap` + `rtmem_boot_free(meta)` | unlocked syscall after unlink + clear |

## Fault table
| Fault | Answer |
| --- | --- |
| OOM | modeled on both `mmap` (`RefillMmapOom`) and `side_table_set_range` (`RefillPublishOom`) |
| cross-thread free | modeled (`Transfer`) |
| tcache hit / reuse / idle & retire & overflow & epoch flush | modeled (`AllocCacheHit`, `FreeToCache`, `TcacheFlushStart`, `TcacheFlushRelease`, `BumpReclaimEpoch`, `TcacheSyncEpoch`, `witness-cache-reuse-flush`) |
| concurrent refill & reclaim | modeled (`witness-parallel-sys`) |
| pressure retain-0 vs normal retain-1 | modeled nondeterministically in `FreeRelease` / `TcacheFlushRelease` |
| `large_lock` (>1 MiB) | single leaf lock (`mmap` before lock, `munmap` after unlock) — strictly simpler instance of the same protocol |
| interrupt, latch timeout, spurious wakeup | not applicable: shared heap locks are leaf mutexes with no condition waits |

## Mutants and witnesses
| cfg | claim | change |
| --- | --- | --- |
| `mutant-unmap-before-clear` | C1 | clears `side[e]` after `munmap` instead of under `sh->lock` |
| `mutant-unlock-before-unlink` | C2 / C1 | unlocks before clearing `side[e]` |
| `mutant-skip-held-dec` | C3 | skips `heldExt -= 1` and `setAside -= 1` on reclaim |
| `mutant-unmap-nonempty` | C2 | unmaps extent when `live > 0` |
| `mutant-unmap-with-cached` | C2 / C6 | unmaps extent while another thread's tcache still holds a chunk of it |
| `mutant-forget-unlock-oom` | C4 | leaves `sh->lock` held on OOM |
| `mutant-mmap-under-lock` | C4 | keeps `sh->lock` held across `RefillMmap` |
| `mutant-dup-handle` | C5 | `Transfer` leaves `t1` in `slotHolders` after giving the slot to `t2` |
| `mutant-block-in-two-caches` | C6 | `FreeToCache` inserts the same cached block into two threads' caches |
| `mutant-flush-without-lock` | C6 | `TcacheFlushRelease` releases a cached block without holding `sh->lock` |
| `witness-cross-thread-free` | - | chunk allocated by `t1` freed by `t2` |
| `witness-parallel-sys` | - | `RefillMmap` and `FreeUnmap` run concurrently |
| `witness-cache-reuse-flush` | - | block freed to tcache is reused on `AllocCacheHit` and later flushed under `sh->lock` |

## Bounds
`Threads = {"t1", "t2"}`, `Exts = {1, 2}`, `Slots = {1, 2}`, `MaxOps = 3`. Scale: `scale-1` (`Threads = {"t1", "t2", "t3"}`, `Exts = {1, 2, 3}`, `Slots = {1, 2}`, `MaxOps = 3`), `scale-ops` (`Threads = {"t1", "t2"}`, `Exts = {1, 2}`, `Slots = {1, 2}`, `MaxOps = 5`).

Why `MaxOps = 3` already covers every transition and interleaving class:
- Op 1 refills extent 1 with 1 live slot and 1 free slot.
- Op 2 covers freelist reuse, tcache push (`FreeToCache`), tcache reuse (`AllocCacheHit`), and multi-live-slot extents.
- `Transfer` moves ownership across threads; freeing both slots reaches `emptyExt` retain (`pressure = FALSE`), unlink/clear/unmap (`pressure = TRUE`), and epoch bump + flush (`BumpReclaimEpoch`, `TcacheFlushStart`, `TcacheFlushRelease`).
- Op 3 overlapping with `FreeUnmap` lets `t1` run `RefillMmap` concurrently with `t2`'s `FreeUnmap` (`witness-parallel-sys`) and triggers a second extent plus OOM retries.
- `scale-ops` (`MaxOps = 5`) exercises repeated cache -> reuse -> flush -> retain -> drain -> re-mmap cycles.
- Inductive check: Apalache over `CInit` (`MaxOps \in Nat`, `MaxOps >= 1`, fixed `Threads`/`Exts`/`Slots`) covers all `MaxOps >= 1` symbolically.

## Result
- Date: `2026-12-28`
- Verdict: `RESULT: OK`
- Run dir: `/home/cubrid/dev/workspace/.git_ignored_dir/scratch/tla/CBRD-28848-shared-heap-20261228-221846-1977538`
- Engine SHA (target code of the refinement map): `284a63d808` (on top of `64ba374a81`, base `origin/develop` `45db690359`)
- Trace validation: `trace-exempt` until callers migrate (owed before leaving Draft; see top of this file)
- Proofs: TLAPS 요청 없음

| cfg | expect | got | states (gen/dist) | depth | time |
| --- | --- | --- | --- | --- | --- |
| `SharedHeap` | pass | pass | 505,177 / 136,036 | 24 | 16s |
| `SharedHeap.scale-1` | pass | pass | 36,940,882 / 7,200,369 | 26 | 931s |
| `SharedHeap.scale-ops` | pass | pass | 13,507,429 / 3,190,252 | 29 | 345s |
| `SharedHeap.mutant-block-in-two-caches` | violation `CacheSafe` | violation `CacheSafe` | 133 / 57 | 6 | 1s |
| `SharedHeap.mutant-dup-handle` | violation `HandleConservation` | violation `HandleConservation` | 140 / 64 | 6 | 1s |
| `SharedHeap.mutant-flush-without-lock` | violation `CacheSafe` | violation `CacheSafe` | 858 / 376 | 8 | 1s |
| `SharedHeap.mutant-forget-unlock-oom` | violation `NoLockInSysOrLeak` | violation `NoLockInSysOrLeak` | 54 / 28 | 5 | 2s |
| `SharedHeap.mutant-mmap-under-lock` | violation `NoLockInSysOrLeak` | violation `NoLockInSysOrLeak` | 34 / 15 | 4 | 1s |
| `SharedHeap.mutant-skip-held-dec` | violation `AccountingExact` | violation `AccountingExact` | 491 / 198 | 7 | 1s |
| `SharedHeap.mutant-unlock-before-unlink` | violation `SideTableSafe` | violation `SideTableSafe` | 514 / 238 | 7 | 1s |
| `SharedHeap.mutant-unmap-before-clear` | violation `SideTableSafe` | violation `SideTableSafe` | 507 / 229 | 7 | 1s |
| `SharedHeap.mutant-unmap-nonempty` | violation `NoDoubleOrNonEmptyUnmap` | violation `NoDoubleOrNonEmptyUnmap` | 780 / 340 | 8 | 1s |
| `SharedHeap.mutant-unmap-with-cached` | violation `NoDoubleOrNonEmptyUnmap` | violation `NoDoubleOrNonEmptyUnmap` | 2,070 / 909 | 9 | 2s |
| `SharedHeap.witness-cache-reuse-flush` | violation `NotCacheReuse` | violation `NotCacheReuse` | 415 / 177 | 7 | 1s |
| `SharedHeap.witness-cross-thread-free` | violation `NotCrossThreadFree` | violation `NotCrossThreadFree` | 486 / 222 | 7 | 1s |
| `SharedHeap.witness-parallel-sys` | violation `NotParallelSys` | violation `NotParallelSys` | 2,921 / 1,296 | 9 | 2s |
| `SharedHeap.apalache-indinv` | pass | pass | Apalache (`--cinit=CInit --length=1 --no-deadlock`) | 1 | 24s |

`summary.txt` sha256 (at check time):
```text
524a48ddad442f32f31c91157684f6c36b9abeccaa5ed721c6ec136e35fc30a6  SharedHeap.tla
426a3e5d61b349b55f5d7f40fbff285c06a08daf0cd59ac40d53a78713174db0  SharedHeap.apalache-indinv.cfg
49d29da0e7ffa1d6520e1e60e0a1a35ae9557b07ccebc3fbef44f5de9eee6525  SharedHeap.cfg
3e9ca4108dde4cf3862e5d0e3ea096049c06c0225e9b483ac00199270fb0f7df  SharedHeap.mutant-block-in-two-caches.cfg
6b6461add7f60725a926a259cfe686b8a357a4668d2d71c8c2e246dd8e66aaa1  SharedHeap.mutant-dup-handle.cfg
38688f507d72b77bb6ea9f0b5fb1cea4e53e2baf924bf1c7aba382f3be566e7f  SharedHeap.mutant-flush-without-lock.cfg
28eb72a2a536dfeada2b5631722e348ddb0e0ab31748fb0a10af631849c26dde  SharedHeap.mutant-forget-unlock-oom.cfg
4b0b95760eb59addeb9c182bf931214278eafe021adf302665af94a3442cfaed  SharedHeap.mutant-mmap-under-lock.cfg
1651c733a5306ff7a66fc7ed6b1a3ed894cb3c84cdb372fefb217d46f176f7f0  SharedHeap.mutant-skip-held-dec.cfg
cb05b46ed993605907fb53ea023ba184db9e3a81fb280a87cb0414f4418b7fea  SharedHeap.mutant-unlock-before-unlink.cfg
0275a3f65b117a12084e4895d16caa821e78bc6578f0576298602afe4950d576  SharedHeap.mutant-unmap-before-clear.cfg
08669b1fd7c230a49b2530526ef7dd5726c2ec3e1bcc174a1549e0acbb21bf74  SharedHeap.mutant-unmap-nonempty.cfg
00a11149233bc5799b9a3d94430300d46a5d09903fa77d0bb2def71d2fa0fc2a  SharedHeap.mutant-unmap-with-cached.cfg
50522fbc15a2d0740677b865687b376dc0c84c2e55dabd116d4c6de6ee5cd3ff  SharedHeap.scale-1.cfg
01f9719c9eb08963781936db35b3fefb974d0ae51d428d96aaafe4594a4842c1  SharedHeap.scale-ops.cfg
4f33b1e2f3eb3c04020ec2f7348f5620a0f25b3a964fd9281974bfb7df56adbe  SharedHeap.witness-cache-reuse-flush.cfg
891e6a048a3c04f08d095ec8eb8a972080b8ba1eaeb0ba2c19745b7120487c77  SharedHeap.witness-cross-thread-free.cfg
468d901cc6fe6656d3f58a4534e2959e494872b8df176c2a801e14ea239ddaf7  SharedHeap.witness-parallel-sys.cfg
f583209086f72267d43edeeb0ea67c0f95e497668d0d38db45aa1386bb07f793  MAP.md
```
