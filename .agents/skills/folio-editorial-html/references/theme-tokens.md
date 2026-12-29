# Folio 7-Theme WCAG 2.2 AA Token Reference

모든 Folio HTML 페이지는 아래의 단일 진실 원천(Single Source of Truth) 테마 블록과 FOUC 방지 스크립트를 `<head>`에 포함합니다. 각 테마의 34개 색상 쌍은 텍스트 `>= 4.5:1`, 그래픽/UI `>= 3.0:1` WCAG 2.2 AA 대비 기준을 충족하도록 설계되었습니다.

## 1. FOUC 방지 `<head>` 부트스트랩 스크립트

`<style>` 태그보다 먼저 `<head>` 상단에 배치합니다.

```html
<script>
  (function () {
    var ids = ['lavender-press','newsprint','night-edition','gazette-mono','swiss-poster','forest-ochre','riso-pastel'];
    var t = 'lavender-press';
    try {
      var s = localStorage.getItem('folio.theme.v1');
      if (ids.indexOf(s) > -1) t = s;
    } catch (e) {}
    document.documentElement.setAttribute('data-theme', t);
  })();
</script>
```

## 2. 파생 토큰 & 공통 스케일 (`:root`)

```css
:root {
  /* Derived theme-agnostic tokens */
  --band-hairline: color-mix(in srgb, var(--white) 45%, transparent);
  --band-rule: color-mix(in srgb, var(--white) 25%, transparent);
  --band-progress: color-mix(in srgb, var(--white) 60%, transparent);
  --grid-line: color-mix(in srgb, var(--violet) 15%, transparent);
  --scrim: color-mix(in srgb, var(--ink) 38%, transparent);
  color-scheme: light;

  /* Type families */
  --font-sans: "Geist", "Pretendard Variable", "Pretendard", "Inter", "Helvetica Neue", Arial, system-ui, sans-serif;
  --font-mono: "Geist Mono", ui-monospace, SFMono-Regular, Menlo, monospace;

  /* Fluid type scale */
  --t-numeral: clamp(96px, 13vw, 232px);
  --t-display: clamp(44px, 5.2vw, 84px);
  --t-h2: clamp(32px, 3.4vw, 54px);
  --t-kpi: clamp(44px, 4.6vw, 76px);
  --t-h3: 24px;
  --t-lede: clamp(18px, 1.5vw, 21px);
  --t-body: 15px;
  --t-label: 13px;
  --t-micro: 11px;

  /* 8pt spacing scale */
  --s-1: 4px;
  --s-2: 8px;
  --s-3: 16px;
  --s-4: 24px;
  --s-5: 32px;
  --s-6: 48px;
  --s-7: 64px;
  --s-8: 96px;
  --s-9: 128px;
  --s-10: 192px;

  /* Grid */
  --gutter: 24px;
  --outer-margin: clamp(20px, 4vw, 64px);
  --container-max: 1440px;

  /* Motion */
  --ease-out: cubic-bezier(0.2, 0, 0, 1);
  --ease-in-out: cubic-bezier(0.7, 0, 0.2, 1);
  --ease-std: cubic-bezier(0.4, 0, 0.2, 1);
  --d-1: 120ms;
  --d-2: 240ms;
  --d-3: 600ms;
  --d-4: 900ms;
  --d-5: 1200ms;
}

:root[data-theme="night-edition"] {
  --scrim: color-mix(in srgb, #000000 62%, transparent);
  color-scheme: dark;
}
```

## 3. 7개 테마 전체 색상 토큰 블록

`[data-swatch="..."]`를 함께 선언함으로써 컨트롤 패널 내 테마 미리보기 스와치가 별도 JS 색상 하드코딩 없이 동일한 CSS 변수로 자동 렌더링됩니다.

