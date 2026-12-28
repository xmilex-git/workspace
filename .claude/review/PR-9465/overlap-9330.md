# Overlap of PR 9465 (CBRD-29312) with PR 9330 (CBRD-28848)

Written 2026-12-24, second version. Source: `git merge-tree` of 9465 at de6cfe8a0b with 9330 at 3d9efb336a (local snapshot; GitHub has 6190580cb1).
Both have develop 2d59fee350. The conflicts are the same as with the older heads. The two new commits of 9465 add no conflict with 9330.
The merge was read, not built. Run `git merge-tree` again on the final heads.

## If 9465 merges first: what cbrd-28848 must do

| File | git | Do |
|---|---|---|
| `src/thread/thread_manager.cpp` | **no conflict, does not compile** | Delete `#include "customheaps.h"`, `m_private_heap_area` (also in `thread_manager.hpp`), its `malloc ()` in `alloc_entries ()`, its `free ()` in the destructor, the heap creation in `claim_entry ()`, and `Main_entry_p->create_private_heap (NULL)`. Take `LEA_HEAP_BASE_SIZE` out of the size in the `er_set ()` of `initialize_thread_entries ()`. Keep the `try`/`catch` there and the `m_lf_tran_sys == NULL` check: `new entry[]` can throw too. |
| `src/thread/thread_entry.cpp` | conflict in the constructor | Keep the side of 9330 (`private_heap_id = db_create_private_heap (); own_heap_id = private_heap_id;`). Delete `entry::create_private_heap ()` (also in `thread_entry.hpp`) and `#include "customheaps.h"`. |
| `src/query/xasl_cache.c`, `xcache_entry_get_entrysize ()` | conflict | Keep the formula of 9330. Replace `texts_size` (three `strlen ()` calls) with `xcache_entry->sql_text_size`, which `xcache_insert ()` sets and which counts the NULs also. |
| `src/heaplayers/customheaps.h`, `lea_heap.c` | modify/delete | Delete both, as 9330 does. |

Why the heap part can go: `rtmem_heap_create ()` allocates only the header of the heap (by reading). The idle memory of 9330 is not measured here.
Compare it with 9465 after the merge: 16M buffer, release, RssAnon 102 MB (develop 187 MB). Script: `evidence/idlearm.sh`.

## If 9330 merges first

The author of 9465 drops the private heap part and resolves the same places. The review tells them only about the two heaplayers files and
`thread_manager.cpp`. It does not name `xcache_entry_get_entrysize ()` or the constructor in `thread_entry.cpp`: git shows both as conflicts.

## The other files that both change

They merge without a conflict: `cubrid/CMakeLists.txt`, `memory_hash.c`, `system_parameter.c`, `system_parameter.h`, `query_executor.c`,
`scan_manager.h`, `stream_to_xasl.c`, `string_opfunc.c`, `xasl.h`, `xasl_cache.h`, `page_buffer.c`, `thread_entry.hpp`.
In `stream_to_xasl.c`, an `or_unpack_int ()` into a field that 9465 made `bool` overwrites the next fields when a cast to `int *` hides the error.
The merged tree of these two heads has no such call: its 10 casts to `int *` go to `int` fields. Look again on the final heads.

The scripts in `evidence/` use `.git_ignored_dir/scratch/pr9465` and install copies that are deleted. All ports are released: claim new ports first.
