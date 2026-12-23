---
name: md-to-presentation
description: Turn a markdown file (code-review walkthrough, spec, or notes) into one self-contained, keyboard-navigable HTML slide deck (VS Code Dark Modern theme); deck output text is Korean. Requires the frontend-design plugin + a Playwright MCP server (hard-gated) and verifies the result before finishing. Use when the user wants to turn an .md into a presentation / slide deck / 발표자료, build presentation.html from a walkthrough or review md, or says "md를 발표 html로", "코드리뷰 슬라이드/발표자료 만들어", "md→html deck".
---

# md to presentation (HTML slide deck)

Turn an `.md` into one self-contained `presentation.html` **next to the input file**: no CDN, only system fonts. The text of the deck is **Korean**. Comments inside code panels are **English**.

**Make it correct on the first write.** Clone [reference/skeleton.html](reference/skeleton.html), which is already verified, and replace only its data. Playwright is a gate, not a design loop.

## 0. Gate: do this before you read the md or write HTML

Both must be there:

1. **frontend-design plugin**: `/frontend-design:frontend-design` is in the skill list, or `ls -d ~/.claude/plugins/cache/*/frontend-design 2>/dev/null` prints a path.
2. **Playwright MCP**: `ToolSearch` finds `mcp__playwright__playwright_navigate`, or `claude mcp list 2>/dev/null | grep -i playwright` matches.

**If one is missing, stop.** Show the installation from [reference/dependencies.md](reference/dependencies.md) and say "이 스킬은 frontend-design 과 Playwright MCP 없이는 실행할 수 없습니다". Start again from here at the next call.

**If the user refuses ("skip", "그냥 해", "없이 진행") or cannot install**, answer with one line and make no HTML, no part of a deck and no workaround: `필수 의존성(frontend-design 플러그인 / Playwright MCP)이 없어 이 스킬을 실행할 수 없습니다. 설치 후 다시 불러주세요.`

## 1. Map the md to the data

| In the md | In the deck |
|---|---|
| title, ids, counts, modules | `META` |
| each numbered section | one slide of `DECK`: `{id, num, cat, title, sub, file, pills, steps:[{code,right}]}` |
| code and diff blocks | left panel; several diffs become *steps*, one visible at a time |
| notes, tables, labels | right panel |
| ASCII tables and matrices | HTML grid or table components, never text in a code block |

The cover, the TOC and the closing come from `META` and `DECK`. Do not write them by hand.

## 2. Ask frontend-design

Call `/frontend-design:frontend-design`. It advises palette, typography, density of the copy, hierarchy and components. It does **not** change the layout CSS, the navigation JS, the scroll behavior or the footer.

## 3. Build

Read [reference/layout-spec.md](reference/layout-spec.md) one time. Replace **only** `META` and `DECK`, and the `:root` palette if you want another look. **Do not touch** the CSS, the syntax highlighter, `slideHTML` or the navigation.

Only when you need a larger example (diffs in steps, pseudocode, data-flow grids, tables of findings), read [reference/example-deck.html](reference/example-deck.html). Do not clone it.

## 4. Verify

Do [reference/verify.md](reference/verify.md) at **1440×900** and at **1000×620**. A failure nearly always means that you changed the skeleton: compare with `skeleton.html`, restore, and verify again until all is clean.

## 5. Report

Give the path of the output. You can offer a live preview with the threaded server of `verify.md`.
