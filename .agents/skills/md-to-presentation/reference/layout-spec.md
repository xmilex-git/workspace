# Layout and theme

These rules win over any other design choice. `skeleton.html` already has all of them: clone it and replace the data.

## Format

- Click, `→` or `Space` is next, `←` is back, `#` goes to the TOC.
- A slide with several diffs has **steps**, one visible at a time.
- Two-column **split**: left = code / diff / pseudocode, right = explanation / table / callout.
- ASCII-art matrices/tables are **forbidden inside code** → render them as HTML grid/table components.
- PC only. **1440 is a reference width, not a fixed canvas.** A smaller window or a zoom never clips content: the panel scrolls inside.

## Theme — VS Code Dark Modern

```
--bg-side:#181818;  --bg-editor:#1F1F1F;  --bg-tab:#252526;  --border:#2B2B2B;
--fg:#CCCCCC;       --muted:#858585;
--kw:#569CD6 (keyword blue);  --ctrl:#C586C0 (control purple);
--type:#4EC9B0;  --string:#CE9178;  --num:#B5CEA8;  --comment:#6A9955;  --func:#DCDCAA;  --var:#9CDCFE;
--add:#6A9955;  --del:#F14C4C;  (orange tab stripe ~ #E0913C)
--ui:  -apple-system,"Segoe UI","Apple SD Gothic Neo",system stack
--mono:"SF Mono",Menlo,Monaco,Consolas
```

- Code panel looks like a VS Code editor tab: a thin **orange 1px stripe** on top + the **file path as a right-aligned breadcrumb**.

---

## LAYOUT / SCROLL SKELETON — start from exactly this

A user zooms to read larger text. Therefore:

- Never `transform:scale` the full deck: the text would shrink.
- Never clip content. What does not fit scrolls **inside its panel**, as in a VS Code editor.

```css
html,body { height:100%; margin:0; overflow:hidden; }      /* the page/window itself never scrolls */
#deck { position:fixed; inset:0; overflow:hidden; }        /* fills the viewport; gradient lives here, one layer */
.slide { position:absolute; inset:0; display:flex; flex-direction:column;
         align-items:center; padding:40px 56px 0; }        /* a slide == the viewport */
.head { flex:0 0 auto; width:100%; max-width:1328px; margin:0 auto; } /* fixed header, never scrolls, width-capped */
.body { flex:1 1 auto; min-height:0; width:100%; max-width:1328px; margin:0 auto;
        display:flex; flex-direction:column; overflow:hidden; padding-bottom:60px; }
        /* fills remaining height but does NOT scroll itself — scrolling happens inside panels */
```

Internal-scroll panels (this is what makes zoom work):

```css
.split { display:grid; grid-template-columns:1.16fr .84fr; gap:26px;
         width:100%; height:100%; grid-template-rows:minmax(0,1fr); align-items:stretch; }
.col-left  { min-width:0; min-height:0; display:flex; flex-direction:column; }
.codepanel { flex:1 1 auto; min-height:0; display:flex; flex-direction:column; }
.code-wrap { flex:1 1 auto; min-height:0; overflow:auto; }   /* ★ the CODE BLOCK scrolls inside itself (both axes) */
.col-right { min-width:0; min-height:0; overflow:auto; }      /* right notes scroll internally when tall */
.single    { height:100%; overflow:auto; }                   /* one-column slides (TOC / flow / table) */
```

- **Set `min-height:0` on every flex or grid ancestor of a scroll container.** Without it, the child cannot shrink and is clipped. This is the most common defect.

Footer + progress bar — **always visible at any zoom**:

```css
#footer { position:fixed; left:0; right:0; bottom:0;  height:46px; z-index:50; }  /* full viewport width */
#pbar   { position:fixed; left:0; right:0; bottom:46px; z-index:51; }
```

- Make them **direct children of `<body>`**, without a transformed ancestor. Give `.body` a `padding-bottom`, and put the step dots above the footer (`bottom:54px+`).
- **Forbidden:** `width:1440 + left:50% + translateX(-50%)` (clips the right end "X/N" when zoomed). **Forbidden:** placing the footer `position:absolute` inside the scrolling area (it scrolls away).

Background gradient — no seam, no banding:

```css
#deck { background:var(--bg-editor);
  background-image:
    radial-gradient(1300px 900px at 82% -8%, rgba(86,156,214,.07), rgba(86,156,214,0) 62%),
    radial-gradient(1100px 760px at 6% 108%, rgba(197,134,192,.06), rgba(197,134,192,0) 58%); }
```

- One layer covers the viewport. **Fade with `rgba(color,0)`, never with `transparent`**: that is transparent black, and gives a grey band.

---

## Must-have details (commonly missed)

- **No blank line between diff `+/-` rows.** `pre{white-space:pre}` shows the source `\n` between `<span class="ln">` as a blank line. Use `.code-wrap pre { white-space:normal }` and `.ln { white-space:pre; display:block }`, and join the line spans in JS without a newline.
- The Korean notes of the author go into the right column. Code comments stay English.
- Inline code = light-blue pill (`<span class="inl">` / `<code>`).
- Tables = VS Code style (mono uppercase header, hover row bg, subtle borders).
- Labels (INNER/OUTER, SINGLE/PARALLEL, CLIENT/SERVER, Q1–Q4, NIT…) = pill components.

## Structure

- **Cover:** key facts (title, id, section count, modules) — VS Code Welcome-page feel.
- **Body:** each numbered section of the input md → one slide.
- **TOC:** one page with all sections; a click jumps.
- **Closing:** thanks / Q&A.

## Slide head standard

- eyebrow: `§ NN · CATEGORY` (uppercase, mono, blue)
- title: large system-UI 600 weight; `<em>` = blue emphasis
- subtitle: one-line summary
- meta (top-right): file path + line number

## Auto-derived, never hardcoded

- The footer `X / N` is `slides.length`.
- The TOC entries and the `#` jump targets are found by slide id at run time.
