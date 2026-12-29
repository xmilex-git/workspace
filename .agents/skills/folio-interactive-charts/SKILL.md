---
name: folio-interactive-charts
description: >
  Specialist architecture for building Folio's 10 zero-dependency interactive SVG & CSS data
  visualizations (unit matrix morph, stacked proportion bar, paired dumbbell, dual-layer
  clip-path rotated-numeral bars, scroll-scrubbed timeline, scrollytelling stacked columns,
  crosshair heatmap, 10x10 waffle + diverging Likert, OLS regression scatter plot, and
  sparkline index table with safe CSV export). Use whenever adding or adapting interactive
  charts, tooltips, data tables, or live-refreshing visualizations in an editorial HTML page.
---

# Folio Interactive Charts — Pure SVG & CSS Visualization Architecture

이 스킬은 외부 차트 라이브러리(Chart.js, D3, ECharts 등)에 의존하지 않고 **순수 SVG + CSS 커스텀 프로퍼티 + `ResizeObserver`**만으로 10종의 출판급 인터랙티브 데이터 시각화를 구현·재사용하기 위한 설계 규칙입니다.

10개 차트 각각의 DOM/SVG 블루프린트와 수학 공식(OLS 회귀, 동적 눈금, 이중 레이어 `clip-path`)은 `references/chart-archetypes-catalog.md`를 참조하세요.

---

## 1. 공통 렌더링 원칙 (Universal Chart Engineering Rules)

1. **Zero Hardcoded Hex**: 모든 SVG `fill`, `stroke`, 패턴 색상은 반드시 `var(--violet)`, `var(--vermilion)`, `var(--magenta)`, `var(--ink)`, `var(--rule)`, `var(--neutral-data)`를 참조합니다. 테마 변경 시 재렌더링 없이 모든 차트가 즉각 대응합니다.
2. **반응형 `viewBox` + `ResizeObserver`**:
   - 컨테이너 너비를 `const w = Math.max(280, host.clientWidth || 540)`로 읽고 `svgEl.setAttribute('viewBox', \`0 0 ${w} ${h}\`)`로 매 리사이즈마다 레이아웃을 정밀 재배치합니다.
   - CSS 스케일링으로 SVG 폰트가 찌그러지지 않도록 **글자 크기는 고정(11px/13px)하고 좌표계(`viewBox`)만 너비에 맞춰 재계산**합니다.
3. **경량 헬퍼 5종 표준화**:
   - `el(tag, attrs, children)`: HTML 노드 생성 (`text` 속성은 항상 `textContent` 사용해 XSS 차단).
   - `svg(tag, attrs, children)`: `http://www.w3.org/2000/svg` 네임스페이스 노드 생성.
   - `scaleLinear(d0, d1, r0, r1)`: 선형 스케일 함수.
   - `fmt(num, decimals)`: `Intl.NumberFormat` 기반 숫자 포맷터.
   - `safeExternalUrl(raw)` & `escapeCsvCell(val)`: 외부 링크 `https:` 검증 및 CSV 수식 인젝션(`=`, `+`, `-`, `@`, `\t`, `\r`) 무력화.
4. **이중 인코딩 (Colour + Pattern / Shape)**:
   - 색상만으로 데이터를 구분하지 않습니다.
   - 예측/진행 중 막대와 와플 중간 상태는 **45° 대각선 SVG `<pattern>` 빗금**을 적용합니다.
   - 산점도 시리즈는 **원(circle), 사각형(square), 삼각형(triangle), 마름모(diamond), 빈 원(hollow)** 5종 도형으로 구분합니다.
5. **모든 차트에 `renderFigureCaption` 원시 데이터 표 부착**:
   - 모든 차트 하단에 `FIG. 0X` 라벨 + 설명 + **"원시 데이터 표 보기"** 토글 버튼을 붙이고, 동적 데이터일 때는 반드시 `getRows: () => ...` 콜백을 전달해 필터·정렬·실시간 업데이트 시 `capApi.refreshTable()`로 표도 동기화합니다.
6. **실시간 업데이트 계약 (`.refresh()` Contract)**:
   - 각 차트 렌더러는 `{ reveal?, refresh }` 객체를 반환합니다.
   - `DATA` 객체를 캐시(`const years = DATA.volume.years`)하지 말고, 항상 `layout()`과 `getRows()` 내부에서 최신 `DATA.*`를 읽어 `refresh()` 한 번으로 전체 차트와 캡션 표가 필터 상태를 유지한 채 재계산되도록 설계합니다.

---

## 2. 10종 차트 선택 가이드 (Chart Selection Matrix)

주제에 맞는 데이터 유형을 아래 10가지 아키타입 중 골라 조합하세요.

