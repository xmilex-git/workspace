# Verify with Playwright

This is a gate on the built page. A failure is a defect of page.json or the template: correct it, build again, and run every check again.

## Serve and open

Serve the parent directory on a free local port as a background job. Stop it after the checks.

```bash
cd .git_ignored_dir/tla-visualize && exec python3 -I -m http.server <port> --bind 127.0.0.1
```

Open `http://127.0.0.1:<port>/<issue>/index.html?v=<n>` with `mcp__playwright__playwright_navigate` (headless, 1440×900). Use a new `v` after each build, because the browser caches the page. Resize with `mcp__playwright__playwright_resize`.

## Checks

Run each at 1440×900 and at 390×844.

1. Every diagram host holds an SVG, and nothing widens the page:

```js
(() => { const hosts=[...document.querySelectorAll('[data-diagram],[data-step-structure],[data-step-sequence]')];
  const W=document.documentElement.clientWidth;
  const over=[...document.querySelectorAll('body *')].filter(e=>{const r=e.getBoundingClientRect(); if(!r.width) return false;
    for(let p=e.parentElement;p;p=p.parentElement) if(/(auto|scroll|hidden|clip)/.test(getComputedStyle(p).overflowX)) return false;
    return r.right>W+1;}).map(e=>e.tagName+'.'+e.className);
  return {hosts:hosts.length, empty:hosts.filter(h=>!h.querySelector('svg')).map(h=>h.id), scrollW:document.documentElement.scrollWidth, W, over}; })()
```

   Pass: `empty` and `over` are empty and `scrollW` equals `W`. A wide table or diagram scrolls inside its own panel.

2. The step control of every counterexample moves all three views. For each `.tv-cx`, set the range to 1, to the middle step and to the last, and dispatch `input` each time. Read back:
   - the `output` text,
   - the index of `.tv-steps li.on` and of `.tv-state tr.on` (both `k-1`),
   - `#fec5fb` (the path) in the structure SVG, and `#ff8709` on the `bad` step.

3. `mcp__playwright__playwright_console_logs` with `type: all`: no entry.

4. Screenshots. Save them with `savePng` under `<issue>/shots/` and read each with the Read tool.
   - At 1440×900: the hero, the compare table, one model figure, every counterexample stage, the fix pair and the bounds.
   - At 390×844: the hero and one counterexample stage.
   - Scroll with `window.scrollTo({top, behavior: 'instant'})`, then take the viewport. `scrollIntoView` returns too early, and the `selector` of the tool does not scroll.

Look in each for:

- text that is clipped or overlaps, or a diagram too small to read,
- a color outside the taxonomy: green adopted, orange current code and defects, lilac rejected, blue candidate fixes, pink the path,
- copy that breaks the tone guide.
