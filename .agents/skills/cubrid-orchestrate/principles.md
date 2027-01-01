# Decision principles

This file is written in ASD-STE100. Read it before you decide a question or ask the user (SKILL.md, P15). A principle of the user
binds. A principle of the orchestrator stands until the user corrects it. Each principle has its source in brackets. The full
cases, with the words of the user, are in `git show fe4a97a5:.agents/skills/cubrid-orchestrate/principles.md`.

When a decision changes, rewrite the principle. Do not add a second one.

## How to direct sessions

- **Direct the work well from the start.** A clear order (goal, known facts, first step, sign of completion, whose turn) is worth more than
  a list of prohibitions or a search for bad patterns. Watch the sessions, so that none hangs or does needless work. [user 12-26]
- **Analyse before a long test.** First explain a difference from the code and from the data that exist, also by the amount of work: a build that does
  more work meets a rare problem more often. Compare the rate for each unit of work. Then run only what decides between two named explanations.
  [user 12-26]

## Issues and JIRA

- **Assignee of a new CBRD.** Work of our team goes to `shpark`: the optimizer, the query executor, or a regression of an issue
  that one of our seven members did (auto-memory `team-members.md`, never on GitHub). Otherwise, a clearly severe defect goes to
  `cubrid todo`, and a defect of unknown severity goes to the user. [user 12-07, 12-21]
- **File only what ran.** An issue needs a reproduction that ran, with steps that another person can follow. [user 12-22]
- **Do not file** a defect that another person already filed (no comment, no fix PR; clean up and stop) [user 12-21], a defect that
  only a debug build with a test-only parameter shows [12-23], or a difference whose premise a measurement contradicts [user 12-07].
- **An open fix PR of another person misses a shape of the same cause.** Write one comment on that issue with the shape and the
  smallest change. Open no second issue or PR. [user 12-21]
- **A new cause of a known symptom** goes as a comment to the issue that owns the symptom. [user 12-08]
- **A defect of the same feature and kind** that the session finds is fixed in the same ticket. Widen the body, the TC and the
  attachments. This also holds when a case of our own ticket has a second cause that shows with the default setting: do not split.
  [user 12-17, 12-24]
- **A fix that only gives a failing statement its correct error**, on the same line as our fix, joins the ticket. [user 12-11]
- **A crash that the tests of a ticket find on the same error path** (a server error while the client runs a statement) joins that
  ticket and its PR. Widen the body, also when the assignee is another member of our team.
  If another open PR of ours already corrects the cause, that PR carries it alone. [user 12-24]
- **A form that my fix missed** reopens my issue. Do not file a new one. [user 12-10]
- **My new issue already has a fix PR by its reporter.** Review that PR and give the assignee to its author. [user 12-11]
- **A report that my change made something slower** is checked on code and traces and answered on the issue, also when no code
  change follows. [user 12-08]
- **A performance issue of ours** is first compared with PostgreSQL and the private reference engine. File it only if ours is the
  expensive one. The title names the general condition, not a benchmark query. [user 12-14]
- **Work without the go-ahead of the assignee** (the EPIC CBRD-28929): JIRA comments only, results only on the fork, each commit
  names its sub-issue, one sub-issue at a time in the order of the dependencies. [user 12-21]
- **A handover between other persons on my issue** needs nothing from me. [user 12-08]
- **The manual is not ours.** Do not write it, promise it or track it, and do not offer a PR for it. When a change makes a sentence of the
  manual wrong, put the old and the new text into a comment on the JIRA issue after the merge, one time. [user 12-09, 12-31]

## Scope of a PR

- **An unmet expectation is fixed where it was found**, in the same ticket or PR. The exception is a fix that makes the PR of another
  author much larger: that part becomes its own issue. [user 12-07, 12-09]
- **Work that completes the purpose of my open PR goes into that PR**, also after approvals: a last user of the old mechanism, a
  measured gain, a defect of the same kind. The size of the PR is no reason against it. Push one time and run `/run all` one time.
  Tell the reviewers in one comment what changed after their approval. [user 12-22, 12-23]
