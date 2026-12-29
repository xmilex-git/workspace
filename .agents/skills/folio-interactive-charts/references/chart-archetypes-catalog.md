# Folio 10 Chart Archetypes — Technical Blueprints & Math Reference

## 1. 핵심 유틸리티 프리미티브

```js
const SVG_NS = 'http://www.w3.org/2000/svg';

function el(tag, attrs = {}, children = []) {
  const node = document.createElement(tag);
  for (const [k, v] of Object.entries(attrs)) {
    if (v === null || v === undefined) continue;
    if (k === 'text') node.textContent = v;
    else if (k === 'html') node.innerHTML = v; // 신뢰된 내부 정적 UI 마크업에만 제한 사용
    else if (k === 'class') node.className = v;
    else node.setAttribute(k, String(v));
  }
  (Array.isArray(children) ? children : [children]).forEach(c => {
    if (c === null || c === undefined) return;
    node.appendChild(typeof c === 'string' ? document.createTextNode(c) : c);
  });
  return node;
}

function svg(tag, attrs = {}, children = []) {
  const node = document.createElementNS(SVG_NS, tag);
  for (const [k, v] of Object.entries(attrs)) {
    if (v === null || v === undefined) continue;
    if (k === 'text') node.textContent = v;
    else node.setAttribute(k, String(v));
  }
  (Array.isArray(children) ? children : [children]).forEach(c => {
    if (c) node.appendChild(c);
  });
  return node;
}

function scaleLinear(d0, d1, r0, r1) {
  const span = d1 - d0 || 1;
  return (x) => r0 + ((x - d0) / span) * (r1 - r0);
}

function safeExternalUrl(raw) {
  if (!raw || typeof raw !== 'string') return null;
  try {
    const u = new URL(raw);
    return (u.protocol === 'https:' || u.protocol === 'http:') ? u.href : null;
  } catch { return null; }
}

function escapeCsvCell(val) {
  const s = String(val ?? '');
  const safe = /^[=+\-@\t\r]/.test(s) ? "'" + s : s;
  return '"' + safe.replace(/"/g, '""') + '"';
}
```

---

## 2. 시그니처 차트 04/10A: 이중 레이어 `clip-path` 회전 숫자 막대 (`renderRotatedBars`)

Folio의 가장 상징적인 시각 요소입니다. 거대한 `-90deg` 회전 숫자가 종이(`--paper`)와 색 막대(`--violet` 등)의 경계를 가로지를 때, **막대 바깥 부분은 `--ink`로, 막대 안쪽 부분은 `--on-violet`으로 정확하게 잘려 반전**됩니다.

### 구현 원리
1. 각 막대(`.rot-bar-btn`) 안에 동일한 숫자를 **2개 레이어**로 겹쳐 배치합니다:
   - **하단 레이어** (`.rot-num-anchor`, `z-index: 3`, `color: var(--ink)`): 종이 위에 보이는 숫자.
   - **상단 클립 레이어** (`.rot-bar-clip`, `z-index: 4`, `color: var(--on-violet)`):
     ```css
     .rot-bar-clip {
       position: absolute;
       inset: 0;
       pointer-events: none;
       z-index: 4;
       clip-path: inset(calc((1 - var(--bar-ratio, 0)) * 100%) 0 0 0);
       transition: clip-path var(--d-3) var(--ease-in-out);
     }
     ```
2. 막대 채우기(`.rot-bar-fill`)는 `transform: scaleY(ratio)`로 올라가고, 동시에 클립 레이어에 `--bar-ratio: ratio`를 설정합니다.
3. 두 속성이 **동일한 `--d-3 (600ms)` + `--ease-in-out`**으로 동기화되어 막대가 차오르는 경계선을 따라 숫자 잉크 색이 면도날처럼 깔끔하게 반전됩니다.
4. 필터 전환 시 기존 숫자에는 `.is-exiting` (`rotate(-90deg) translateX(36px); opacity: 0`), 새 숫자에는 `.is-entering` (`rotate(-90deg) translateX(-36px)`) → 강제 리플로우(`void fresh.offsetWidth`) → `.is-active` 클래스를 부여해 부드러운 수직 슬라이드 전환을 만듭니다.

---

## 3. 차트 01: 100-유닛 매트릭스 모핑 (`renderMatrix`)

- 100개의 `<rect class="matrix-sq">`를 DOM에 한 번만 생성합니다.
- 그룹 기준(`All`, `Source`, `Status`, `Priority`)이 바뀔 때 DOM을 파괴하지 않고, 각 사각형의 새로운 `(x, y)` 좌표를 계산해 `rect.style.transform = \`translate(${nx}px, ${ny}px)\``와 `fill`만 업데이트합니다.
- CSS `transition: transform var(--d-3) var(--ease-in-out), fill var(--d-2) var(--ease-std)` 덕분에 100개 유닛이 물리적으로 재배열되는 모핑 효과가 자연스럽게 연출됩니다.
- 전체 건수가 100이 아니더라도 `100`유닛 정규화(최대 잔여법 / Largest Remainder Method)로 총합이 항상 100칸이 되도록 맞추면 시각적 안정성이 깨지지 않습니다.

