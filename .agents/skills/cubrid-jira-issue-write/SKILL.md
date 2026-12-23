---
name: cubrid-jira-issue-write
description: Write a concise, paste-ready CUBRID JIRA issue body in Korean using JIRA wiki markup, plus the design.md/test.md attachments required by company policy at work completion. Uses the official template for Correct Error, Improve/Development/Refactoring, or Internal Management work and keeps developer-only analysis out of the issue body. Use also when a JIRA body already exists and only the design.md/test.md attachments are needed.
---

# CUBRID JIRA issue writer

Write an issue that QA, decision-makers and developers understand without a design document. `(P<n>)` points to the ticket in `PITFALLS.md`.

**Read [`tone_guide.md`](./tone_guide.md) before you draft.** It governs the words, the detail and the markup.

## What reaches JIRA (P1)

**Create, comment, attach or link nothing in JIRA, unless the user asked for that item.** Until then, stop at the draft under `.git_ignored_dir/jira/<KEY>/`. Two items need no question:

- A fix changes the code that the attached `design.md`/`test.md` describe: replace them with the new versions.
- The engine PR of an issue of the user merges: update the body to the merged code and attach `design.md`/`test.md` (`cubrid-pr-merge` P19).

A defect that you find on the way goes to `gh issue create` on xmilex-git/workspace. Name the tracker in the report.

**Before you file a defect or a security finding:**

- You reproduced it by a run, and the body has a *Repro* that another person can follow. This holds for every issue type: an improvement or manual correction gets a *Repro* section after *Description*. A finding from reading only stays a draft that names what the reproduction still needs. A batch script refuses a draft without both. (P6)
- You read the cause and the fix of each issue in the same area, and of the hits for the function and the symptom. Ask one question for each near one: does one fix close both? Write the answer and its reason down. (P7)
  - Yes: add the reproduction, path and versions to the issue with the more severe case.
  - No, or not clear: file it, link the near issue, and say why one fix does not close both.
  - A script can list candidates but never decides. The same component or kind of flaw is not a duplicate.

## Output

- Body: `.git_ignored_dir/jira/<TICKET_KEY>/CBRD-XXXXX-short-slug.md`. The content is JIRA wiki markup, only the Description field, without the title. The key comes from the argument or the branch; an unfiled draft uses `CBRD-XXXXX`. If `.git_ignored_dir/jira/` does not exist, stop and ask the user to make it.
- Attachments: `design.md` and `test.md` in the same directory.
- Report separately: the path, the issue type, the proposed Summary, and whether `design.md`/`test.md` were written or skipped, with the reason.

**A comment** (a reply on an issue) follows `.agents/skills/cubrid-pr-review/voice-guide.md` §1, §1b and §2. (P5)

- The flow is normal behavior, what differs, what the reader sees, then the request. Each number has its build and method.
- Use no label bullets (`장비:`, `근거:`) and no section headers (`*정리*`, `*개선 방향*`).
- Write 합니다체, never 해요체. A text that the user pasted keeps its facts; change only its endings.
- The markup follows `tone_guide.md`. Read the draft against the voice guide before you show or post it.

## design.md and test.md

Company policy: both are attached when the work is complete.

- Follow [`attachment_templates.md`](./attachment_templates.md) exactly. Write Korean Markdown, only the points: the reader is also an LLM.
- `design.md` has the code-level detail that the body must not have. `test.md` tells QA how to write the TC: scenarios and pass/fail points, never our internal verification.
- Skip both only when the design **and** the approach are undecided. Give the reason in the report.
- **When the issue already has a body**, do not write or change it. Write only the two files.
- **A design document for this user** (P4):
  - Spell names out (`DOMAIN_PLAN`, `RESOLVED_DOMAIN`, never `dplan`/`dgate`) and use the words and prefixes of the code (`resolve`, `qexec_`, `scan_`, `stx_build_`).
  - Put each execution-time decision before `qexec_execute_mainblock`; the mainblock and scan code only reads. Show where `qexec_execute_mainblock` is in the XASL tree, with the traversal.
  - No unit-test section. One complete `.md` in the repo, sent with SendUserFile. The next version answers each finding of the user's own review.

