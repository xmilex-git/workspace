# CBRD-27430 detach-2pc — SQL 2PC prepared transactions at detach and retire (`driver_session.cpp`)

Sibling spec to `docs/tla/CBRD-27430-B1b/AutoSession.tla` covering commit `ee4233d021` (`cbrd_28900`), isolated in its own directory so `CBRD-27430-B1b`'s 88 cached `AutoSession*` runs stay valid.

trace-exempt: single-session detach/retire predicate (`is_tran_2pc_prepared ()`, no cross-thread interleaving); proved by `test_detach_2pc_paths` and `mutant-paths`.

## Claim and sources

| Claim | Property | Kind | Sentence | Source |
|---|---|---|---|---|
| C12 | `PreparedNeverDetached` | safety | A session holding an XA or SQL 2PC prepared transaction (`TRAN_UNACTIVE_2PC_PREPARE`) is never marked idle or yielded for detach, reclaim, or reset. | `ee4233d021` `driver_session.cpp` `connection_is_detachable` |
| C13 | `PreparedNeverRolledBack` | safety | On client disconnect/retire without yield, a session holding an XA or SQL 2PC prepared transaction is never rolled back by `ux_end_tran (CCI_TRAN_ROLLBACK)`. | `ee4233d021` `driver_session.cpp` `retire_should_rollback` |

## Refinement map

| Model step | Code site (`src/connection/driver_session.cpp`) | One step because |
|---|---|---|
| `FinishReq(s, k)` | request leaves transaction plain, XA-prepared, or SQL 2PC-prepared (`TRAN_UNACTIVE_2PC_PREPARE`) | single session thread |
| `CheckDetach(s)` | `connection_is_detachable ()` checking `!is_tran_2pc_prepared ()` | single session thread |
| `Yield(s)` | broker seat refusal or reset yields an idle binding | only enabled when `st[s] = "idle"` |
| `ClientClose(s)` | driver disconnects, jumping to `retire:` | single session thread |
| `Retire(s)` | `retire_should_rollback (yielded)` (`!yielded && !is_tran_2pc_prepared ()`) | single session thread |

## Mutants

| cfg | Variant | Violates | Claim |
|---|---|---|---|
| `Detach2PC.mutant-ignore-2pc-detach` | pre-fix `ee4233d021`: `connection_is_detachable` checks only `is_xa_prepared ()` | `PreparedNeverDetached` | C12 |
| `Detach2PC.mutant-ignore-2pc-retire` | pre-fix `ee4233d021`: `retire_should_rollback` checks only `is_xa_prepared ()` | `PreparedNeverRolledBack` | C13 |

## Witnesses

- `Detach2PC.witness-2pc-close-preserved`: SQL 2PC prepared transaction survives client disconnect without rollback.
- `Detach2PC.witness-xa-close-preserved`: XA prepared transaction survives client disconnect without rollback.

## Result

2026-12-19, `tools/tla/tla-check --final docs/tla/CBRD-27430-detach-2pc`: **`RESULT: OK`**, 7 cfgs PASS, run dir
`.git_ignored_dir/scratch/tla/CBRD-27430-detach-2pc-20261219-182627-1899757`.

- `Detach2PC.cfg`: 437/225 states, depth 9. `Detach2PC.scale-3.cfg`: 9515/3375 states, depth 13.
- `Detach2PC.apalache-indinv`: PASS (5 s). TLAPS 요청 없음.
- 2 mutants rejected by TLC and 2/2 killed by `tools/tla/mutant-paths` (`ignore_2pc_detach`, `ignore_2pc_retire`; `RESULT: OK`).
- 2 witnesses reached (`witness-2pc-close-preserved`, `witness-xa-close-preserved`).
- `trace-exempt`: single-session predicate (`is_tran_2pc_prepared ()`).
> Note (2026-12-20): `unit_tests/tla_paths/` and its TLA-only engine hooks were removed from engine PR #7837 (`aa763905c4`); kept here as historical verification record.
- Unit path tests: `tla_Detach2PC*` 8/8 PASS (`+ _mc`).
- Spec sha256: `Detach2PC.tla` `7f1ce8d4e570...`.