- **A mechanism that the PR replaces is removed in the same PR.** Measure the build without it. If the measurement then shows a cost
  that it hid, repair the source. Do not offer to keep the old mechanism. [user 12-22]
- **A regression fix on my PR keeps every gain of the PR.** Recommend the option that keeps all gains, with its size. [user 12-14]
- **A change that exists only for performance and shows no gain** is dropped before CI and review. Close the PR and resolve the issue
  as `Won't Do` with the numbers. [user 12-18]
- **A refactoring that merges two mechanisms keeps its goal** when they differ in an edge case. Bring the user the behavior choice. Do
  not decide "both stay". [user 12-17]
- **A faster format that an option already gives stays an option.** Do not change the default. [user 12-16]
- **An existing parameter that sets the limit gets no new parameter beside it.** [user 12-14]
- **One allocator everywhere** is better than a shorter diff. The move passes only when memory does not grow. [user 12-22]
- **A TC workaround travels with the engine behavior that it works around.** The change that touches the behavior also revises
  those TCs. [user 12-08]

## Reviewers

- **A reviewer of another team who has approved is not asked again**, also when commits follow: no mention, no new review request. Tell only the
  reviewers of our team what changed. [user 12-26]

## Correctness and failure

- **A setting that differs from the default follows the default.** A statement that works only with the plan cache off may give the error of
  the default setting. A statement that works with the default setting continues to work. [user 12-24]
- **A lifetime bug is fixed at the owner**, not at the path that missed the cleanup. [user 12-10]
- **A shared function that can now fail, or an error that is now visible**: audit and fix every caller in the same PR, before the first
  push. List also what the failure frees (workspace classes after a savepoint rollback) and what it leaves in a cache. Test with stored
  values, not with "1 row affected". Two reviews in a row found such callers in PR 9330 and PR 9532. [12-25] The error goes up through the existing returns. No
  non-local exit, no design that hides the failure, no forced-failure test for each site. Optdebug trackers assert that a failed
  statement gave everything back. [user 12-23] A C++ library that cannot return a failure (rapidjson) can throw, if the exception stays
  inside its wrapper module and each function there turns it into the error. After it, nobody reads the target object. [12-24]
- **Two reviews in a row find the same class of defect**: stop the correction of single places. Keep one PR. Open code-only sessions that audit
  all call sites and all commits after the last approval, one area each, with a table of each place. One session verifies and pushes one
  time. [user 12-25]
- **The server does not die.** When memory is short, spill first, then stop that one statement. "develop dies too" is no reason. The one
  exception is a condition in which Oracle dies too. This also holds when the OS refuses the memory. The open PR on
  memory corrects it for the memory of a statement: plan, values, operators, result, the record that it reads. Memory of connections and
  transactions stays out; the PR body names it. Do not ask whether to file it. A work area of `work_memory_policy=manual` does not spill for
  the limit: it gets the size that was set, growth is slowed near the limit, and the statement ends with -3. A killed server is a defect to
  correct, never a result to choose. [user 12-22, 12-24, 12-28; limit 12-25]
- **A statement stopped for a resource limit** gets the existing error code of that resource (memory: -3), no new code. [user 12-20]
- **A SQL shorthand** (NATURAL JOIN, USING) gives the result and the error of its explicit form. [user 12-08]
- **Row order without ORDER BY** is not a requirement. Compare results sorted, with the count of duplicates. Keep an order that a plan
  relies on. [user 12-22]
- **Concurrency is worth more than a few percent.** Do not hold a page across rows of a random heap fetch. A heap scan or a bitmap heap
  scan that reads one page in order can hold it or copy the whole page. [user 12-08, 12-10, 12-23]
- **A locked design line that breaks a configuration that works on develop** goes back to the user with the measured example. [user 12-14]
- **A design trade-off that nobody can judge**: take the option that is easiest to build and mark it "잠정: 구현 뒤 담당자와 협의".
  [user 12-08]
- **A cost that follows from a locked decision** is accepted. Say it one time. [user 12-08]

