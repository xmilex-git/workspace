---
name: cubrid-engine-dev
description: How CUBRID engine work goes from the first edit to the push without a compile, a build, a database or a test on the way — write code by reading and thought experiments, record each assumption that can be wrong with its check in the commit message, and run everything one time in the final check, immediately before the result goes out. Use when you write or correct CUBRID engine code ("고쳐", "구현해", "수정해", a fix, a feature, a refactoring, review feedback, a merge with develop), and for the moment at which a PR review, a CI triage or a TLA+ model may run something.
---

# CUBRID engine development

This skill is written in ASD-STE100. `(P<n>)` points to the case in `PITFALLS.md`. ADR 0111 holds the decision. The rule applies to Claude and agy sessions.

**The rule: a run happens one time, in the final check, immediately before the result goes out.** Before that, you read code, write code and do thought experiments.

## Terms

- **Thought experiment** (사고실험): you follow one concrete case through the code, line by line, and write what must be true for the result.
- **Assumption** (전제): one statement on which the result of a thought experiment depends and that can be wrong. It has a `Wrong if` and a `Check`.
- **Final check** (최종 검토): the one stage that compiles, builds, starts databases and runs tests. It ends when everything is green.
- **Going out**: the first push of a PR, each later push, a posted review, a CI action (rerun, exclusion, comment), a filed issue.

## What is not permitted before the final check

- a compile, also `-fsyntax-only`, and a static checker that compiles,
- a build, an install, a database, `csql`, a probe on an existing install, gdb on a process,
- CTP, unit tests, a smoke, a reproduction,
- TLC, Apalache and `tools/tla/tla-check`.

**Permitted**: `code-index`, `rg`, `git`, logs, cores and results that already exist, and all writing: code, test cases, models, reports.

**Exception**: a task that asks for a performance number builds and measures when it needs to.

| Work | Before the final check | The final check comes before |
|---|---|---|
| engine code | code, test cases, thought experiments, PR text | the first push, which opens the draft PR |
| review feedback, sync with develop | all corrections together | the push |
| review of a PR | reading, report, comments | the post of the review |
| CI failure | logs, code, verdicts, the correction | the push, the rerun or the comment |
| TLA+ | the model, its cfgs, MAP.md | the same moment as the code or the review that it serves |
| a new defect issue | the text and the reproduction steps | the filing |

If the work cannot go on without a run, ask the user and give the reason. Do not run it first. Keep a PR small: it gets one final check, also when it is large.

## 1. Read, then write

1. Find every place that the change must reach: callers, build modes, tests, messages, parameters (`tools/code-index/code-index`).
2. Write the change in small commits, one idea in each. A commit that you can remove alone makes the final check easy.
3. Write the test case with the code (`cubrid-tc-author` steps 0 to 3). An expected value that you did not see is an assumption.
4. Read your own diff one time from the start to the end, as the compiler does: declarations, argument types and counts, includes, `const`, each `#if` branch, SERVER / SA / CS.

## 2. The thought experiment

Do it for each commit. Use concrete values: a table with rows, a thread order, a memory state. "It looks correct" is not a thought experiment.

Follow these cases, and leave out one only with its reason:

- **Normal**: the statement of the issue, before and after the change.
- **Each early exit**: a `return`, `break` or `goto` that the change adds or passes. Name each lock, latch, page, buffer and error state that is held there, and the line that releases it. Do not trust a destructor that you did not read. (P1)
- **Failure**: each allocation and each call that can fail. Who frees, what the client sees, what stays in the transaction. Check that an error path does not allocate from the space whose limit it reports, and that a `noexcept` function or constructor cannot allocate. (P6)
- **A server that ran for a long time**: caches full, a limit reached, a wrapped counter, a reused slot. A full cache is a normal state, not an error. (P2)
- **Two threads**: leader and worker, killer and victim, a session that ends in the middle, the next owner of a reused index.
- **Rollback, recovery, shutdown**: the same function on these paths.
- **Debug build**: asserts, trackers and debug-only allocations that run on the path. (P3)
- **The forms in which a term arrives**: a condition is not always one comparison in a list. Follow a list below an `AND`, a `PT_RANGE`, a chain of `or_next`, and a pointer node whose `next` leads to other terms. (P5)
- **The same rows, but slower**: name the stop, the key limit, the sort and the parallel mode that the statement has now. The check compares the plan and the rows read; pairs of results do not show a loss. (P5)
- **Without the change**: remove the new line in your mind. Which case then fails? If none does, the line or the test is not necessary.

