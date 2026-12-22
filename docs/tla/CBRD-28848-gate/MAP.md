# GrowthGate: growth near the runtime memory limit

trace-exempt: no run of the server was recorded against this model. The counters have no event log; the same behaviour was measured on servers in a 2048 MB cgroup (PR 9330) and not replayed here.

## Claim and sources
| C1 | a statement that may fail never holds more than the limit alone | `rtmem_must_refuse ()` |
| C2 | no thread sleeps with a page another thread may wait for | `workmem_pay_growth_debt ()`, `pgbuf_has_only_own_new_pages ()` |
| C3 | a refused block does not stay counted; work that may not fail is never refused; a new statement owes no sleep | `rtmem_qctx_alloc ()`, `rtmem_heap_bind_account ()` |

## Refinement map
| Model | Code |
|---|---|
| `Take`, `Read`, `Decide` | the block is added to the stripe of the thread, the stripes are summed without a lock, then the block is kept or given back |
| `marked`, `markedAt`, `StopMarked` | the largest statements that Stage 2 marks, their size then, and the check that ends them |
| `debt`, `Sleep`, `Wake` | `growth_debt_msecs`, `workmem_pay_growth_debt ()` |
| `page` = "own" | a page of a temporary file that the thread allocated and holds since (`PGBUF_HOLDER.is_new_page`) |
| `page` = "shared" | every other page: of the database, or of a list that is read, which may be a cached result |
| `Exempt` | threads `rtmem_must_refuse ()` never refuses |

## Mutants and witnesses
| cfg | claim | what it shows |
|---|---|---|
| mutant-alone-passes | C1 | a statement over the limit alone that is not refused passes it (G1) |
| mutant-no-undo | C3 | a refused block that stays counted (G3) |
| mutant-sleep-with-page | C2 | sleeping where the memory is taken holds a page (G2) |
| mutant-debt-kept | C3 | a debt left to the next statement (G5) |
| witness-marked, witness-error, witness-sleep, witness-own-page | - | a statement is marked, one ends with an error, one sleeps, one sleeps with the page it writes |

## Result
- Date: 2026-12-23, `GrowthGate.tla` sha256 0bf27472183ce49a
- main PASS (2 threads, 156,318 distinct states), liveness PASS (447,794), scale-1 PASS (3 threads, limit 2, 58,317,027 distinct, 811 s), 4 of 4 mutants caught, 4 of 4 witnesses reached
- inductive invariant (Apalache, 3 threads, with and without an exempt one) PASS
- Not covered: the seconds slept (a debt is there or not), extents and grants, memory that is not counted (page buffer, stacks, malloc). With the limit at 3 the three-thread check did not end in 1800 s (78 million distinct states, no violation).