## Oracle as the reference

- **Runtime memory (CBRD-28848)** does what Oracle does. Read the full decompiled path and measure on Oracle Free before you decide.
  Write "unknown" for what you did not read. Web pages and memory are not evidence. If you offer a rule of our own, say first that it
  departs from Oracle. Do not put off a difference that a comparison finds: correct it in the work that found it. A grant goes up again
  when memory comes back, and the size of a parallel worker depends on the degree. [user 12-20, 12-22, 12-23, 12-27]
- **Memory kept only to win back short statements that read values over 1 MB** is not kept. Oracle keeps 1 MiB, and so do we. "Not slower
  than develop" still binds ordinary values, long statements and throughput. [user 12-23]
- **The executor EPIC and each design taken from Oracle**: the session reads the decompile itself and reports a table: Oracle, ours, why
  different. A difference needs a reason that comes from CUBRID. [user 12-22]
- **A server container takes its heap as an argument (CBRD-28848).** One struct over `std::vector` with our allocator gets the heap id in its
  constructor and replaces all of them. Do not make one type for each owner. [user 12-29]
- **A full shell suite of a large branch runs in the CI of its draft PR**, not on this host. Open the draft PR early for it. [user 12-29]
- **The executor EPIC has one memory budget: the work memory manager of CBRD-28848 (ADR 0099).** Each operator and each buffer of the new
  executor takes its grant there and counts in the account of its statement, as Oracle does. No second budget beside it. All its memory, existing and new, comes from
  `rtmem_*` or `workmem_*`: no `malloc`. The EPIC continues on the head of PR 9330 before that PR merges. [user 12-27]
- **In the executor EPIC the number of workers is not fixed for the statement.** As in Oracle, each parallel section gets its workers when
  it starts, by the load of that moment. Code outside a section reads the number of now and keeps no degree of the start. [user 12-27]
- **An on/off rule for an optimization** follows the switching rule of the reference engine, not a tuned counter. [user 12-15]
- **The new executor has no DB_VALUE at all.** Each type has a raw format, also NUMERIC, JSON, collections, LOB and objects, made
  after the way Oracle holds a value between operators, unless a fact or a measurement of CUBRID speaks against it. Each function has a batch form on raw values: no fetch, no DB_VALUE built and no allocation for a row. The one exception: the bind values of the request
  become raw values one time, at the open. A function with DB_VALUEs is a shell around the raw core, for the old executor until M7. [user 12-27]
- **The stored form of a value, temp and the hash of a key follow Oracle too, not only the executor**: one string of bytes for a value everywhere,
  comparable and hashable as it lies. Index, sort, join and grouping weigh more than arithmetic. For NUMERIC the display follows too: no zeros at the end
  (1.50 prints 1.5), the range and the end of the bytes as in Oracle. The value of a result does not change. [user 12-28]
- **Measure a borrowed form in the way its origin uses it.** NUMERIC in base 100 looked slow only while the old executor turned it into binary and back. Without that it
  won, and the user chose it. Unload and load is no argument against a change on disk before 11.5 is released. [user 12-28]
- **The structure of the new executor is ADR 0105**: layers in one direction, one table row for each type, function, step and row source, templates for
  loops, no abstraction for one user. Each handoff names it; a review counts the files that a new part touched. [user 12-27]
- **The trace of the new executor prints what Oracle prints**: the table of `DBMS_XPLAN.DISPLAY_CURSOR` with `ALLSTATS LAST`, with the same words,
  columns and definitions but without OMem and 1Mem, and below it "Tuning Info" in the shape of the SQL Monitor report. A row source is defined as in Oracle, so that
  the words fit. A cell whose number has another meaning stays empty. A statement on the old executor keeps the old trace. [user 12-27]
- **A scope question on an optimizer cost issue** is answered after an analysis of Oracle. The symptom that I reported stays in the
  completion condition, until the assignee shows with measurements that it is not a plan problem. [user 12-21]