Look for the case that breaks the change, not for the case that confirms it. A passed test does not make a wrong design right. (P2)

## 3. Write the assumptions into the commit

Write them in English, at the end of the message:

```
[CBRD-xxxxx] Free the sort buffer when the scan ends

<what changes and why>

Assumptions (not run):
- Only the leader thread calls this function.
  Wrong if: a parallel worker reaches it.
  Check: parallel sort on optdebug with an assert.
```

- An assumption is a fact that you did not prove from the code: with the line that proves it, it is not an assumption.
- `Check` names the smallest run that shows the difference: statement, build type, what to look at.
- A commit without an assumption says `Assumptions (not run): none, <reason>`.
- The message is public. An unpublished security matter and the internals of Oracle never go into it. Write such an assumption into `.git_ignored_dir/scratch/<key>/assumptions-private.md`.
- A review or a CI triage has no commit: its local report gets the section `전제와 확인 방법`.
- List all of them: `git log --reverse --format='%h %s%n%b' <base>..HEAD`.

**Reports before the final check** say `돌려 보지 않음`. Do not write "확인했다", "검증했다", "verified" or "fixed" for something that only a thought experiment shows.

## 4. The final check

Start it when code, test cases, model and texts are complete, and the lead has read the whole diff. In an orchestrated session, report `최종 검토 준비` and wait for the go of the orchestrator, who reads the diff and the assumptions too.

1. Merge or rebase onto develop first. A later sync makes the results old.
2. List the assumptions. Give each one its run. Put first what breaks the most when it is wrong.
3. Compile and build release and optdebug. Compile errors are expected here. Correct them all before you go on.
4. Smoke, then the memory check (AGENTS.md "Verification").
5. The checks of the assumptions, and the failure before the change on a build of the base.
   For each error path that the change adds or relies on (a refused allocation, a failed call), force the failure with gdb on the final build, on a
   server of your own: stop after the call, set the return value (`set $rax=0`), continue. The client gets an error, no hang, the next query of
   another connection works, the pid is the same. Prove the procedure first on a build that has the defect. A place that was not reached
   counts as not run. (P7)
6. CTP: the new cases and the areas that the change touches. For a concurrency change, `tools/tla/tla-check --final` and the trace, one time.
7. For a performance claim, the measurement.
8. For a change of an allocator, a lock or another thing that all statements share: one short statement for each family of functions and types (JSON,
   regular expressions, LOB, PL, session variables, strings, writes) from 16 sessions, against the merge-base. sysbench and TPC-C do not reach them. (P8) Run the full unit tree too: the CI runs no
   unit test.

**Every run has an end that you know.** Before a long run, write down the number of its units. After the first five, compute the rest. If it takes more than 40 minutes, stop it and run less. Never repeat a run on a head that you will change anyway. (P4)

**When something fails**

- Correct it and run again, as many times as necessary. The stage ends when all is green.
- Find the assumption that was wrong, before you correct the code. If no commit names it, the thought experiment has a gap.
- If the cause is not clear after one reading, bisect over the commits. After two failed corrections of one item, stop and plan again (`cubrid-diagnose` P10).
- Before the first push, put each correction into the commit that it corrects, and correct the assumption there. After a push, add a commit.
- When the same kind of assumption is wrong a second time, add its case to section 2 and to `PITFALLS.md`.

**Then it goes out**: push, open the draft PR (`cubrid-pr-create`), post `/run all`. The PR text names the head on which the assumptions were checked, and each assumption that no run could check.

**After the PR is open**, collect all corrections, write them, and do one final check before the push. Run only what the correction touches. The full suites are the work of the CI.