## Template by the work, not by the hierarchy

| Work | Template |
|---|---|
| bug, incorrect behavior | `Correct Error` |
| feature, performance, refactoring | `Improve Function/Performance, Development Subject, Refactoring` |
| internal administration, a Task that fits neither | `Internal Management` |

A Sub-task takes the template of its work. Ask only when the type cannot be determined. Write the labels in this order, in JIRA bold.

### Correct Error

```text
*Description*

*Test Build*

*Repro*

*Expected Result*

*Actual Result*

*Additional Information*
```

- `Description`: the failure and its visible impact, in one to three short paragraphs. No root cause, call path, backtrace or proposed change.
- `Test Build`: the exact build through the commit, for example `CUBRID-11.0.0.0248-b53ae4a` or the `cubrid_rel` output. The OS only when useful. Never invent it.
- `Repro`: the smallest complete procedure to copy and paste. It can be long. No wider regression plan.
- `Expected Result`: short.
- `Actual Result`: the observed result, with enough data to recognize the failure. No implementation analysis.
- `Additional Information`: only what helps; else omit the section.

### Improve Function/Performance, Development Subject, Refactoring

```text
*Description*

*Specification Changes*

*Implementation*

*Acceptance Criteria*

*Definition of done*
```

- `Description`: the current limit, its impact and the intended improvement, in one to three short paragraphs.
- `Specification Changes`: what QA and the manual need: visible behavior, supported and excluded cases, settings, compatibility. `N/A` when there is none. No length limit.
- `Implementation`: the central concept and the affected scope, in one to three short paragraphs. No function flow, data structures, file changes, pseudocode, error paths or test design.
- `Acceptance Criteria`: three observable results at most. Do not repeat the specification.
- `Definition of done`: `* Acceptance Criteria 만족` and, when it applies, `* QA 테스트 통과`.

**Never invent a performance target.** Use a number only when the user or an authoritative source gave it with its basis. If it is necessary and missing, ask.

### Internal Management

```text
*Description*
```

The purpose and scope, in one to three short paragraphs. No other section.

**A further analysis attachment** is written only when the user asks, or when existing evidence (backtraces, root cause, detailed records) is worth keeping and fits neither file. Keep it in the ticket directory and name it in `Additional Information`.

## Workflow

1. Find the key and the type. Read the user's material, the code and the JIRA context. Ask only for a missing fact that changes correctness.
2. **A defect that reproduces only on a branch install** belongs to that branch, not to JIRA. Each build in *Test Build* or an evidence table is a develop build: an archive `builds/develop/<sha>/{debug,release}/CUBRID.tar.gz`, stamp from `strings lib/libcubrid.so.11.5`. (P2)
3. **Title of a new ticket** (P2): first search for duplicates with a read-only JQL, also by the function names of the cause and by the error text. Then settle only the title with the user, and name the keys that you checked.
   - English, short, by the result: "after ALTER … rows are missing and rebuild makes segfault".
   - A regression: `[Regression][<feature>] <result clause>`. Drivers in APIS: `[JDBC] ` / `[CCI] `.
   - No benchmark name (TPC-H Q2): give the general condition and its result, and keep the benchmark in the body.
   - Wrong rows on release and an assert on debug: the title has only the wrong rows.
4. Draft the smallest complete body. Write `design.md` and `test.md`, or note the reason to skip.
5. For several tickets, give each its own draft directory. When the defect of a workspace issue is now in JIRA, close that issue with a comment that has the key.
6. Check the structure, the markup, the length and the templates. No detail is invented. When the user asked for the write, follow [`rest.md`](./rest.md).
