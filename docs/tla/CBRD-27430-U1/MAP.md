# CBRD-27430 U1 — flashback session ownership and the tde key file inside the server

Map ticket [U1 — 서버 작업형 유틸리티 이전](https://github.com/xmilex-git/workspace/issues/667). The thin command tools
of U1 run their utilities on the tool's session thread in the server. Two of them touch state several threads
share: `flashback` (the server's one flashback session, owned by a connection) and `tde` (the key file, which a
backup in the same process reads). Engine: fork `cas-fold-v2`, the U1 commit (sha in `## Result`).

Two modules: `FoldOwner` (who owns the flashback session) and `TdeKeys` (the key file).

## Claim and sources

| Claim | Property | Kind | Sentence | Source |
|---|---|---|---|---|
| C1 | `OneSession` | safety | Two live connections never both have a flashback session: the second one's GET_SUMMARY is refused as a duplicated request. | `flashback.c` `flashback_initialize` comment ("ER_FLASHBACK_DUPLICATED_REQUEST if a live connection still holds a session"); utility message `FLASHBACK_MSG_DUPLICATED_REQUEST`; ADR 0083 decision 8 (same output as before the move) |
| C2 | `NoOrphanOwner` | safety | A session is never left owned by nobody alive: an owner without a socket is the session of a tool that has not ended, so a tool that quit, died or failed leaves the next flashback free to start. | `flashback.c` `flashback_initialize` comment ("A session whose connection is gone is taken over"); ADR 0083 decision 8 ("도구가 죽으면 서버는 그 작업을 중단") |
| C3 | `HolderOwns` | safety | The connection that was given the summary owns the session until it finishes, so its GET_LOGINFO is served. | `network_interface_sr.cpp` `xflashback_get_loginfo` comment ("Only the connection that opened the session with GET_SUMMARY may read log info under it") |
| K1 | `NoLostKey` | safety | Every key a tde utility generated is in a slot of its own. | manual, `cubrid tde -n` ("generate a new key in the key file"); `util_cs.c` `tde ()` comment on the file lock ("exclusiveness") |
| K2 | `BackupReadsOpen` | safety | A tde utility never closes the descriptor a running backup reads the key file through. | `log_page_buffer.c` `logpb_backup` ("tde key file has to be mounted to access exclusively with TDE Utility"); `file_io.c` `fileio_mount` returns the cached descriptor of a mounted label |

Not claimed: that a tde utility and a backup exclude each other. On the build before the move `cubrid tde -n` three
seconds into a running `backupdb` succeeded (probe 2026-12-07, pre-move optdebug install), so the file lock does
not give that today; the move neither adds nor removes it. K2 is what the move must not break.

## Refinement map — FoldOwner

Shared state: `flashback_Owner` (`fd`, `client_id`, `busy`) and the session state (`flashback_Range_*`,
`flashback_Issued_*`, `flashback_Min_log_pageid`), all read and written under `flashback_Owner.lock`
(`pthread_mutex`). A connection entry's `fd` and `status` change together under the entry's `rmutex`
(`css_shutdown_conn`).

| Model | Code | One step because |
|---|---|---|
| `ownerFd`, `ownerId`, `busy` | `flashback.c` `flashback_Owner` | written only under `owner->lock` |
| `range` (ghost) | `flashback_Range_*`, `flashback_Issued_*`, `flashback_Min_log_pageid` | written only under `owner->lock` by the owner |
| `st[c]`, `FdOf(c)` | `CSS_CONN_ENTRY.status`, `.fd`; a session's entry is `css_make_conn (INVALID_SOCKET)` in `driver_session.cpp` | `css_shutdown_conn` changes both under `rmutex`; the claim reads both under `rmutex` |
| `IsOwner` | `log_manager.c` `log_extract_owner_is_owner_locked` | called under `owner->lock` |
| `Alive` | `log_manager.c` `log_extract_owner_is_alive` | called under `owner->lock`; the socket lookup takes the entry's `rmutex` |
| `SumClaim`, `SumClaimLate`, `SumClaimClosed` | `log_manager.c` `log_extract_owner_claim` from `flashback_initialize` | one `owner->lock` section, with the entry's `rmutex` inside it for `fd` and `status` |
| `SumReceive` | the request is read off the socket before its handler runs (`net_server_request`); a session reads its request on its own thread, so it has no such window | no shared state; it only opens the window in which `SockClose` can come first |
| `SumClear` | `flashback.c` `flashback_initialize`, second lock section (`flashback_clear_session_locked`) | one `owner->lock` section |
| `SumRange` | `flashback_set_session_range`, `flashback_set_min_log_pageid_to_keep` in `xflashback_get_summary` | each one `owner->lock` section guarded by `IsOwner`; both write only what `range` stands for, so they are one model step |
| `SumFail` | `xflashback_get_summary`, `error:` (`flashback_reset_if_owner`) | one `owner->lock` section |
| `SumEnd` | `flashback_end_request` in `xflashback_get_summary`; then the reply (`flashback_send_reply`, or the tool's reply frame) | one `owner->lock` section |
| `LogBegin` | `log_extract_owner_begin_request` in `xflashback_get_loginfo` | one `owner->lock` section |
| `LogMore` | `flashback_set_issued_lsa`, `flashback_end_request` in `xflashback_get_loginfo` | `owner->lock` sections guarded by `IsOwner`; `busy` stays set between them, so no other request of the session interleaves |
| `LogFinish` | `xflashback_get_loginfo`: `flashback_reset_if_owner` when the generation finished, and at `error:` | one `owner->lock` section |
| `SockOpen`, `SockClose` | `css_make_conn`, `css_shutdown_conn` | `rmutex` |
| `SessOpen` | `driver_session.cpp`: `css_make_conn (INVALID_SOCKET)` | the entry is not visible to others before |
| `SessEndReset` | `driver_session.cpp` teardown → `util_server_session_end` → `util_cs.c` `util_sv_flashback_forget` → `flashback_reset_if_owner` | one `owner->lock` section, on the session's own thread, between its requests |
| `SessEndFree` | `driver_session.cpp` teardown: `css_prepare_shutdown_conn`, `css_free_conn` | after the reset, on the same thread |

Callers of the entry points (code-index `callers`): `flashback_initialize` ← `xflashback_get_summary`;
`flashback_begin_request` ← `xflashback_get_loginfo`; `flashback_reset_if_owner` ← both x-functions, both
senders (the reply did not reach a socket client: `SumFail`/`LogFinish` shape, after `SumEnd`; see the fault
table), `util_sv_flashback_forget`; `xflashback_get_summary` ← `sflashback_get_summary` (socket client),
`flashback_get_and_show_summary` (a tool's session); `xflashback_get_loginfo` ← `sflashback_get_loginfo`,
`flashback_get_loginfo`. `log_extract_owner_*` are also CDC's (`cdc_Session_owner`), whose owners are always
socket clients: the model's `SockA`/`SockB` behavior is theirs too, with `takeover` not modeled (flashback
never takes over a live owner; CDC's takeover path is not changed by this commit).

## Refinement map — TdeKeys

| Model | Code | One step because |
|---|---|---|
| `lock` | `util_cs.c` `util_Sv_tde_mutex` | a pthread mutex |
| `TryLock` | `util_sv_tde`: `pthread_mutex_trylock`; refusal is `ER_IO_MOUNT_LOCKED` | one atomic try |
| `Open` | `util_sv_tde`: `fileio_open (mk_path, O_RDWR, 0)` | under the mutex; mutant `volume_cache` is `fileio_mount`, which returns a mounted label's cached descriptor (`file_io.c` `fileio_find_volume_descriptor_with_label`) |
| `Pick` | `tde.c` `tde_add_mk`: the read loop to the first free item, `*mk_index` | under the mutex; a file read |
| `Write` | `tde_add_mk`: `write`, `fsync` | under the mutex; a file write, separate from the read |
| `Close` | `util_sv_tde`: `fileio_close`, `pthread_mutex_unlock` | the unlock ends the section; the close before it touches only the session's descriptor |
| `keys` | the items of the key file with a creation time | written under the mutex |
| `BackupMount`, `BackupRead`, `BackupDismount` | `log_page_buffer.c` `logpb_backup`: `fileio_mount (… LOG_DBTDE_KEYS_VOLID …)`, the copy of the key file as a volume, `fileio_dismount` | the backup's own thread; `bfd` is the cached descriptor |

The other tde operations (show, change, delete) hold the same mutex from `TryLock` to `Close` and write no slot
a generate could pick at the same time; they are `TryLock`–`Open`–`Close` without `Pick`/`Write` and are not
modeled separately. `tde_change_mk_on_server` (`xtde_change_mk_without_flock`) opens its own read-only
descriptor, as it did for the tool.

## Fault table

| Fault | FoldOwner | TdeKeys |
|---|---|---|
| error return | `SumFail` (every error of `xflashback_get_summary` after the claim), `LogFinish` (every error of `xflashback_get_loginfo` after `LogBegin`); a refused claim or begin leaves the session (`SumClaim`/`LogBegin` else-branches) | an error of `tde_add_mk` before the write leaves `keys` unchanged and goes to `Close` (the `end:` label): `Pick` without `Write` is the same as a refused utility for the claims; not modeled as its own action |
| interrupt / query cancel | the tool's SIGINT or hang-up interrupts the request, which returns through the error rows above; a tool that dies between requests is `SessEndReset` | no loop under the mutex checks an interrupt |
| crash / kill -9 | the tool: `SessEndReset` (the session's thread always runs its teardown); the server: all state is memory, gone with the process | the server between `Pick` and `Write`: nothing written; between `write` and `fsync`: a key that may be lost, as in the tool |
| connection closes under a request | `SockClose` at any step of a socket client's request, `SumClaimClosed` | not applicable: a tool's session has no socket entry |
| reply does not reach the client | socket client: the sender calls `flashback_reset_if_owner` after the request ended; that is `SumFail` taken from `sum_end`, and `LogFinish` | not applicable |
| lock timeout, deadlock victim, conditional latch, OOM, spurious wakeup, concurrent DML, vacuum, checkpoint, HA apply, nested statement | not applicable: the mapped code takes one mutex, waits on no condition and fixes no page; OOM of the reply area is an error return | not applicable for the same reason; the trylock never waits |

Environment: no fairness is assumed; all claims are safety.

## Mutants

| cfg | Removes | Rejected by |
|---|---|---|
| `FoldOwner.mutant-no-reset-at-session-end` | `util_sv_flashback_forget`'s `flashback_reset_if_owner` | C2 `NoOrphanOwner` |
| `FoldOwner.mutant-no-closed-check-at-claim` | the `status != CONN_OPEN` clear in `log_extract_owner_claim` | C2 `NoOrphanOwner` |
| `FoldOwner.mutant-old-is-owner` | `client_id != -1` as the has-a-session test (the old `fd != INVALID_SOCKET`) | C3 `HolderOwns` |
| `FoldOwner.mutant-old-is-alive` | the socketless branch of `log_extract_owner_is_alive` | C1 `OneSession` |
| `TdeKeys.mutant-no-mutex` | `util_Sv_tde_mutex` | K1 `NoLostKey` |
| `TdeKeys.mutant-volume-cache` | the session's own `fileio_open` (uses `fileio_mount`) | K2 `BackupReadsOpen` |

## Witnesses

`FoldOwner.witness-sess-done` (a tool's session reads its log infos to the end), `-refused` (a second request
is refused while a tool's session owns), `-recovered` (after a socket client died, another connection holds a
session). `TdeKeys.witness-refused`, `-all-done`, `-during-backup` (a key is written while a backup has the
file mounted).

## Dead expressions

| Expression | Why TLC never evaluates it |
|---|---|
| FoldOwner.tla:93 | the branch of `mutant-no-reset-at-session-end` only |
| FoldOwner.tla:123 | the branch of `mutant-no-closed-check-at-claim` only |
| TdeKeys.tla:53 | `no_mutex` branch of `TryLock`: `mutant-no-mutex` only |

## Path tests

> Note (2026-12-20): `unit_tests/tla_paths/` and its TLA-only engine hooks were removed from engine PR #7837 (`aa763905c4`); kept here as historical verification record.

`unit_tests/tla_paths/test_u1_paths.cpp` of the engine fork drives the code along the paths of this directory
(cubrid-unit-test `TLA-PATHS.md`); the path files are `unit_tests/tla_paths/CBRD-27430-U1/*.path`, the mutant patches
`mutants/<Mutant>.patch`. The server is booted in-process on a database of the test's own (`u1pathsdb`); every
connection, tde session and the backup is an actor thread with a thread entry of the server.

| Step | In the path test |
|---|---|
| `SumClaim`, `SumClaimLate`, `SumClaimClosed` | engine: `flashback_initialize ()`, parked at `flashback.claimed` (`flashback.c`, between the claim and the clear); a refused claim returns `ER_FLASHBACK_DUPLICATED_REQUEST` |
| `SumClear` | engine: the rest of `flashback_initialize ()` |
| `SumRange` | engine: `flashback_set_session_range ()`, `flashback_set_min_log_pageid_to_keep ()` (the range's page names the connection) |
| `SumEnd`, `LogMore` | engine: `flashback_end_request ()` (`LogMore` after `flashback_set_issued_lsa ()`) |
| `SumFail`, `LogFinish` | engine: `flashback_reset_if_owner ()` |
| `LogBegin` | engine: `flashback_begin_request ()` |
| `SessOpen` | engine: `css_make_conn (INVALID_SOCKET)`, and what a summary request keeps (`bridge_util_sv_flashback_keep`) |
| `SessEndReset` | engine: `util_server_session_end ()` |
| `SessEndFree` | engine: `css_prepare_shutdown_conn ()`, `css_free_conn ()` |
| `SockOpen`, `SockClose` | engine: `css_make_conn ()` of a socket put on the set's fd number; `css_shutdown_conn ()` by the test's own thread |
| `SumReceive` | mark of the test: the request read off the socket |
| `TryLock`, `Open`, `Pick`, `Write`, `Close` | engine: `util_server_request ("tde", generate)` on the session's actor, parked at `tde.locked`, `tde.opened` (`util_sv_tde`), `tde.picked` (`tde_add_mk`), `tde.written` |
| `BackupMount`, `BackupRead`, `BackupDismount` | engine: `fileio_mount ()` of the key file as `logpb_backup` mounts it, a read through its descriptor, `fileio_dismount ()` |

Compared after every step: the owner's fd, client id and busy flag and whose range the session state holds
(`bridge_flashback_owner_state`), each entry's status; the key file's slots that hold a key (slot = item index, plus
one when the path starts with slot 1 taken by the database's own key), who holds the tde mutex
(`bridge_util_sv_tde_held`), the backup's descriptor and whether a read through it failed. `pc`, `holds`, `done`,
`pick`, `shared`, `lost` and the trace's `i` are not compared.

Items: one per witness cfg (6), mutant cfg (6) and recorded-run witness (6), each with its memory-check twin. The two
reject cfgs flip an outcome of a recorded run (`reject-second-claim-granted`, `reject-second-lock-granted`);
`tools/tla/tla2path --reject` writes a path only for a run with one event dropped, so they have no item (the outcome
they flip is what `witness-refused` of each module follows). `tools/tla/mutant-paths` RESULT: OK, 6 of 6.

## Bounds

FoldOwner: `SockA = {a1, a2}` (one socket number, reused), `SockB = {b1}`, `Sess = {s1, s2}`; scale: `Sess`
with a third session. TdeKeys: 2 tde sessions, 3 slots, one backup; scale: 3 sessions, 4 slots. IndInv is
inductive by Apalache at the main bounds' sets.

## Trace validation

Instrumented build: scratch worktree of `cas-fold-v2` `218feba273` plus 84 added lines (`TLATRACE` events into
`$CUBRID_TLA_TRACE_FILE`; the diff against the commit only adds lines), optdebug, its own prefix. Runs recorded on
2026-12-07 on a server with `supplemental_log=1`; `traces/*.log` are the events with the connections named as the
model names them (a tool's session `s<n>`, a socket client `a<n>`, by client id; a tde session `t<n>` per `TryLock`).

| cfg | Run | Verdict |
|---|---|---|
| `FoldOwnerTrace.witness-trace-sess` | a tool reads its summary and waits at the prompt, a second tool is refused, the first reads its log info to the end | accepted (9 events) |
| `FoldOwnerTrace.witness-trace-killed` | a tool is killed (`kill -9`) at its prompt; the next tool gets the session | accepted (10 events) |
| `FoldOwnerTrace.witness-trace-sock` | a socket client (the utility of the build before the move) is killed at its prompt, a tool's session claims and finishes; a socket client to the end with a tool refused meanwhile | accepted (19 events) |
| `FoldOwnerTrace.witness-trace-err` | a summary that fails after the claim (`-s` in 2020), a prompt that times out, a tool to the end | accepted (16 events) |
| `FoldOwnerTrace.reject-second-claim-granted` | the first run with the refused claim's outcome flipped to granted | refused |
| `TdeKeysTrace.witness-trace-six` | six `tde -n` at once: 2 generated (slots 2, 3), 4 refused | accepted (14 events) |
| `TdeKeysTrace.witness-trace-backup` | two `tde -n` between a backup's mount and dismount of the key file | accepted (13 events) |
| `TdeKeysTrace.reject-second-lock-granted` | the six-at-once run with the first refused `TryLock` flipped to granted | refused |

Actions no run reached: `SumClaimLate` with a closed connection and `SumClaimClosed` (a socket client's
connection closing between the receipt of its request and the claim: a window of a few instructions, not
injected), `LogMore` (a transaction whose log infos need more than one GET_LOGINFO request; the recorded
transactions fit in one), and the socket senders' reset after a reply that did not reach the client.

## Result

Engine: fork `cas-fold-v2` `218feba273`. `tools/tla/tla-check docs/tla/CBRD-27430-U1` on 2026-12-07: `RESULT: OK`,
26 cfgs passed (run dir `.git_ignored_dir/scratch/tla/CBRD-27430-U1-20261207-105337-1404840`; MAP.md's trace
line count and this section were edited after it, no module or cfg).

- FoldOwner: 3,122,261 distinct states, depth 61; scale (three tool sessions) 25,050,881 distinct states, depth 70;
  4 mutants rejected, 3 witnesses reached, IndInv inductive by Apalache.
- TdeKeys: 124 distinct states, depth 14; scale 604; 2 mutants rejected, 3 witnesses reached, IndInv inductive
  by Apalache.
- Trace validation: 6 recorded runs accepted, 2 corrupted runs refused.
- No hole found. TLAPS: not requested.
