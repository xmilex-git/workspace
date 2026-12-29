---
name: tla-visualize
description: "Turn the TLA+ models of one CUBRID issue (docs/tla, review models) into a long-scroll HTML page: the variant comparison, the model structure, and each counterexample drawn on it step by step."
disable-model-invocation: true
argument-hint: "<CBRD key | PR number | spec dir | slug>"
---

# TLA+ models of an issue, as a page

One issue in, one `index.html` out. The page shows every TLA+ model of the issue, which variants were adopted or rejected and why, and each counterexample replayed on the structure diagram of its model. The counterexamples are the point of the page.

**Write data only**: `.git_ignored_dir/tla-visualize/<issue>/page.json` ([`reference/page-schema.md`](reference/page-schema.md)). `reference/build.mjs` makes the page. Leave the layout, the CSS and the colors of the template as they are.

## Terms

- **Model variant** (GLOSSARY `모델 변형`): one cfg's choice of constants. `current` is the code before the change, `fix` a candidate, `alt` a rejected design, `adopted` the main cfg. A mutant or a witness is a tool, never a variant.
- **Counterexample stage**: the diagram with the path up to step k, the sequence of actors and the value table, moved by one step control.

## 0. Gates

1. `ToolSearch` finds `mcp__playwright__playwright_navigate`. If not, stop: `Playwright MCP가 없어 이 스킬을 실행할 수 없습니다. 설치 후 다시 불러주세요.`
2. `/frontend-design:frontend-design` is in the skill list (or `~/.claude/plugins/cache/*/frontend-design` exists). If not, stop with the same sentence for the plugin. If yes, call it now with the subject of the issue: it advises the copy, the headline and the emphasis only.
3. `.git_ignored_dir/tla-visualize/tools/bin/node` exists. If not, run `just tla-visualize-install`.

## 1. Find the spec directories

- **A CBRD key**: every `docs/tla/*` with the key in its name; every `docs/tla/*/MAP.md` and `.claude/review/PR-*/tla/*/MAP.md` that names the key in its first 20 lines; the review models of the PRs that those files name.
- **A PR number**: `.claude/review/PR-<N>/tla/*`, and the key from `gh pr view <N> --repo CUBRID/cubrid --json title`, as above.
- **A path or a slug**: that directory.
- **No argument**: list the issues with spec directories, newest MAP.md first, and ask with AskUserQuestion.

Complete when each directory is listed with its RESULT line. When two readings give different sets, take the one that MAP.md names and say so.

## 2. Read

- Each MAP.md in full; the first line (`\* expect:`) and the constants of every cfg; the run directory of `## Result` with its TLC logs.
- In GLOSSARY.md, the `###` section of the issue and each term that the page uses.
- `.agents/skills/cubrid-jira-issue-write/tone_guide.md`.

Quote a runtime fact as measured (SQL, results, fetch counts) only from MAP.md, the JIRA draft under `.git_ignored_dir/jira/<key>/`, or the memory of the issue.

## 3. Classify the cfgs

Each cfg goes into exactly one place:

| cfg | Place |
|---|---|
| main `<Module>.cfg` | `compare` row, `adopted` |
| `code-*`, `mutant-code`, `mutant-develop`, the pre-change mutant of a review | `compare` row, `current` |
| `fix-*`, option cfgs, a rejected alternative of Decisions with its own cfg | `compare` row, `fix` (open) or `alt` (rejected) |
| other `mutant-*` | `verification.mutants` |
| `witness-*`, trace cfgs | `verification.witnesses` or `verification.lines` |
| `scale-*`, `apalache-*`, `inductive-*`, other pass cfgs | `bounds` |

A rejected alternative without a cfg is an `alt` row. Its evidence names the decision and says that no cfg checked it. Complete when the number of cfgs equals the number of rows and lines.

## 4. Draw the structure of each model

Run `tools/tla/model-graph <dir>/<Module>.tla`. A PlusCal spec gives labels, pc edges and IF conditions. A plain spec gives guards, writes, constants, comments, and `enables` (one action writes what the guard of another reads). Draw one Mermaid flowchart for each model:

- The node id is the name of the action or label. The node text says what it does in GLOSSARY terms, then the identifier (`리더가 페이지 비트맵을 모음<br/>Collect`).
- An edge is the order in which the code runs. An edge of one variant is dashed and has its name (`-.->|현재 코드|`).
- Put other transactions, vacuum and other threads into a `subgraph`.
- Write one edge in a line, so that `build.mjs` finds its index.

## 5. Replay each counterexample

Draw every counterexample of a `current` variant and every hole (`H<n>`) of MAP.md. Name each other one in `cxLead` with the reason to leave it out.

1. `tools/tla/trace-steps <log>` prints the violated property, and for each state the action, the actors, the `keys` and the changed values.
2. Write one `steps[]` entry for each state after the initial one:
   - `actor` from `actors`/`keys`, `node` = the node of the action, `code` = `file:function` of the refinement map,
   - `text` = what happened, in one 합니다체 sentence,
   - `state` = the `stateCols`: three to five changed values that explain the violation,
   - `bad` on the last step.
3. `fix`: the guard of the adopted variant as a node of the same diagram, and the step at which it stops the trace.
4. When the log is gone, take the numbered steps of MAP.md with `log: null`. Do not run TLC again for it.

## 6. Build, verify, send

```bash
.git_ignored_dir/tla-visualize/tools/bin/node .agents/skills/tla-visualize/reference/build.mjs .git_ignored_dir/tla-visualize/<issue>/page.json
```

It prints `BUILT <path> <bytes>, <n> diagrams, <m> step diagrams`, or `ERROR: <field>: <reason>`: correct that field in page.json. Then do [`reference/verify.md`](reference/verify.md) and send `index.html` with SendUserFile.

Complete when it printed BUILT and every check passes at both sizes. The report names the page, the spec directories with their RESULT, the counterexamples drawn and those left out.

## Wording

- The text follows `cubrid-jira-issue-write/tone_guide.md`. Identifiers stay in English.
- Use the term of GLOSSARY.md for each concept that it names, never an `_Avoid_` word. Gloss another identifier one time.
- `effect` has only what a build measured, with the build. Write a consequence that only the model shows in terms of the code, with `reproduced: false`. Never write an SQL example that nobody ran.
- "검증" gives its bounds as limits of the input ("worker 2개, 페이지 2개로 제한한 모든 실행 순서"). A `scale-*` cfg run as a simulation is "무작위 실행 <n>개", never "모든 실행 순서". "증명" is only for proved TLAPS obligations; else `bounds.proof` is `TLAPS 요청 없음`.
- Draw a model whose RESULT is not OK too, with its badge. "검증된 모델" is only for `RESULT: OK`.

## Only when you change the template or the tools

`(P<n>)` points to the case in `PITFALLS.md`.

- Name a diagram container `tv-pele`, never `pele`: the SVG of pele carries that class too. (P1)
- Write a grid column as `minmax(0,1fr)`. A bare `1fr` grows to its widest diagram and widens the page on a phone. (P2)
- Set only the top and bottom padding of a section. A `padding` shorthand on a `.tv-wrap` element removes its side gutters. (P3)
- Add a font to `tools/tla-visualize/tools.nix` as one pinned file. The google-fonts package fetches gigabytes. (P4)
- Before a viewport screenshot, scroll with `window.scrollTo({top, behavior: 'instant'})`. (P5)
