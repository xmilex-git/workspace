# CBRD-29477: the count of a sort buffer follows its rows

A sort buffer stays one piece of address space. Its owner writes it from both ends, and the middle that nobody has written (the gap) is not counted. This model checks the shared counter that the limit check reads.

trace-exempt: one step is one access of a counter that other threads change at the same time. A record of each access would need an order that is itself such a race. The build checks C1 instead: optdebug asks the system (`mincore ()`) at each `workmem_buf_extend ()` and at `workmem_buf_free ()` whether the gap is untouched.

## Claim and sources

| Claim | Kind | Statement | Source |
|---|---|---|---|
| C1 | safety | The shared counter is never less than what the held buffers take of the system. | CBRD-29477 acceptance criteria; orchestrator 2026-12-28 ("counted is never below touched") |
| C2 | safety | After a normal end, an error and a refusal nothing of a buffer stays in the counter. | orchestrator 2026-12-28, points 4 and 6 |
| C3 | safety | No worker writes to a buffer that the leader has given back. | comment of `rtmem_workbuf_shrink_gap ()` |

Not promised: C1 does not hold for a buffer that is being given back. `workmem_buf_free ()` takes the bytes off the counter first and lets the memory go after it. develop has this order too. The model counts what is written. When the system gives a huge page for the first write, up to 2 MB less a step can be taken at each end before it is counted.

## Refinement map

`wm` is `src/base/work_memory.c`, `sort` is `src/storage/external_sort.c`.

| Model action / var | Code site | One step because |
|---|---|---|
| `Take` | wm `workmem_buf_alloc_with_gap ()` up to `gap_from`, `gap_to` | only the leader knows the buffer |
| `CountFirst` | wm the add in `workmem_area_add_used ()`, then `rtmem_must_refuse ()` | one atomic add. The refused buffer goes back through the same `workmem_buf_free ()` |
| `Start`, `Join` | sort `SORT_EXECUTE_PARALLEL`, `SORT_WAIT_PARALLEL`; the merge queue under `qctx->mtx` | the push of a task and the wait order the writes of `gap_from` and `gap_to` between threads |
| `WriteLow`, `WriteHigh` | sort `sort_inphase_sort ()`: `get_fn ()` into `item_ptr`; `*index_area`, the slots of the normalized key | one owner; the test against `max_item`, `min_index` stands before each record |
| `Shrink` | wm `workmem_buf_extend ()`: the two offsets, `rtmem_workbuf_shrink_gap ()` | one owner of the area at a time |
| `Shrink` to no gap | sort `sort_exphase_merge ()`, `sort_exphase_merge_elim_dup ()` | the same call with the full size |
| `Shrink` of the low end | sort `sort_put_result_from_tmpfile ()` | the same call with the pages that are read |
| `CountMore` | wm `workmem_area_add_used ()` in `workmem_buf_extend ()` | one atomic add |
| `Look` | `rtmem_must_refuse ()` | one look at the marks of the account; it may also let a statement go on over the limit |
| `EndWork` | the end of the input, or an error, in `sort_listfile_execute ()` | |
| `GiveBack` | wm `workmem_buf_free ()` from `sort_return_used_resources ()` | one atomic add; what follows works on memory of the leader only |

## Fault table

| Fault | Modeled / N/A | Reason |
|---|---|---|
| error, interrupt, KILL | modeled (`EndWork` at any fill) | all of them leave through `sort_return_used_resources ()` |
| the limit refuses a step, or a buffer | modeled (`Look`, `CountFirst`) | |
| the system has no memory for the address space | N/A | nothing is taken or counted; the caller tries the smallest buffer, as before |
| serial sort | modeled as one worker | the leader is the owner |
| parameter change during a sort | N/A | the size is read one time |
| batches of 4 KB in `workmem_area_set_used ()` | N/A | a step has at least 64 KB, so each one is written at once |
| crash, WAL, MVCC, HA, vacuum | N/A | numbers in the memory of one process |

## Mutants and witnesses

| cfg | Kills / reaches | What is wrong |
|---|---|---|
| `mutant-written-first` | C1 | a worker writes before the step is in the counter |
| `mutant-part-not-given-back` | C2 | the leader takes off only what it counted itself, not the part of the worker |
| `mutant-whole-size` | C2 | the whole size is taken off, as for a buffer without a gap |
| `mutant-no-join` | C3 | the leader gives back while workers run |
| `witness-refused-worker` | | all workers have ended and the server is over its limit |
| `witness-full-buffer` | | a buffer is full from both ends |
| `witness-refused-at-the-start` | | the limit refuses a buffer at the start |

One counterexample of the inductive check was an error of IndInv: it did not say that the leader counts one buffer before it takes the next.

## Result

`tla-check --final` on 2026-12-28: `RESULT: OK`, run dir `CBRD-29477-20261228-195049-3263728`. TLAPS was not asked for.
Spec sha256: `SortBuffer.tla` `36a411fc37413a8e439eff5e0ad471979df6c8e9e4816b1213d5ab4b7b036792`, `SortBufferInd.tla` `8b960e4e7081081af87cd0b6141e4690071feab68376a1afb360822c37ae57ca`.

- `SortBuffer` (3 buffers of 4 steps, limit 5): PASS, 4,980,621 states, 1,038,567 distinct, depth 36.
- `SortBuffer.scale-1` (3 buffers of 5 steps, limit 5): PASS, 70,554,244 states, 12,738,826 distinct, depth 39.
- `SortBufferInd.apalache-indinv` (3 buffers of any size from 3 steps, any limit): PASS. It includes C1, C2 and C3.
- 4 mutants: each found by its claim. 3 witnesses: each reached.
