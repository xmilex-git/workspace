# ADR 0077: A list scan latches READ unless it updates tuples in place

Date: 2026-12-03
Status: Accepted

CBRD-28243: the workers of a parallel list scan read the list they scan again for every outer row (the inner list scan of a join, a hash list scan's probe, a subquery, an overflow tuple's continuation pages). The list scan's latch mode was WRITE unless the opener set `is_read_only`, and three kinds of read did not carry the flag, so two workers that each hold an outer page READ wait for each other's page until the latch timeout (300 s, -72). The decision: a list scan asks for READ on tuple pages and on continuation pages by default, and only a scan that overwrites tuples in place states WRITE. The claim it settles is C1 of `docs/tla/CBRD-28243/` ("a thread that only reads a list file never waits for a page latch of that list because of another reader"), verified by `tools/tla/tla-check docs/tla/CBRD-28243` -> `RESULT: OK` (run `CBRD-28243-20261203-170829-1980178`).

## Considered options

- **Keep the flag over `scan_reset_scan_block` only**: rejected. A subquery's list scan in a worker is opened WRITE from the start: `mutant-subq-w-deadlock`, and on develop `9f39f237da` the statement `select count(*), sum((select /*+ NO_PARALLEL_SCAN */ c2.v from c c2 where c2.i = c1.v + 1)) from c c1` over a CTE `c` ends with -72 after 313 s.
- **Pass read-only at every call site a worker reads a list from**: rejected. The defect is a call site that did not pass the flag again; each site missed later is the same defect.
- **"No deadlock" instead of "no wait"** (continuation pages stay WRITE): rejected. `opt-ovf-w` shows no deadlock, but workers wait for each other, which serializes the scan, and every path that waits needs its own argument that it cannot wait forever.

## Consequences

- The latch mode of serial list scans changes too (WRITE to READ). The scans that overwrite tuples through the scan's page (`renumber_instnum_lists`, `qexec_recalc_tuples_parent_pos_in_list`, both through `qfile_set_tuple_column_value`) state WRITE; the census of such scans is a precondition of the implementation. The census by those two functions missed the hash join split, which writes the hash key into the tuple with `OR_PUT_INT` (`hjoin_update_tuple_hash_key`, found in review of PR #8912): its serial scan states WRITE and its `sector_page_iterator` asks for WRITE on the tuple pages it returns (`for_update`), after a READ probe so that continuation pages, which another worker may be reading, are never asked for WRITE. Superseded 2026-12-04 at the develop merge 6776a8391a: the hash join rewritten by CBRD-28345 (PR #8863) writes no hash key into its input and reads input pages with `qmgr_get_old_page_read_only`, so the split's WRITE scan and the `for_update` argument were removed; the two `qfile_set_tuple_column_value` scans are the only WRITE scans.
- Assumption A1: while more than one thread reads a list file, no thread writes it. An optdebug assert guards it.
