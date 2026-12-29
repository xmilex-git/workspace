---
name: folio-editorial-html
description: >
  Master design system and architectural constitution for creating Folio-style interactive
  editorial HTML pages, data-journalism reports, scrollytelling articles, and live dashboards.
  Use whenever building or restyling an HTML page that should inherit the Swiss editorial
  print-spread aesthetic, Geist typographic hierarchy, 7 WCAG 2.2 AA colour themes, zero-radius
  hairline grid geometry, interactive SVG visualizations, and editorial copywriting discipline.
---

# Folio Editorial Interactive HTML — Master Constitution

이 스킬은 **Folio 에디토리얼 데이터 저널리즘 HTML 형식**을 어떤 도메인(엔지니어링 대시보드, 리서치 리포트, 제품 분석, 포트폴리오, 인터랙티브 스토리텔링)에서도 미학적·기능적 타협 없이 100% 재사용하기 위한 마스터 규범입니다.

차트 구현 상세는 `folio-interactive-charts` 스킬을, 모션·스크롤·실시간 업데이트 안무는 `folio-motion-interaction` 스킬을 함께 참조합니다.

---

## 1. 핵심 미학적 가치 (Aesthetic Philosophy)

Folio의 정체성은 **"스위스 국제 타이포그래피 양식(Swiss International Typographic Style) × 고급 인쇄 정기간행물 스프레드(Editorial Print Spread) × 정밀 계측 인터랙티브 그래픽"**입니다.

### 5대 미학적 원칙
1. **인쇄물 같은 촉감과 여백 (Paper & Ink Tactility)**
   - 순백(`#FFFFFF`) 일변도를 피하고, 종이 질감이 느껴지는 배경(`--paper`, 예: `#E8E6EF` 라벤더 스톡 / `#F0EADB` 뉴스프린트)과 얇게 한 톤 올라온 지면(`--paper-raised`)으로 위계를 만듭니다.
   - 정보의 경계는 그림자나 둥근 카드 박스가 아니라 **1px 잉크 룰(`--ink`)과 헤어라인(`--rule`)**으로만 구분합니다.
2. **숫자가 곧 그래픽 (Numerals as Architecture)**
   - 거대한 KPI 수치, `-90deg` 회전된 특대형 숫자(`clamp(96px, 13vw, 232px)`), 그리고 표의 모든 수치는 장식이 아니라 **레이아웃의 구조물**입니다.
   - 모든 숫자에는 예외 없이 `font-variant-numeric: lining-nums tabular-nums;`를 적용해 업데이트나 카운트업 시 숫자가 좌우로 떨리지 않게 합니다.
3. **절제된 직각 기하학 (Zero-Radius Precision)**
   - 버튼, 탭, 툴팁, 입력창, 테이블, 사이드바 드로어, 차트 막대까지 **모든 UI 컨테이너는 `border-radius: 0`**입니다.
   - 원형(`border-radius: 50%`)은 오직 **헤더 페이저의 활성 인디케이터, 산점도 점(dot), 라이브 상태 펄스 점, 테마 글리프**에만 극도로 제한적으로 허용합니다.
4. **의미 기반 3원색 데이터 시그널 (Semantic Data Ink)**
   - 한 화면에 무지개색 팔레트를 남발하지 않습니다.
   - 데이터 시리즈는 **Series A (`--violet`, 주력/긍정)**, **Series B (`--vermilion`, 경고/대비/강조)**, **Series C (`--magenta`, 보조)** + **중립(`--neutral-data`)**의 3+1 체계로 통제합니다.
   - 색맹·흑백 인쇄 환경에서도 읽히도록 **45° 대각선 빗금 패턴(hatch)**과 **도형 변별(원/사각/삼각/마름모/빈 원)**을 반드시 병행합니다.
5. **정보 밀도와 호흡의 균형 (Book-Spread Rhythm)**
   - 데스크톱(`>= 1024px`)에서는 각 섹션(`.spread`)이 책의 펼친 양면(좌 6컬럼 / 우 6컬럼)처럼 동작하며 중앙에 1px **책등선(Centre Spine)**이 관통합니다.
   - 본문과 차트를 좁은 카드에 가두지 않고, **한쪽 면은 편집 텍스트(헤드라인 + 2단 본문 + 키 스탯), 반대쪽 면은 대형 인터랙티브 그래픽**으로 배치하고 섹션마다 좌/우를 교차해 시선 리듬을 유지합니다.

