# CBRD-27430 qr-shared — process-global `qr_shared_head` list (`query_replace.c`)

Models commit `82aaed7353` (`src/broker/query_replace.c`) and the `NewestGenNotStale` fix added after model checking found that a delayed older-generation `qr_shared_acquire` could mark a newer `shm_ctime` entry stale.

## Claim and sources

| Claim | Property | Kind | Sentence | Source |
|---|---|---|---|---|
| C1 | `NoUAF` | safety | A session never holds or accesses a freed `QR_SHARED_STATE` entry. | `82aaed7353` `qr_shared_acquire` / `qr_shared_release` |
| C2 | `RefcntAndNoLeak` | safety | `refcnt` equals the exact holder count, and no allocated stale entry remains live with `refcnt = 0`. | `82aaed7353` `qr_shared_unlink_free_locked` |
| C3 | `NewestGenNotStale` | safety | A delayed older-generation acquire never marks a newer-generation entry stale, and at most one non-stale entry exists per broker key. | Found by this model in `82aaed7353` `qr_shared_acquire` |
| C4 | `NoLostStrike` | safety | Concurrent `fail_streak` increments serialize under `qr_shared_lock` so no strike is overwritten. | `82aaed7353` `qr_record_exec` |
| C5 | `SharedDisableVisible` | safety | While broker generation and `admin_seq` are unchanged, a session attached to that generation observes a failure disable set by another session. | `82aaed7353` (`cbrd_26896`) |

## Refinement map

| Model step | Code site (`src/broker/query_replace.c`) | One step because |
|---|---|---|
| `Observe(s)` | `shmget` / `shmctl (mid, IPC_STAT, &ds)` in `qr_init_key` | snapshot read before `qr_shared_lock` |
| `Acquire(s)` | `qr_shared_acquire` | under `qr_shared_lock` |
| `AcquireOOM(s)` | `calloc` failure path in `qr_shared_acquire` | under `qr_shared_lock`, returns `NULL` |
| `RecordStrikeAtomic(s)` | `qr_record_exec` (`QR_ERR_AMBIGUOUS`) | under `qr_shared_lock` |
| `SetDisabled(s)` | `qr_set_disabled` | under `qr_shared_lock` |
| `IsDisabled(s)` | `qr_is_disabled` | under `qr_shared_lock` |
| `Release(s)` | `qr_shared_release` | under `qr_shared_lock` |

## Mutants

| cfg | Variant | Violates | Claim |
|---|---|---|---|
| `QrShared.mutant-free-while-in-use` | frees stale entry even while `refcnt > 0` | `NoUAF` | C1 |
| `QrShared.mutant-no-stale-free` | omits `unlink_free` on last release of stale entry | `RefcntAndNoLeak` | C2 |
| `QrShared.mutant-evict-newer-gen` | pre-fix `82aaed7353`: marks newer `shm_ctime` entry stale | `NewestGenNotStale` | C3 |
| `QrShared.mutant-no-lock` | updates `fail_streak` without holding `qr_shared_lock` | `NoLostStrike` | C4 |
| `QrShared.mutant-per-session-state` | allocates a private entry per session | `SharedDisableVisible` | C5 |

## Witnesses

- `QrShared.witness-shared-demote`: two sessions reach shared demotion (`seenDisabled`).
- `QrShared.witness-older-gen-stale`: delayed older-generation acquire inserts its own stale entry without evicting the newer entry.
- `QrShared.witness-admin-reenable`: `qr_is_disabled` sees increased `admin_seq` and clears shared disable and streak.

## Result

2026-12-19, `tools/tla/tla-check --final docs/tla/CBRD-27430-qr-shared`: **`RESULT: OK`**, 13 cfgs PASS, run dir
`.git_ignored_dir/scratch/tla/CBRD-27430-qr-shared-20261219-184236-1913505` (`QrShared.*` cached from `CBRD-27430-qr-shared-20261219-184150-1911441`).

- `QrShared.cfg`: 18751/5687 states, depth 17 (2 s). `QrShared.scale-3.cfg`: 1860093/416353 states, depth 24 (21 s).
- `QrShared.apalache-indinv`: PASS (11 s). TLAPS 요청 없음.
- 5 mutants rejected by TLC and 5/5 killed by `tools/tla/mutant-paths` (`evict_newer_gen`, `free_while_in_use`, `no_lock`, `no_stale_free`, `per_session_state`; `RESULT: OK`).
- 3 witnesses reached (`witness-shared-demote`, `witness-older-gen-stale`, `witness-admin-reenable`).
- Trace validation: `QrSharedTraceData.tla` recorded from `query_replace.c` via `test_qr_shared_paths --record`; `witness-trace-shared-strike` (10/10) accepted, `reject-dropped-release` (8/8) refused.
- Defect found and fixed in `82aaed7353`: delayed older-generation `qr_shared_acquire` marked newer `shm_ctime` entry stale (`NewestGenNotStale`). Fixed via `has_newer` in `src/broker/query_replace.c`.
> Note (2026-12-20): `unit_tests/tla_paths/` and its TLA-only engine hooks were removed from engine PR #7837 (`aa763905c4`); kept here as historical verification record.
- Unit path tests: `tla_QrShared*` 16/16 PASS (`+ _mc`).
- Spec sha256: `QrShared.tla` `43181b4e0368...`, `QrSharedTrace.tla` `18f1e6313267...`, `QrSharedTraceData.tla` `2af4893f010e...`.
