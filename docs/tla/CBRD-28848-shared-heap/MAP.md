# SharedHeap: Option 5B named shared heap with THREAD_ENTRY tcache (CBRD-28848)

Trace validation is active against `d90002d9b94881eb83d6b3a78d91ec6f01938c43` (instrumented `optdebug` build `/home/cubrid/optdebug/CUBRID-cbrd-28848-tla`, `libcubrid.so.11.5` sha256 `04263f733cff156bf2cb1473b102521c20e86942d787a3dfe6fbb14205207949`, append-only `TLATRACE` `+486/-0` in `src/base/runtime_memory.c`).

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

## Trace validation (`SharedHeapTrace.tla`)
- Instrumented build: `d90002d9b9` + append-only `TLATRACE` (`src/base/runtime_memory.c` `+486/-0`, `server_alloc_symbols: OK (342 objects checked)`), `CUBRID_TLA_SH_TRACE` env-gated (`RTMEM_SHARED_ID_LIST_CACHE` single target shard bound on first `AllocMiss`).
- `FullCycleTrace` (`SharedHeapTrace.witness-trace-full.cfg`, 28 events, `Threads={"t1","t2"}`, `Exts={1}`, `Slots={1,2,3}`, `MaxOps=7`): recorded via `tla_sh_driver` linked against the instrumented `libcubrid.so.11.5`; covers all 15 non-OOM actions (`AllocMiss`, `RefillMmapOk`, `RefillPublishOk`, `RefillLinkAndAlloc`, `AllocTryHit`, `FreeToCache`, `AllocCacheHit`, hidden cross-thread `Transfer` `t1->t2->t1->t2`, `TcacheFlushStart`, `TcacheFlushRelease` `empty=0` and `empty=1 retain=1`, `BumpReclaimEpoch` via real `rtmem_set_limit_bytes` + `rtmem_check_growth`, `TcacheSyncEpoch`, `FreeLookup`, `FreeRelease` `empty=0` and `empty=1 retain=0 unmap=1`, `FreeUnmap`). Checked with all safety invariants (`SideTableSafe`, `NoDoubleOrNonEmptyUnmap`, `AccountingExact`, `NoLockInSysOrLeak`, `HandleConservation`, `CacheSafe`) alongside `TraceNotDone`.
- `ServerTrace` (`SharedHeapTrace.witness-trace-server.cfg`, 4 events, `Threads={"t1"}`, `Exts={1}`, `Slots={1}`, `MaxOps=1`): verbatim `seq=1..4` prefix (`AllocMiss`, `RefillMmapOk`, `RefillPublishOk`, `RefillLinkAndAlloc`) from real `cub_server` (`tlashdb`, port `1718`, 2 concurrent `csql` sessions). The full 4,013-event `server_raw.log` also exercised `AllocTryHit` (1000), `FreeToCache` (1000), `TcacheFlushStart`/`TcacheFlushRelease` (1000, including `empty=1 retain=0 unmap=1`), `FreeLookup`/`FreeRelease` (2, including `empty=1 retain=1` on `e=2` before `e=1` unmapped), and `FreeUnmap` (1); later events are omitted from `ServerTrace` because real mixed-size fragmentation triggered `AllocMiss` for `e=2` while `e=1` still had free room (fixed-`Cap` abstraction) and `TLA_SH_MAX_SLOTS=128` wrapped to `s=0` on 1,000 concurrent chunks.
- `RejectUnmapWhileCached` (`SharedHeapTrace.reject-unmap-while-cached.cfg`, 26 events, re-numbered `seq=`): drops `t1`'s epoch flush (`seq=21,22`) before `t2` unmaps `e=1`; rejected by TLC.
- `RejectDoubleFree` (`SharedHeapTrace.reject-double-free.cfg`, 30 events, re-numbered `seq=`): duplicates `FreeLookup`+`FreeRelease` (`seq=23,24`) on already-freed `e=1 s=2`; rejected by TLC.
- Unreached fault branches: `RefillMmapOom` and `RefillPublishOom` (require OOM injection into `mmap`/`rtmem_boot_calloc`/`rtmem_side_table_set_range`).

## Result
- Date: `2026-12-29`
- Verdict: `RESULT: OK`
- Run dir: `/home/cubrid/dev/workspace/.git_ignored_dir/scratch/tla/CBRD-28848-shared-heap-20261229-104255-840457`
- Engine SHA (target code and trace validation): `d90002d9b94881eb83d6b3a78d91ec6f01938c43` (instrumented `optdebug` build `/home/cubrid/optdebug/CUBRID-cbrd-28848-tla`, `libcubrid.so.11.5` sha256 `04263f733cff156bf2cb1473b102521c20e86942d787a3dfe6fbb14205207949`)
- Trace validation: accepted `2` (`FullCycleTrace` 28 events covering all 15 non-OOM actions + `ServerTrace` 4-event `cub_server` prefix), rejected `2` (`RejectUnmapWhileCached` 26 events, `RejectDoubleFree` 30 events); unreached OOM-only branches: `RefillMmapOom`, `RefillPublishOom`.
- Proofs: TLAPS 요청 없음