---

## 4. 차트 05: 스크롤 스크러빙 선 + 마일스톤 타임라인 (`renderRegulation`)

- SVG `<path>`의 총 길이를 `const len = path.getTotalLength()`로 구하고 `stroke-dasharray: len`을 설정합니다.
- 전역 단일 rAF 스크롤 루프에서 섹션 뷰포트 진행률 `p ∈ [0, 1]`을 계산해 `path.style.strokeDashoffset = (1 - p) * len`으로 실시간 스크러빙합니다.
- 마일스톤 핀은 수직 가이드라인 + `10×10` 정사각 마커(`선택 시 --vermilion`, `기본 --ink`) + `24px` 투명 터치 히트 영역으로 구성합니다.
- 좁은 모바일 화면(`< 520px`)에서는 SVG 라벨 겹침을 막기 위해 리스트형 `.tl-mobile-list` 버튼으로 자동 전환합니다.

---

## 5. 차트 06: 45° 빗금 `<pattern>` + 스티키 스크롤리텔링 (`renderColumns`)

```js
// 진행 중 / 예측 막대용 45도 대각선 SVG 패턴
const pat = svg('pattern', {
  id: `hatch-vol-${s.key}`,
  width: 6, height: 6,
  patternUnits: 'userSpaceOnUse',
  patternTransform: 'rotate(45)'
});
pat.appendChild(svg('rect', { width: 6, height: 6, fill: 'var(--paper)' }));
pat.appendChild(svg('line', { x1: 0, y1: 0, x2: 0, y2: 6, stroke: s.color, 'stroke-width': 2 }));
```
- 데스크톱에서는 좌측 내러티브 스텝(`.scrolly-step`, `min-height: 44svh`)에 `IntersectionObserver({ rootMargin: '-50% 0px -50% 0px' })`를 걸고, 우측 차트 컨테이너에 `position: sticky; top: 72px;`를 줍니다.
- 활성 스텝에 해당하지 않는 시리즈 막대는 `var(--neutral-data)`로 톤다운해 시선을 집중시킵니다.
- 모바일(`< 768px` 또는 낮은 뷰포트)에서는 `.scrolly-mobile-tabs` 세그먼트 탭으로 전환해 스크롤 피로를 없앱니다.

---

## 6. 차트 09: 클라이언트 실시간 최소제곱법(OLS) 회귀 & 2D 방향키 탐색 (`renderScatter`)

### OLS 수학 계산
```js
function computeOLS(pts) {
  const n = pts.length;
  if (n < 2) return null;
  let sx = 0, sy = 0, sxx = 0, sxy = 0;
  pts.forEach(p => {
    sx += p.score; sy += p.bps;
    sxx += p.score * p.score;
    sxy += p.score * p.bps;
  });
  const mx = sx / n, my = sy / n;
  const den = sxx - n * mx * mx;
  if (Math.abs(den) < 1e-9) return null;
  const slope = (sxy - n * mx * my) / den;
  const intercept = my - slope * mx;
  let ssRes = 0, ssTot = 0;
  pts.forEach(p => {
    const pred = slope * p.score + intercept;
    ssRes += (p.bps - pred) ** 2;
    ssTot += (p.bps - my) ** 2;
  });
  const r2 = ssTot > 0 ? 1 - ssRes / ssTot : 1;
  return { slope, intercept, r2 };
}
```

### 산점도 2D 방향키 최인접 점 탐색
- 방향 벡터 `(dirX, dirY)`에 대해 후보 점과의 차이 `(dx, dy)`의 내적 `proj = dx*dirX + dy*dirY > 1`인 점만 필터링하고, 수직 오차에 가중치를 둔 거리 `dist = proj + Math.abs(dx*dirY - dy*dirX) * 1.8`이 최소인 점으로 포커스를 이동합니다.

---

## 7. 차트 10B: 인라인 스파크라인 & 안전 CSV 내보내기 (`renderTable`)

- **인라인 스파크라인**: `96×24px` SVG 안에 `<polyline stroke="var(--violet)" stroke-width="1.5">` + 마지막 값 `<circle r="2.5">`.
- **인라인 진행 바**: `56×4px` 트랙(`--neutral-data`) + 채우기(`--violet`) + 우측 정렬 `tabular-nums` 숫자.
- **안전한 CSV 다운로드**:
  - 한글 깨짐 방지를 위해 UTF-8 BOM(`'\uFEFF'`)을 맨 앞에 붙입니다.
  - 모든 셀을 `escapeCsvCell()`로 감싸 Excel/Sheets 수식 인젝션을 방지합니다.
  - 다운로드 후 `setTimeout(() => URL.revokeObjectURL(url), 1000)`으로 메모리 누수를 방지합니다.
