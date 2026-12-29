---
name: folio-visualize
description: Explain CUBRID work as one interactive Folio HTML page (Swiss editorial spreads, 10 interactive SVG charts, scroll motion, 7 themes) - a JIRA issue, a performance change, a benchmark, a PR, a CI result, the progress of an EPIC. Entry point of the three folio-* skills; it holds their template. Use when the user asks to visualize such work ("시각화해줘", "이슈 설명 페이지 만들어", "성능 개선 보여줘", "벤치 결과 그려줘", "인터랙티브 리포트", "folio로 만들어").
---

# Folio page for CUBRID work

The design, the interaction and the motion are the product. You are the designer and the author of each page. A copy of the template with other numbers in it is not a result.

Three skills hold the rules. They and `template/` are unchanged copies of the private repository `xmilex-git/google-dashboard` at `b7f680f`. This file only connects them to our work. If this file and one of them disagree about design, they are right. `README.md` is the original overview; its `.agent/skills/` is `.agents/skills/` here.

## 1. Read before you design

Read all of these for each page. Paths are relative to `.agents/skills/`.

1. `folio-editorial-html/SKILL.md`, `references/layout-typography-copy.md`, `references/theme-tokens.md`: philosophy, bans, type, grid, themes, copy, checklist.
2. `folio-interactive-charts/SKILL.md`, `references/chart-archetypes-catalog.md`: the chart archetypes, their math, tooltip and keyboard rules.
3. `folio-motion-interaction/SKILL.md`: motion tokens, reveal and scroll choreography, micro-interactions, live updates.
4. `folio-visualize/template/index.html`: the working reference of all of the above (7023 lines). Read it in parts, to the end. The details that make it good are in the code, not in the prose.

## 2. Collect the facts

- Take the facts from the source: the JIRA issue (skill `jira`), the PR and its diff, the result files of the measurement.
- Each number on the page needs a source. Write it in the caption of the figure: build, scale, rounds, median.
- If a number does not exist, do not draw it. Never keep a number of the template: all of them are invented samples.

## 3. Find the story, then the charts

First write the one sentence that the reader must remember. Then choose 4 to 10 spreads that lead to it. Let the data choose the chart, never the opposite.

| Page | Spreads that usually carry it |
|---|---|
| JIRA issue | what the user sees (hero, SQL and its result) → the path through the code, step by step (sticky scrollytelling) → the cause → before and after the fix → scope and risk (heatmap) → history of the issue (timeline) → test cases (index table) |
| Performance change | the main gain (hero, KPI strip) → each query before and after (dumbbell) → where the time went (stacked bar, rotated numerals) → threads or data size (scrollytelling columns, line) → regressions and outliers (scatter with OLS) → all runs (index table, CSV) |
| CI or CTP result | all cases as units (matrix morph) → verdicts (waffle) → suite × cause (heatmap) → failed cases (index table) |
| EPIC progress | milestones (timeline) → state of the sub-tasks (matrix, waffle) → what is left (index table) |

When no archetype fits (a code path, a lock order, a plan tree, a page layout), draw a new figure. Give it the same tokens, motion, tooltip, keyboard access, caption and data table as the ten.

## 4. Make the page

1. Copy `template/index.html` to `.git_ignored_dir/folio/<slug>/index.html`. Never edit the files in `template/`.
2. Write each headline, text, axis, unit, tooltip and `aria-label` for this subject, in Korean.
3. Keep the full frame: band with pager and progress line, grid overlay, masked headlines, count-up, shared tooltip, captions with data tables, control panel with the 7 themes, shortcuts, mobile layout, reduced motion.
4. Vary the rhythm of the spreads and use at least one scroll-linked moment. Each interaction must answer a question of the reader.

The template assumes some things that you must change:

- **No server.** A page in a file has no live source. Remove the script tag of `liveSync.ts`, `#bandLiveBtn`, `#heroConnectCta`, `#integrationsSection`, the live strip and the live texts. Keep them only for a page with a real source.
- **Sections.** `DATA.sections`, the links in `#pagerList`, the text `/ 10` and each `data-sec-index` must agree. If you remove a chart, also remove its render call and its uses in `initReveal`, `initScrollLoop` and `__folioApplyDashboard`.
- **Percent scales.** Dumbbell, timeline, scatter x and heatmap are fixed to 0-100, and the stacked bar must total 100. For ms, MB or fetches, calculate the scale (`folio-interactive-charts` §4).
- **Direction.** The dumbbell draws an increase as good. For time and memory, a decrease is the improvement: change the color rule.
- **Unit matrix.** Above 450 units it draws 450 and its percentages are wrong. Normalize to 100 units (`chart-archetypes-catalog.md` §3) and write what one square is.
- **Numeral colors.** `initOutlookBars` has the first two `onColors` in the wrong order. Give each bar the `--on-*` token of its own color, or Gazette Mono is not readable.
- **Activity cards.** The script uses `live-feed-top` and `live-feed-tag`, which have no CSS. Use the classes that have it: `live-feed-meta`, `live-feed-src`, `live-feed-foot`.
- **Caption source.** Without `source`, `renderFigureCaption` prints an invented one.
- **Korean.** Follow the skills where the template does not: `Pretendard` in the font stack, `word-break: keep-all`, the button text "원시 데이터 표 보기".

## 5. Verify in a browser

Use the browser tool that you have: the Playwright MCP in Claude Code, the browser of Antigravity. If you have none, say that the page is not verified.

1. Look at each spread at 1440×900, 820×1180 and 390×844. Scroll slowly and see each reveal.
2. Operate each control with the mouse and with the keyboard: tooltips, filters, sorts, sliders, arrow keys, `J` `K` `G` `Esc`, data tables, CSV.
3. Change to each of the 7 themes. Look at Night Edition and Gazette Mono with care.
4. Set reduced motion: all content is visible immediately.
5. The console has no error, and this finds nothing of the sample:
   `/usr/bin/grep -nE 'Engineering Pulse|Folio sample|core-api|web-dashboard|CORE-5|PLAT-412|W-[0-9]|liveSync|OAuth' <page>`
6. Do the 10 checks of `folio-editorial-html` §6.
7. Compare each number on the page with its source again.

## 6. Deliver

Give the path of the page and the one sentence of its story. In Claude Code, also send the file with SendUserFile. The page can hold internal data: do not commit or publish it, unless the user asks.

## The live dashboard

`template/` is also the complete original application: live GitHub and Jira Cloud data with OAuth, SSE and webhooks. Use it only when the user asks for that dashboard.

- Copy `template/` to a scratch directory. Then run `npm install` and `PORT=<free port> npm run dev` there.
- It listens on all interfaces. The keys are in `.env.example`; never commit an `.env`.
- Its Jira part speaks only to Jira Cloud (`api.atlassian.com`).