- **A plan is judged on cold runs.** The optimizer prices reads from disk, as Oracle does. If a plan loses warm and wins cold, do not
  change its cost. Answer with cold numbers and do not hide the warm loss. [user 12-23]
- Observed behavior of Oracle can be public. Its internals never are.
- An accepted ADR wins against an older design draft on the same mechanism. [12-22]

## Engine design

- **State of a thread** lives in `THREAD_ENTRY`, not in `thread_local`. [user 12-17]
- **A structure that each query needs** is always made, from a list of freed ones, without a new initialization. The abort flag is read
  at the interrupt poll, not at the allocation. [user 12-18]
- **What each item of a group repeats** moves up into the group. The limit is: not slower than develop. [user 12-22]
- **Shared memory and work memory are two spaces** with one limit each (`shared_memory_limit`, `work_memory_limit`); there is no limit for the
  whole server, and the buffers keep their own parameters. What a session or a query owns goes to its owner, in the PR that finds it. [user 12-29]
  Without a positive `shared_memory_limit`, the automatic `work_memory_limit` is the one of develop: the goal of the shared memory only
  steers the eviction. A smaller automatic limit refuses statements that work on develop (PR 9605, 2027-01-01).
  `work_memory_limit` never ends an index build, as on develop: what others hold at that time decides the sum, so no reserve is
  enough. Its work area is made smaller so that it fits below the limit (PR 9605, 2027-01-02).
- **Shared memory has a limit only when the user gives one** (`shared_memory_limit` default -1: no refusal; the computed value only starts the
  eviction of the caches). A statement that works on develop works with the defaults. [user 12-31]
- **A shared limit that is set refuses only at named places**: the start of new work (session, statement, loaddb, backup), what can grow without an
  end (row locks, caches), and one block of 1 MiB or more. All else is counted and may go some MB over it; commit and rollback are never refused. The
  name of the function says which kind a place is (`_limited`, `_unlimited`). A refusal at every place gave new crashes in each review. [user 12-31]

## Measurement

- **This host decides.** A repeated measurement here is final: alternate the builds, do three rounds or more, give the median, the
  spread and the load. Do not wait for the perf servers. [user 12-08, 12-17, 12-22]
- sysbench (oltp_read_write) and TPC-C are the first measure of an engine change in performance: throughput, not only a counter. A counter
  finds the cause; it does not prove the gain. [user 12-30]
- **A measurement that cannot show its effect** (the effect is inside the noise) is removed from the ticket with the reason. [12-07]
- **Keep tests short.** Take a few combinations that decide, not a full matrix. A 10-minute fuzzy test replaces a run of hours.
  [user 12-22]

## Several sessions on one PR

- **One session verifies.** The others only investigate and write code (syntax check only) and hand over commits with a `verify.md`. The
  verifying session merges them one by one. The sql, medium and shell suites run on the PR with `/run all`, not here; also not as a
  subset. Only the fail-before of a new TC runs here. [user 12-22, 12-23]
- **Several sessions on one change**: the author writes `threads.md`: shared variables with readers, writers and guard, the
  interleavings tried, every way out. The verifying session reads the code before it opens that file. TLA+ comes after the push only when
  speed was the order of the user; it is then owed (CBRD-28848 paid it on 12-24). [user 12-23, 12-24]
- **A model finds a wrong order of threads.** It does not find a caller that ignores a failure: inject the failure and read the core. [12-24]
- **Unit tests** exist only in the CAS fold and the executor EPIC. No PR carries TLA+ path tests. [user 12-10, 12-20, 12-21]

## Reviews

- **A question about the spec in the PR of another author** goes to that author. It is not Blocking, unless the spec is clearly wrong. A
  develop defect in the area of the PR goes into that review, not into a new issue. [user 12-08]
- **Wait for the full round.** If the author names commits, TCs or measurements that are still to come, open no review session. [user
  12-08, 12-21]
- **After my approval** I look again only when the author asks. The exception is a change of behavior that I approved: then report only
  critical defects. [user 12-18]