### 절대 금지 사항 (Anti-Slop Hard Bans)
- **금지**: `box-shadow`로 카드 띄우기 (예외: 모바일 sticky 컬럼 경계용 `1px 0 0 var(--rule)` 1px 라인만 허용).
- **금지**: 그라데이션 배경(`linear-gradient` 배경 장식), 글래스모피즘(`backdrop-filter: blur`), 네온 글로우.
- **금지**: 둥근 알약형 배지(`border-radius: 9999px` pill tag) 남발.
- **금지**: 차트 위에 떠다니는 중복 범례 박스나 불필요한 장식 이모지.
- **금지**: Chart.js / Highcharts / Recharts 등 무거운 외부 차트 라이브러리 임의 삽입 (Folio는 100% 자체 SVG/CSS 렌더링으로 테마 토큰·접근성·모션을 완벽 제어함).
- **금지**: 대비가 부족한 연회색 텍스트 (모든 텍스트 `>= 4.5:1`, UI/그래픽 `>= 3.0:1` WCAG 2.2 AA 준수).

---

## 2. 타이포그래피 & 글꼴 시스템 (Typography & Fonts)

### 글꼴 스택 (Font Pairing)
- **영문/숫자 주력**: `Geist` (Variable Weight `300..700`) — 기하학적이면서 스위스 네오그로테스크의 정밀함과 뛰어난 숫자 가독성(`tabular-nums`)을 제공.
- **모노스페이스/메타**: `Geist Mono` (`400`, `500`) — 티켓 키, 날짜, 타임스탬프, FIG 번호, 콜백 URL, 상태 코드에 사용.
- **한국어(CJK) 사용 시 권장 페어링**:
  - `Geist`를 맨 앞에 두어 영문·숫자는 Geist로 렌더하고, 한글 폴백으로 `"Pretendard Variable", "Pretendard", "Apple SD Gothic Neo", "Noto Sans KR"`을 배치합니다.
  - 한국어는 영문보다 자간과 행간이 촘촘해 보일 수 있으므로, 한글 헤드라인은 `word-break: keep-all;`을 적용해 어절이 중간에 끊기지 않게 보호합니다.

```html
<link rel="preconnect" href="https://fonts.googleapis.com">
<link rel="preconnect" href="https://fonts.gstatic.com" crossorigin>
<link href="https://fonts.googleapis.com/css2?family=Geist:wght@300..700&family=Geist+Mono:wght@400;500&display=swap" rel="stylesheet">
```

```css
:root {
  --font-sans: "Geist", "Pretendard Variable", "Pretendard", "Inter", "Helvetica Neue", Arial, system-ui, sans-serif;
  --font-mono: "Geist Mono", ui-monospace, SFMono-Regular, Menlo, monospace;
}
```

### 유동 타입 스케일 (Fluid Type Scale)
| 토큰 | 크기 | 웨이트 | 행간 | 자간 | 용도 |
|---|---|---|---|---|---|
| `--t-numeral` | `clamp(96px, 13vw, 232px)` | `400` | `0.78` | `-0.045em` | `-90deg` 회전 대형 배경 수치 (Section 04, 08, 10) |
| `--t-display` | `clamp(44px, 5.2vw, 84px)` | `430` | `1.00` | `-0.035em` | 히어로 메인 타이틀 (`h1.headline-display`) |
| `--t-h2` | `clamp(32px, 3.4vw, 54px)` | `430` | `1.06` | `-0.028em` | 각 스프레드 섹션 제목 (`h2.headline-h2`, `max-width: 17ch`) |
| `--t-kpi` | `clamp(44px, 4.6vw, 76px)` | `400` | `1.00` | `-0.035em` | 4단 KPI 스트립, 리드 통계 숫자 |
| `--t-h3` | `24px` | `500` | `1.20` | `-0.015em` | 차트 서브헤딩, 타임라인 제목, 스크롤리텔링 스텝 제목 |
| `--t-lede` | `clamp(18px, 1.5vw, 21px)` | `400` | `1.40` | `-0.01em` | 히어로 도입문 (`max-width: 44ch`) |
| `--t-body` | `15px` (`>=1280px`: `16px`) | `400` | `1.55` | `0` | 2단 신문 본문 (`.body-cols`, 컬럼당 `max-width: 42ch`) |
| `--t-label` | `13px` | `500` | `1.35` | `0` | 캡션, 버튼, 테이블 셀, 축 라벨 |
| `--t-micro` | `11px` | `500` | `1.30` | `0.02em~0.06em` | 키커, 러닝 헤드, `FIG. 01`, 모노 메타 |

### 숫자 & 텍스트 보호 규칙
- `.num`, `.kpi-num`, `.band-folio`, `.pager-link`, `.tt-val`, `svg text`, `td.is-num`: 반드시 `font-variant-numeric: lining-nums tabular-nums; font-feature-settings: "ss01" 0;`.
- 헤드라인은 `text-wrap: balance;`, 본문/리드는 `text-wrap: pretty;`.
- 한글 페이지의 경우 `.headline-display`, `.headline-h2`, `.lede`, `.body-cols`에 `word-break: keep-all;` 권장.

