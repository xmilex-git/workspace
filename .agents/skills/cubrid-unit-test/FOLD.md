# Items of the CAS fold (`unit_tests/fold`)

`SKILL.md` leads here before you build, run or write a fold item. A fold item starts the installed programs on a CUBRID root of its own (`fold_test_env.hpp`), under `~/fu/<wt>/<mode>`.

## Ports and parallel runs

- Claim 4 consecutive port slots: `just port-claim` four times. Slot k uses `cubrid_port_id` base + k and the broker ports from base + 100 k. (P36)
- Build with them: `FOLD_PORT_BASE=<first cubrid_port_id> FOLD_BROKER_BASE=<first broker port> FOLD_PORT_SLOTS=4 just unit-build optdebug FOLD`. The recipe refuses a fold build without the claims. The ports stay in the ctest items. (P26)
- Run at the default `UNIT_JOBS=8`. Use `ctest -j 1` or one slot only to reproduce one item. When an item fails only under `-j`, correct its fixture, lock or timeout; do not run it serially. (P36)
- An item that makes a socket with the name of its database uses the `tmp` of its fold root as `CUBRID_TMP`. Examples are `sp_<db>.sock`, `CUBRID_adopt_<db>` and `CUBRID<port>`. (P42)

## Crashes and stalls

- The conf of a fold root has `auto_restart_server=no`. The root also fails at its end on any record in its `log/coredump`. (P53)
  - A binary that crashes a program on purpose sets `crashes_expected` on its root in `main`.
  - A test that kills the server on purpose starts it again itself.
- When an item times out only under `-j`, read the dump that each fold binary prints after `FOLD_TEST_STACKS_AFTER` seconds (50; `stacks_on_hang`). It has the wchan of each program, then the stacks of the binary, then those of the daemons. (P45)
- To hunt such a stall, run the binary itself on every slot. Set `FOLD_TEST_STACKS_AFTER` a little above the normal time of the item, and a kill later than 60 s. Keep the output of every slow run, not only of the failed ones. (P45)

## Statements that the test holds

When a test holds statements to observe them (long `sleep`s), it ends them itself: `cubrid killtran --kill-transaction-index` with the indexes that `tranlist` shows for its own database user, or `KILL TRANSACTION`. A signal ends a `csql -c` process and leaves its statement running. `--kill-user-name` matches the OS login, not the database user. (P56)

## A develop merge into the fold

Run `tools/fold-v2/statics-census.sh <pre-merge tree> <merge tree> <worktree> <develop ref>` on two optdebug trees. Judge every line before landing (P55):

- **NEW SHARED**: safe only when nothing writes it after the server boot, or when it is synchronized.
- **NEW TLS**: at the end of each session it has the value that the thread began with, or it goes into `tls_Kept`.
- **UNLISTED**: the file goes into the SOURCES of `test_fold_statics`.

`CUB_THREAD_LOCAL` of develop is empty. A variable with that mark is a process variable in the fold, until the merge makes it `thread_local` or a member of the session.