| # | 차트 아키타입 | 최적 데이터 유형 | 핵심 인터랙션 |
|---|---|---|---|
| **01** | **Unit Matrix Morph** (`renderMatrix`) | 전체 모집단(100유닛 환산)을 여러 기준(소스/상태/우선순위)으로 재분류 | 세그먼트 전환 시 100개 사각형이 새 좌표로 부드럽게 CSS `transform` 모핑 + 외부 테이블 호버 크로스 하이라이트 |
| **02** | **Proportional Stack Bar + Table** (`renderStackBar`) | 100% 합계 구성 비중 + 하위 항목 세부 표 | 막대 세그먼트 호버/포커스 툴팁 + 표 행 클릭 정렬 및 `01` 매트릭스 연동 강조 |
| **03** | **Paired Dumbbell** (`renderDumbbell`) | 기준선(과거/목표) 대비 현재 변화량 비교 | `현재순 / 변화량순 / 이름순` 3단 정렬 + 증가/감소 색상 구분(`--violet` vs `--vermilion`) |
| **04** | **Signature Rotated-Numeral Bars** (`renderRotatedBars`) | 핵심 3개 지표의 압도적 크기 비교 | 거대 `-90deg` 숫자가 막대 높이에 맞춰 이중 `clip-path`로 잉크 색이 자동 반전 + 필터 전환 시 숫자 슬라이드 교체 |
| **05** | **Scroll-Scrubbed Line + Milestone Deck** (`renderRegulation`) | 시계열 지표 추이 + 주요 사건 마일스톤 | 스크롤 진행도에 따라 선(`stroke-dashoffset`)이 그려지고, 마일스톤 핀 클릭/화살표 키로 하단 상세 카드 전환 |
| **06** | **Sticky Scrollytelling Stacked Columns** (`renderColumns`) | 3~4개 스트림의 기간별 누적량 + 내러티브 단계 해설 | 스크롤 스텝별 특정 시리즈 강조(나머지 `--neutral-data` 처리), `절대량 / 100% 비중` 토글, 시리즈 칩 토글, 진행 중 빗금 막대 |
| **07** | **Crosshair Heatmap + Threshold Slider** (`renderHeatmap`) | 행(저장소/카테고리) × 열(지표) 2차원 밀도 비교 | 열 클릭 정렬, 호버 시 십자선(행·열 외 0.35 디밍), 임계치 슬라이더 미만 셀 중립화, 2D 화살표 키 탐색 |
| **08A** | **10×10 Waffle + Rotated Counter** (`renderWaffle`) | 100건당 완료/진행/대기 3상태 비율 | 세그먼트 전환 시 100셀이 6ms 간격 웨이브로 채워지며 우측 거대 회전 숫자가 슬라이드 전환 |
| **08B** | **Diverging 5-Point Likert** (`renderLikert`) | 중립선 중심 좌(부정/주의) · 우(긍정/최적) 5단계 분포 | 중립 중앙 정렬, 좌우 순합계(%) 라벨, `기본 순서 / 긍정 높은 순` 정렬 |
| **09** | **Scatter Plot + Live OLS Regression** (`renderScatter`) | 두 연속 변수 간 상관관계 & 이상치 탐지 | 소스 도형 필터, 최소 X 슬라이더, 실시간 최소제곱법(OLS) 기울기 & `R²` 재계산, 추세선 토글, 2D 최인접 방향키 이동 |
| **10B** | **Searchable Sparkline Index Table + CSV** (`renderTable`) | 개별 레코드 전체 검색·정렬·드릴다운 | 디바운스 검색(120ms), 카테고리 필터, 인라인 미니 바 + SVG 스파크라인, 안전한 외부 링크, BOM 포함 CSV 다운로드 |

---

## 3. 공용 인터랙티브 툴팁 & 키보드 접근성 규격

### 공용 플로팅 툴팁 (`#tt`)
- 모든 차트가 DOM에 단 하나 존재하는 `<div id="tt" role="tooltip" hidden>`을 공유합니다.
- 3단 구조: `.tt-cat` (11px 메타/항목명) → `.tt-val` (20px 굵은 `tabular-nums` 핵심값) → `.tt-sub` (13px 보조 비교 맥락).
- **포인터 & 키보드 이중 트리거**:
  - 마우스: `pointerenter` / `pointermove` (커서 위치 기준 화면 우측/하단 경계 클램핑) / `pointerleave`.
  - 키보드: `focus` (요소 `getBoundingClientRect()` 중앙 상단 고정 표시) / `blur` / `Escape` 전역 숨김.

### 키보드 네비게이션 표준
- 모든 차트 데이터 포인트/막대/셀은 `tabindex="0"`(또는 히트맵 로빙 `tabindex`)과 구체적인 `aria-label`을 가집니다.
- `svgEl`에는 `role="group"` 및 `<title>`, `<desc>`를 연결(`aria-labelledby`)합니다.
- 1차원 차트(컬럼/타임라인): `ArrowLeft` / `ArrowRight`로 인접 항목 순환 포커스.
- 2차원 차트(히트맵/산점도): `ArrowUp/Down/Left/Right`로 격자 또는 벡터 투영 기반 최인접 점으로 이동.

---

## 4. 동적 축 눈금 & 오버플로 방어 규칙

라이브 데이터나 임의 도메인 데이터를 주입할 때 하드코딩된 축 범위(`80..230`, `$500bn..$2000bn`)를 그대로 두면 차트가 잘립니다. 반드시 아래 방어 로직을 적용합니다:
- **동적 Nice Step 계산**: 데이터의 `maxRaw`에 따라 `10 / 25 / 50 / 100 / 250 / 500` 단계로 `yMax = Math.ceil(maxRaw / step) * step` 산출.
- **회귀선 클램핑**: OLS 추세선의 `y0, y1`이 `yScale` 범위를 벗어나지 않도록 `Math.max(0, Math.min(yMax, y))`로 클램핑.
- **모바일 좁은 폭 대응**: `slotW < 36`이면 X축 라벨 폰트를 `10px`로 축소하거나 축약 표시하고, 테이블/히트맵은 `overflow-x: auto; overscroll-behavior-x: contain;`과 첫 열 `position: sticky; left: 0;`을 적용합니다.