```css
/* 1. Lavender Press (House Default) */
:root,
:root[data-theme="lavender-press"],
[data-swatch="lavender-press"] {
  --paper: #E8E6EF;        --paper-raised: #F4F3F8;
  --ink: #121116;          --ink-2: #4A4752;        --ink-3: #625F6B;
  --rule: #B8B4C4;         --band: #6C50F6;         --white: #FFFFFF;
  --violet: #7C63FF;       --violet-ink: #5A3BE6;
  --vermilion: #E2492C;    --vermilion-ink: #B5321A;
  --magenta: #C04BD9;
  --on-violet: #121116;    --on-vermilion: #121116; --on-magenta: #121116;
  --violet-100: #E4DFFC;   --violet-200: #C9BEFB;   --violet-300: #A797FC;
  --violet-400: #7C63FF;   --violet-500: #5A3BE6;   --violet-600: #3A22A8;
  --vermilion-tint: #F2A391; --violet-tint: #B9ABFB; --neutral-data: #CFCBD9;
}

/* 2. Newsprint */
:root[data-theme="newsprint"],
[data-swatch="newsprint"] {
  --paper: #F0EADB;        --paper-raised: #F8F4EA;
  --ink: #1A1714;          --ink-2: #4A4239;        --ink-3: #655B4F;
  --rule: #C9BEA9;         --band: #1A1714;         --white: #F0EADB;
  --violet: #2C4F8C;       --violet-ink: #2C4F8C;
  --vermilion: #B23A1E;    --vermilion-ink: #9E3219;
  --magenta: #8C6A1C;
  --on-violet: #F8F4EA;    --on-vermilion: #F8F4EA; --on-magenta: #F8F4EA;
  --violet-100: #E4E3E0;   --violet-200: #C3CAD6;   --violet-300: #94A5C0;
  --violet-400: #6D84AC;   --violet-500: #2C4F8C;   --violet-600: #1B2F57;
  --vermilion-tint: #E6AE9C; --violet-tint: #A9B8D2; --neutral-data: #D6CDBB;
}

/* 3. Night Edition (Dark) */
:root[data-theme="night-edition"],
[data-swatch="night-edition"] {
  --paper: #121318;        --paper-raised: #1C1E25;
  --ink: #ECEAF2;          --ink-2: #B9B6C4;        --ink-3: #9893A3;
  --rule: #3A3C47;         --band: #F2B84B;         --white: #121318;
  --violet: #8FA2FF;       --violet-ink: #A9B6FF;
  --vermilion: #FF7A59;    --vermilion-ink: #FF8F73;
  --magenta: #E58AF0;
  --on-violet: #121318;    --on-vermilion: #121318; --on-magenta: #121318;
  --violet-100: #1E2133;   --violet-200: #283063;   --violet-300: #33408A;
  --violet-400: #3F52A8;   --violet-500: #8FA2FF;   --violet-600: #C7D0FF;
  --vermilion-tint: #6B3A30; --violet-tint: #3B437A; --neutral-data: #3A3C47;
}

/* 4. Gazette Mono */
:root[data-theme="gazette-mono"],
[data-swatch="gazette-mono"] {
  --paper: #FFFFFF;        --paper-raised: #F4F4F4;
  --ink: #0A0A0A;          --ink-2: #3D3D3D;        --ink-3: #595959;
  --rule: #BDBDBD;         --band: #0A0A0A;         --white: #FFFFFF;
  --violet: #4A4A4A;       --violet-ink: #0A0A0A;
  --vermilion: #8C8C8C;    --vermilion-ink: #4A4A4A;
  --magenta: #6B6B6B;
  --on-violet: #FFFFFF;    --on-vermilion: #0A0A0A; --on-magenta: #FFFFFF;
  --violet-100: #F0F0F0;   --violet-200: #D6D6D6;   --violet-300: #B3B3B3;
  --violet-400: #8C8C8C;   --violet-500: #4A4A4A;   --violet-600: #1F1F1F;
  --vermilion-tint: #CFCFCF; --violet-tint: #A6A6A6; --neutral-data: #E0E0E0;
}

/* 5. Swiss Poster */
:root[data-theme="swiss-poster"],
[data-swatch="swiss-poster"] {
  --paper: #F3F1EC;        --paper-raised: #FBFAF7;
  --ink: #111111;          --ink-2: #3F3F3F;        --ink-3: #5E5E5E;
  --rule: #C4C1BA;         --band: #D7141A;         --white: #FFFFFF;
  --violet: #D7141A;       --violet-ink: #B5101A;
  --vermilion: #1E4FD6;    --vermilion-ink: #1A44B8;
  --magenta: #808080;
  --on-violet: #FFFFFF;    --on-vermilion: #FFFFFF; --on-magenta: #111111;
  --violet-100: #F6E3DF;   --violet-200: #F0BDB5;   --violet-300: #E88A7F;
  --violet-400: #E0564C;   --violet-500: #C21218;   --violet-600: #7E0B10;
  --vermilion-tint: #B5C6F2; --violet-tint: #EFA49C; --neutral-data: #D9D6CF;
}

/* 6. Forest & Ochre */
:root[data-theme="forest-ochre"],
[data-swatch="forest-ochre"] {
  --paper: #EAE6D6;        --paper-raised: #F4F1E6;
  --ink: #18201A;          --ink-2: #3F4A40;        --ink-3: #58625A;
  --rule: #BDB89F;         --band: #24432E;         --white: #F4F1E6;
  --violet: #3B7A4B;       --violet-ink: #2C6339;
  --vermilion: #8F5B06;    --vermilion-ink: #835406;
  --magenta: #A5432A;
  --on-violet: #F4F1E6;    --on-vermilion: #F4F1E6; --on-magenta: #F4F1E6;
  --violet-100: #E3E5D3;   --violet-200: #C3D3B6;   --violet-300: #9DBB92;
  --violet-400: #76A06F;   --violet-500: #2F6A3F;   --violet-600: #1B3F26;
  --vermilion-tint: #E2C48B; --violet-tint: #A9C6A3; --neutral-data: #D3CDB6;
}

/* 7. Riso Pastel */
:root[data-theme="riso-pastel"],
[data-swatch="riso-pastel"] {
  --paper: #F7F2E8;        --paper-raised: #FDFAF4;
  --ink: #22203A;          --ink-2: #4C4864;        --ink-3: #625E7A;
  --rule: #D9CFE0;         --band: #D6246E;         --white: #FFFFFF;
  --violet: #0074BE;       --violet-ink: #005E9C;
  --vermilion: #D6246E;    --vermilion-ink: #B01A58;
  --magenta: #007F78;
  --on-violet: #FFFFFF;    --on-vermilion: #FFFFFF; --on-magenta: #FFFFFF;
  --violet-100: #EAF1F7;   --violet-200: #CFE3F2;   --violet-300: #A6CDEB;
  --violet-400: #6FB0E0;   --violet-500: #0067A8;   --violet-600: #00446F;
  --vermilion-tint: #F7B6CF; --violet-tint: #B5D8F2; --neutral-data: #E3DCEB;
}
```