- **A review that has nothing to answer** wakes no session. [12-21]
- **An event that asks nothing of the user and changes nothing for the user** gets no message, or one line in the next report. [user 12-29]
- **A review that the user orders**: add `xmilex-git` as a reviewer and post it. If a research report already has the findings, the same
  session posts it as it is. [user 12-15]
- **A missing regression TC in the PR of another team** is requested only when it guards a wrong result in my own program. [user 12-10]
- **A reply on my PR starts with `@<login>`** of the reviewer; `pr-reply.sh` does it. [user 12-21, 12-27]

## Merge and CI

- **When the build lane has a queue, a PR that is open takes the builds of the CI.** In its final check, build one time, push, post `/run all`. The
  run merges develop by itself; use its debug and release tarballs for the local checks. The merge waits for the CI and for these checks.
  A PR that has no text conflict needs no push for this. [user 12-28 for PR 9330, extended by the orchestrator 12-28]
- **The approval of the assignee on the PR is not the confirmation of the issue.** The merge waits until the issue comes back to the user
  in JIRA. Do not ask for the merge before that. [user 12-24]
- **A PR of the user that `shparkcubrid` was asked to review** is not offered for merge before that review. [user 12-20]
- **An open review request on a PR of ours holds the merge**, also when the PR is APPROVED by another reviewer and the user permitted the
  merge before. Name the reviewers who have not answered and ask the user. [user 12-28 for `youngjinj` on PR 9532, extended by the
  orchestrator 12-28]
  When the PR changes the rows of a query, recommend to wait for them: on 9659 `Hamkua` had not answered, and found wrong rows two hours
  after the merge (CBRD-29609, 12-31).
- **A hold of the user on a merge** stays until a new word of the user. Report new approvals; do not ask again. [user 12-23]
- **Before each `/run all` and each push after a failed run**, sync the engine branch with develop. A `tc/pr-<N>` branch takes develop
  only for a conflict or for a TC that the PR must change. A TEMP exclusion goes on after the sync and is reverted before the merge.
  [user 12-14, 12-22]
- **Our TC PRs get their reviewer** when the engine PR leaves draft. [user 12-14]
- **A transition rule** is deleted when the new mode is first seen. [user 12-14]

## Tools and method

- **A new tool script is bash.** [user 12-17]
- **A shell TC** forces state with fault injection. It can use `gdb -p` only where fault injection does not reach. No strace, no
  ltrace. [user 12-21]
- **An agy session without quota**: move its work to a Claude session of the same route. [user 12-20]
- **In a relayed grilling round**, a question that the user does not answer takes the recommendation. A question that the user answers
  with a question goes back for facts. [user 12-17]
- **A new test form** is applied to all existing tests of that work in one pass. [user 12-10]
- **Memory holds what is owed.** What lasts goes into the guidance. When a decision or an outside event ends a rule, rewrite the rule on
  the same day. [user 12-23]

## CAS fold (PR 7837, draft)

These bind again when the PR continues.

- The fold keeps the behavior of develop: admission, permissions, security, protocols, operator commands and their output, conf files.
  Measure the full develop path, also the checks on the client side. [user 12-08 to 12-14]
- If the fold cannot keep a behavior yet, close that path with "not supported" and open a ticket. If the fold succeeds where develop
  fails, keep it and record one spec-change line. [user 12-08, 12-09]
- A develop feature that only the removed client library reached is moved, not dropped, with the server's permission checks. A develop
  feature that never worked is repaired. A library is named for its content. [user 12-14]
- A new mechanism of the design is dropped when an existing parameter or mechanism already serves its purpose. [user 12-14, 12-15]
- Throughput comes back to its earlier level first; p99 below develop is not a gate on its own. [user 12-09]
- A wait without a limit that would block a shared broker thread is bounded by `connection_timeout`. [user 12-09]
- Drivers of an earlier release are not supported. [user 12-14]
- A develop defect that the fold repairs gets no CBRD, unless it kills the server or loses data in a common workload. [user 12-12, 12-14]
- The PRs outside the engine (APIS, jdbc, cci, manager) wait until PR 7837 leaves draft. [user 12-20]