---

## 3. 페이지 구조 & 12컬럼 스프레드 그리드 (Layout Architecture)

세부 CSS와 카피라이팅 규칙은 `references/layout-typography-copy.md`를 참조하세요.

### 전체 골격 (Document Skeleton)
1. **고정 상단 헤더 밴드 (`.band`, 높이 `40px`, `z-index: 200`)**
   - 좌측: 섹션 번호 (`01 / 10`), 동적 러닝 헤드 (스크롤에 따라 크로스페이드), 데스크톱(`>=1280px`) 로고타입.
   - 우측: 10개 섹션 숫자 페이저 (`.pager-circle` 원형 슬라이딩 인디케이터), 모바일 드롭다운 페이저, 선택적 라이브 상태 버튼, **Control Panel 버튼** (`<dialog id="themePanel">` 열기).
   - 최하단: `2px` 스크롤 진행선 (`.scroll-progress`, `transform: scaleX(p)`).
2. **12컬럼 그리드 오버레이 (`#gridOverlay`)**
   - 키보드 `G` 단축키로 토글되는 스위스 12컬럼 검증 가이드라인.
3. **히어로 스프레드 (`#s01`)**
   - 상단 마스트헤드(로고타입 + 메타/CTA), 좌측 6컬럼(키커 + 3줄 마스크 리빌 `h1` + 굵은 1px 룰 + 리드 + 컨트롤), 우측 6컬럼(히어로 인터랙티브 유닛 매트릭스 SVG), 하단 전체 12컬럼 **4단 KPI 스트립**, 선택적 라이브 피드 스트립.
4. **본문 양면 스프레드 (`#s02` ~ `#s10`, `.spread.spread--spined`)**
   - 최대 너비 `1440px`, 외곽 여백 `clamp(20px, 4vw, 64px)`, 거터 `24px` (모바일 `16px`).
   - 8pt 간격 체계: `--s-1: 4px` ~ `--s-10: 192px`.
   - 데스크톱에서는 좌(`.page-left`: 1/7) / 우(`.page-right`: 7/13) 교차 배치 + 중앙 책등선.
   - 모바일(`< 1024px`)에서는 차트가 좌측에 있더라도 `.page-headline-first`에 `order: -1`을 부여해 **항상 헤드라인과 맥락을 먼저 읽고 차트를 보도록** 배치합니다.
5. **콜로폰 푸터 (`.colophon`)**
   - 4단 그리드: 로고타입 & 부제 / 아키텍처·데이터 출처 / 접근성·테마 안내 / 사용 가이드 + 맨 위로 링크.
6. **슬라이드오버 컨트롤 패널 (`<dialog id="themePanel">`)**
   - 네이티브 `<dialog>` 기반(`showModal()`), 우측 `400px`(모바일 `100vw`), 7종 테마 스와치 라디오 리스트 + 도메인 전용 설정(연동/필터/동기화).
7. **공용 플로팅 툴팁 (`#tt`)**
   - 포인터와 키보드 포커스를 모두 지원하는 단일 고정 툴팁 (`.tt-cat` / `.tt-val` / `.tt-sub`).

---

## 4. 7종 WCAG 2.2 AA 테마 시스템 (Theme Architecture)

전체 7개 테마의 34개 토큰 블록과 FOUC 방지 스크립트는 `references/theme-tokens.md`에 수록되어 있습니다.

### 7개 공식 에디션
1. **Lavender Press** (기본): 라벤더 지면 `#E8E6EF` + 바이올렛 마스트헤드 `#6C50F6` + 버밀리온 시그널 `#E2492C`
2. **Newsprint**: 따뜻한 미코팅 신문지 `#F0EADB` + 블랙 마스트헤드 `#1A1714` + 코발트 & 브릭 잉크
3. **Night Edition** (다크): 차콜 지면 `#121318` + 앰버 마스트헤드 `#F2B84B` (이때 `--white`는 마스트헤드 위 글자색이므로 `#121318`로 반전됨!)
4. **Gazette Mono**: 순백 `#FFFFFF` + 흑백 그레이스케일 계조만으로 데이터 표현
5. **Swiss Poster**: 인터내셔널 스타일 레드 `#D7141A` + 블랙 + 코발트 대위법
6. **Forest & Ochre**: 오트밀 지면 `#EAE6D6` + 딥 포레스트 그린 + 황토/러스트
7. **Riso Pastel**: 크림 지면 `#F7F2E8` + 형광 핑크/미디엄 블루 2드럼 리소그래프

