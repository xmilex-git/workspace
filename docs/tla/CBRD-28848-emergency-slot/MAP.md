# EmergencySlot: who has the emergency slot of shared_memory_limit

trace-exempt: the slot is one pointer that changes by one atomic exchange, and the server has no event log of it. The checks on the servers (PR 9605, thread 5122675144) see the same properties.

## Claim and sources
| ID | Claim (`E<n>` in the model is `C<n>` here) | Source |
|---|---|---|
| C1 | at a full limit neither a DBA login nor the DBA that connected last is refused because another connection has the slot | `css_try_claim_emergency_dba_slot ()` |
| C2 | only a DBA connection that is open has the slot; a CDC client never | `css_try_claim_emergency_dba_for_caller ()`, `css_free_conn ()` |
| C3 | the slot goes back when there is room | `css_release_emergency_dba_slot_if_room ()` |

## Refinement map
| Model | Code |
|---|---|
| `slot` | `g_css_emergency_dba_conn` |
| `Register` | `net_server_request ()`: `shmem_admit_request_limited ()` of `NET_SERVER_BO_REGISTER_CLIENT` |
| `Check` | `boot_check_client_admission ()` |
| `Refused` | `shmem_reclaim_and_charge ()`, `css_take_emergency_dba_bytes ()` |
| `newer` | `css_connected_after ()` |
| `Look`, `TakeBack` | the load and the exchange in `css_release_emergency_dba_slot_if_room ()` |
| `Close` | `css_free_conn ()`, after the last request of the connection |

Not in the model: an admin client type whose password is not proven yet (it takes the slot, and gives it back in `Check` when it is refused), and the bytes that the holder takes.

## Mutants and witnesses
| cfg | Claim | What it shows |
|---|---|---|
| mutant-no-takeover | C1 | the code before: the first one keeps the slot, the next DBA is refused |
| mutant-login-only | C1 | a takeover at the login alone: the login passes, the first lock of the new DBA is refused |
| mutant-cdc-claims | C2 | the code before: a connection that never logs in has the slot |
| mutant-no-take-back | C3 | a DBA that stays connected keeps the slot with room |
| mutant-no-release | C2 | an ended connection that keeps the slot |
| witness-takeover | - | a login gets the slot while another DBA is logged in |
| witness-late-take-back | - | the daemon takes the slot from a login that came after its look; the login goes on, as `Check` needs no slot |

## Result
2027-01-02, `tla-check --final --scale-seconds 40`, for engine commit fb50e482d7: RESULT OK.
- Main and liveness: pass, 1682 distinct states. Apalache: the invariant is inductive.
- The five mutants fail at the named claim. The two witnesses are reached.
- Scale: 11122 random traces of 100 steps, no violation. This is a simulation, not the full state space.