## 4. 토큰 역할 매핑 가이드

| 토큰 | 정확한 역할 | 오용 주의 |
|---|---|---|
| `--paper` / `--paper-raised` | 기본 지면 / 툴팁·테이블 헤더·드로어 배경 | 카드에 배경+그림자 남발 금지 |
| `--ink` / `--ink-2` / `--ink-3` | 헤드라인·강한 룰 / 본문 / 메타·축 라벨 | 본문에 `--ink-3` 사용 금지 (가독성 저하) |
| `--violet` / `--violet-ink` | Series A 도형 채우기 / 종이 위 강조 텍스트·포커스 링 | 텍스트에는 항상 `--violet-ink` |
| `--vermilion` / `--vermilion-ink` | Series B 도형 채우기 / 종이 위 경고·대비 텍스트 | 텍스트에는 항상 `--vermilion-ink` |
| `--on-violet` / `--on-vermilion` / `--on-magenta` | 각 시리즈 색 막대 위에 올라가는 텍스트/회전 숫자 색 | 테마마다 흑/백이 달라지므로 고정색 금지 |
| `--violet-100` ~ `--violet-600` | 히트맵 6단계 순차 계조 (`100~400`은 `--ink`, `500~600`은 `--white` 텍스트) | Night Edition에서도 자동 대비 유지 |
| `--vermilion-tint` / `--violet-tint` / `--neutral-data` | 리커트 중간 단계, 비활성/필터 제외 점, 트랙 배경 | 강조 데이터에 사용 금지 |