### 테마 설계 필수 수칙
- **JS 안에 HEX 색상을 절대 하드코딩하지 않습니다.** SVG `fill`/`stroke`와 HTML 인라인 스타일 모두 `var(--violet)`, `var(--vermilion)`, `var(--ink)` 등 CSS 변수만 참조해야 테마 전환 시 10종 차트가 즉시 완벽하게 바뀝니다.
- `--white`는 "흰색"이 아니라 **"헤더 밴드 및 진한 히트맵 셀(`500~600`) 위의 전경색"**이라는 의미 토큰입니다.
- `--vermilion`을 종이(`--paper`) 위 텍스트로 쓸 때는 대비 확보를 위해 반드시 `--vermilion-ink`를 사용합니다.
- `<head>` 최상단(CSS 파싱 전)에 동기 인라인 스크립트를 넣어 `localStorage`에서 테마를 복원해 화면 깜빡임(FOUC)을 차단합니다.

---

## 5. 콘텐츠 구성 & 에디토리얼 카피라이팅 규칙 (Content & Copy)

새 HTML 페이지를 기획할 때 아래 콘텐츠 구조를 반드시 설계하세요:

1. **서사 아크(Narrative Arc) 10단계 템플릿** (주제에 맞게 섹션 수를 4~10개로 조절 가능)
   - `01 Overview`: 전체 모집단 구조(유닛 매트릭스) + 핵심 KPI 4종
   - `02 Composition`: 구성 비율(스택 바) + 세부 분류 표
   - `03 Shift / Delta`: 이전 대비 변화량(덤벨 차트)
   - `04 Magnitude`: 핵심 비중 3강(거대 회전 숫자 바)
   - `05 Chronology`: 시계열 추이 + 마일스톤 타임라인
   - `06 Deep-Dive Story`: 3단계 스크롤리텔링 누적 컬럼 차트
   - `07 Matrix Density`: 교차 차원 히트맵 (행 × 열 밀도)
   - `08 Quality & Health`: 100분율 와플 + 5단계 분기형 리커트
   - `09 Correlation`: 두 변수 간 상관관계 산점도 + OLS 회귀선
   - `10 Index & Export`: 요약 3단 바 + 검색·정렬·CSV 내보내기 통합 인덱스 테이블
2. **에디토리얼 텍스트 분량 규칙**
   - **키커 (`.kicker`)**: `02 — Category Name` (짧은 영문/한글 섹션 식별자)
   - **헤드라인 (`.headline-h2`)**: 정확히 **2~3줄**로 의도적 줄바꿈(`<span class="line"><span class="line-inner">...</span></span>`), 줄당 5~14자 내외로 짧고 강렬한 선언문 형태.
   - **2단 본문 (`.body-cols`)**: 좌우 각 2문단, 문단당 2~3문장(`max-width: 42ch`). 한쪽 컬럼은 "무엇이 보이는가(데이터 해석)", 다른 컬럼은 "어떻게 조작하는가(인터랙션 안내 또는 인사이트)"로 역할을 나눕니다.
   - **그림 캡션 (`FIG. 0X`)**: 모든 차트 하단에 1px 룰 위 `FIG.` 번호 + 한 줄 설명 + **"원시 데이터 표 보기"** 토글 버튼을 제공합니다.

---

## 6. 새 Folio HTML 제작 체크리스트 (Pre-Flight Verification)

HTML 작성을 완료하기 전 다음 10가지를 반드시 검증하세요:
1. `<head>`에 FOUC 방지 테마 부트스트랩 스크립트와 `Geist` / `Geist Mono` 폰트가 로드되었는가?
2. 모든 CSS 색상이 7개 테마 토큰(`var(--*)`)을 참조하며 JS에 HEX 하드코딩이 없는가?
3. 모든 UI 요소가 직각(`border-radius: 0`), 그림자 없음, 1px 잉크/헤어라인 룰 규칙을 지키는가?
4. 모든 숫자(KPI, 차트 라벨, 표, 툴팁)에 `lining-nums tabular-nums`가 적용되었는가?
5. 모든 헤드라인이 `.line > .line-inner` 구조로 감싸져 원샷 리빌이 동작하는가?
6. 모바일(`< 1024px`, `< 768px`, `< 480px`)에서 차트 오버플로 없이 `.page-headline-first` 순서, 모바일 페이저, 가로 스크롤 테이블/히트맵이 매끄럽게 동작하는가?
7. 모든 인터랙티브 차트가 마우스 호버뿐 아니라 **키보드 포커스(`tabindex="0"`, 화살표 키) 및 `aria-label`**을 지원하는가?
8. 모든 차트 하단에 `renderFigureCaption` 원시 데이터 테이블 토글이 붙어 있는가?
9. `prefers-reduced-motion: reduce` 환경에서 모든 애니메이션이 즉시 최종 상태로 렌더링되는가?
10. 외부 API/사용자 데이터를 DOM에 삽입할 때 `innerHTML` 대신 `textContent`를 쓰고, 외부 URL은 `https:` 프로토콜만 허용하는가?