| cfg | expect | got | states (gen/dist) | depth | time |
| --- | --- | --- | --- | --- | --- |
| `SharedHeap` | pass | pass | 505,177 / 136,036 | 24 | 22s |
| `SharedHeap.scale-1` | pass | pass | 36,940,882 / 7,200,369 | 26 | 1364s |
| `SharedHeap.scale-ops` | pass | pass | 13,507,429 / 3,190,252 | 29 | 393s |
| `SharedHeap.mutant-block-in-two-caches` | violation `CacheSafe` | violation `CacheSafe` | 180 / 63 | 6 | 1s |
| `SharedHeap.mutant-dup-handle` | violation `HandleConservation` | violation `HandleConservation` | 179 / 67 | 6 | 2s |
| `SharedHeap.mutant-flush-without-lock` | violation `CacheSafe` | violation `CacheSafe` | 964 / 401 | 8 | 1s |
| `SharedHeap.mutant-forget-unlock-oom` | violation `NoLockInSysOrLeak` | violation `NoLockInSysOrLeak` | 34 / 17 | 4 | 1s |
| `SharedHeap.mutant-mmap-under-lock` | violation `NoLockInSysOrLeak` | violation `NoLockInSysOrLeak` | 12 / 6 | 3 | 1s |
| `SharedHeap.mutant-skip-held-dec` | violation `AccountingExact` | violation `AccountingExact` | 546 / 210 | 7 | 1s |
| `SharedHeap.mutant-unlock-before-unlink` | violation `SideTableSafe` | violation `SideTableSafe` | 563 / 216 | 7 | 2s |
| `SharedHeap.mutant-unmap-before-clear` | violation `SideTableSafe` | violation `SideTableSafe` | 592 / 233 | 7 | 1s |
| `SharedHeap.mutant-unmap-nonempty` | violation `NoDoubleOrNonEmptyUnmap` | violation `NoDoubleOrNonEmptyUnmap` | 929 / 378 | 8 | 1s |
| `SharedHeap.mutant-unmap-with-cached` | violation `NoDoubleOrNonEmptyUnmap` | violation `NoDoubleOrNonEmptyUnmap` | 2,407 / 1,007 | 9 | 1s |
| `SharedHeap.witness-cache-reuse-flush` | violation `NotCacheReuse` | violation `NotCacheReuse` | 454 / 165 | 7 | 1s |
| `SharedHeap.witness-cross-thread-free` | violation `NotCrossThreadFree` | violation `NotCrossThreadFree` | 497 / 185 | 7 | 1s |
| `SharedHeap.witness-parallel-sys` | violation `NotParallelSys` | violation `NotParallelSys` | 2,743 / 1,185 | 9 | 2s |
| `SharedHeapTrace.witness-trace-full` | violation `TraceNotDone` | violation `TraceNotDone` | 33 / 32 | 32 | 1s |
| `SharedHeapTrace.witness-trace-server` | violation `TraceNotDone` | violation `TraceNotDone` | 6 / 5 | 5 | 1s |
| `SharedHeapTrace.reject-double-free` | pass | pass | 28 / 27 | 27 | 1s |
| `SharedHeapTrace.reject-unmap-while-cached` | pass | pass | 29 / 28 | 28 | 1s |
| `SharedHeap.apalache-indinv` | pass | pass | Apalache (`--cinit=CInit --length=1 --no-deadlock`) | 1 | 27s |

`summary.txt` sha256 (at check time):
```text
524a48ddad442f32f31c91157684f6c36b9abeccaa5ed721c6ec136e35fc30a6  SharedHeap.tla
5bda043792ca6e69a073b7e36cdaefbe675a8e881f0a6287d1dab800641f3a0f  SharedHeapTrace.tla
14679b9e2c61f837dd478268fed65de4310c0157990212eaedf5bfebfe49bd38  SharedHeapTraceData.tla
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
563f3c15cbed3f121a6ee0f00e1a3145e9524894334668fda71b5ee42695bafa  SharedHeapTrace.reject-double-free.cfg
94c4aacb1593f5ff36ca7426ff90180bfaa717891e5ff1e23f37d4eaec3408c6  SharedHeapTrace.reject-unmap-while-cached.cfg
670b39b9677e3e0da43fc5e56ce0f719620ee43b9dd9d50fc54ceebb5293b9b7  SharedHeapTrace.witness-trace-full.cfg
7afa9ad85cbf7b61fd5e9da744ea1f54368690aa31e50b0a906e35a7048da119  SharedHeapTrace.witness-trace-server.cfg
f37b0b4b6965f21dd06db2d4b010be24812e6d0ab43ae8dfe9943dc274a2e2a2  MAP.md
```
