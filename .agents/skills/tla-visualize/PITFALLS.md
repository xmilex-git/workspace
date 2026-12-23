# PITFALLS — the cases behind the rules

`### P<n>` holds the cases that paid for the rule marked `(P<n>)`. The rule itself is only in `SKILL.md` or a file that `SKILL.md` names.

For a new case, add one `- Case (YYYY-MM-DD):` line under its rule. For a new rule, write the rule in `SKILL.md` and its entry here in the same commit. A `Case (reason)` line gives the why of a rule.

### P1 — the container class

- Case (2026-11-10, first CBRD-27967 page): the container rule `.pele{padding:22px;overflow-x:auto}` also padded every rendered SVG; a check that counted `.pele` elements found 22 hosts, 11 of them "empty" (the SVGs themselves).

### P2 — grid columns on a phone

- Case (2026-11-10): after diagrams got `min-width:640px` under 900px, the counterexample stage's one-column grid (`1fr`) grew to 710 px and the page scrolled sideways at 390 px.

### P3 — side gutters

- Case (2026-11-10): `.tv-hero{padding:clamp(...) 0 64px}` on the `tv-wrap tv-hero` header set the side padding to 0; on a phone the headline touched the screen edge.

### P4 — fonts in nix

- Case (2026-11-10): `pkgs.google-fonts.override { fonts = [ "InterTight" ]; }` was still downloading the repository at 2.4 GB when it was stopped; Inter Tight now comes from one `fetchurl` of `ofl/intertight/InterTight[wght].ttf` at a pinned commit.

### P5 — screenshots of a section

- Case (2026-11-10): `scrollIntoView()` returned `scrollY = 0` and the `selector` screenshot of `#compare` showed the hero.
