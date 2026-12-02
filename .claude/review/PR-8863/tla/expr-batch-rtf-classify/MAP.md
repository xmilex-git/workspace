# PR #8863 Review — `ExprBatchRtfClassify` (`expr_batch` Blocked Bloom RTF Key Classification)

Review-phase TLA+ model of `expr_batch` Blocked Bloom RTF key classification and chunk evaluation at PR #8863 HEAD `5fa02e7204a29b7ec47898a691629aefa4b9df12` (`src/query/query_hash_join.c:949-1037`, `src/query/expr_batch.c:1204,2325-2557,5429-5475`).

trace-exempt: single-threaded compile/init decision table whose HEAD `5fa02e7204` failure (`ExprBatchRtfClassify.head-hole.cfg`) is directly reproduced on the CS optdebug `5fa02e7204` server binary (`probe_pr8863_v2.sql` Probes 1a/1b/1c: 0 rows vs 100/500 rows on develop `753d46afbf`).

## Claim and sources

| # | Claim | Source |
|---|---|---|
| C1 | No matching probe row is ever dropped by the `expr_batch` Blocked Bloom runtime filter (`NoFalseDrop`, `SafeInstall`): every key classified as `EB_RTF_KEY_OUTER_VAL` must belong to an outer stage, never to the target stage's undecoded `val_list`. | CBRD-28345 C3; PR #8863 Blocking Finding #1 |
| C2 | Every RTF key classification and evaluation finishes (`AlwaysFinishes`). | Query termination |

## Refinement map (model -> code)

| Model | Code (`5fa02e7204`) | One step because |
|---|---|---|
| `AttachRtf` | `hjoin_find_rtf_target_stage` (`src/query/query_hash_join.c:949-1037`) | attaches `HJOIN_RTF_ENTRY` to driving stage `target` |
| `ClassifyKey` | `eb_build_slot_map` (`src/query/expr_batch.c:1204`) + `eb_build_rtf_leaf` loop (`src/query/expr_batch.c:2349-2547`) | classifies each probe key against `b->slots` |
| `InstallDecision` | `eb_build_rtf_leaf` (`src/query/expr_batch.c:2548`) | installs into batch plan iff `ok && local_keys > 0`, else row fallback |
| `EvalMatchingRow` | `eb_rtf_kid` (`src/query/expr_batch.c:5429-5475`) vs `hjoin_rtf_list_pass_row` | hashes outer keys once before decoding chunk rows |

## Confirmed Hole on HEAD `5fa02e7204`

- `ExprBatchRtfClassify.head-hole.cfg` (`FixCheckOwner = FALSE`, `\* expect: pass` per `cubrid-tla` P9): **FAILS** `SafeInstall` / `NoFalseDrop` on a 2-key composite join where key 1 is a local `TYPE_ATTR_ID` (`attr_id`) and key 2 is a local non-`TYPE_ATTR_ID` (`non_attr`: `TYPE_OID`, `TYPE_SHARED_ATTR_ID`, `TYPE_CLASS_ATTR_ID`, `TYPE_CLASSOID`). `eb_build_rtf_leaf` misclassifies key 2 as `EB_RTF_KEY_OUTER_VAL`, installs the batch RTF (`local_keys = 1`), and `eb_rtf_kid` hashes undecoded `target->val_list` (NULL/stale) -> drops all matching rows.

## Mutants

| cfg | Change | Expected | Kills |
|---|---|---|---|
| `ExprBatchRtfClassify.mutant-ignore-owner` | `ClassifyKey` skips `keyOwner[k] = "outer"` check (replicates HEAD `5fa02e7204` bug) | violation `NoFalseDrop` | C1 |
| `ExprBatchRtfClassify.mutant-stall-eval` | `EvalMatchingRow` stalls in `"Eval"` | `liveness` (`AlwaysFinishes`) | C2 |

## Witnesses

| cfg | Reached state |
|---|---|
| `ExprBatchRtfClassify.witness-outer-composite-batched` | Under `FixCheckOwner = TRUE`, a legitimate outer-stage + local-slot composite key still installs on the `"batch"` path with `~falseDrop` |
| `ExprBatchRtfClassify.witness-local-non-attr-fallback` | Under `FixCheckOwner = TRUE`, a local `TYPE_ATTR_ID` + local `non_attr` composite key cleanly falls back to `"row"` with `~falseDrop` |

## Dead expressions (pass cfgs)

| Line | Why never evaluated |
|---|---|
| `ExprBatchRtfClassify.tla:139` | `EvalMatchingRow` `falseDrop' = TRUE` branch is unreachable under `FixCheckOwner = TRUE` (proves `NoFalseDrop`; exercised by `head-hole` and `mutant-ignore-owner`) |
| `ExprBatchRtfClassify.tla:141` | mutant-only: `Mutant = "stall_eval"` branch |
