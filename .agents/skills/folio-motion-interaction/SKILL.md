---
name: folio-motion-interaction
description: >
  Editorial motion choreography, scroll storytelling, micro-interaction engineering, keyboard
  accessibility, and live SSE/webhook update animation guide for Folio HTML pages. Use whenever
  implementing entrance reveals, scroll-linked animations, interactive chart transitions,
  View Transitions theme switching, native dialog slide-overs, or real-time live data refreshes.
---

# Folio Motion, Interaction & Live-Update Choreography

Folio의 움직임 철학은 **"고무줄처럼 튀는 장난감 애니메이션이 아니라, 정밀 인쇄기(Mechanical Press)와 아날로그 계측기처럼 단호하고 절도 있는 모션"**입니다.

---

## 1. 모션 토큰 & 물리 곡선 (Motion Tokens)

모든 CSS 트랜지션과 JS 애니메이션은 오직 아래 3가지 이징과 5단계 듀레이션만 사용합니다. 임의의 `bounce`나 `elastic` 이징은 금지합니다.

```css
:root {
  /* Easing */
  --ease-out: cubic-bezier(0.2, 0, 0, 1);       /* 등장·리빌·슬라이드인: 빠르게 출발해 정밀하게 안착 */
  --ease-in-out: cubic-bezier(0.7, 0, 0.2, 1);  /* 모핑·막대 높이 전환·퇴장: 묵직한 가속 후 절도 있는 정지 */
  --ease-std: cubic-bezier(0.4, 0, 0.2, 1);     /* 색상·투명도·페이저 이동·툴팁 등 상태 전환 */

  /* Durations */
  --d-1: 120ms;   /* 버튼 호버, 툴팁 표시, 셀 디밍 등 즉각 피드백 */
  --d-2: 240ms;   /* 페이저 원형 슬라이드, 색상 전환, 드로어 닫기 */
  --d-3: 600ms;   /* 막대 높이/클립패스, 유닛 매트릭스 모핑, 컬럼·리커트 확장 */
  --d-4: 900ms;   /* 헤드라인 마스크 리빌, 회전 숫자 등장 */
  --d-5: 1200ms;  /* 히어로 KPI 숫자 카운트업 */
}
```

### `prefers-reduced-motion` 절대 준수
```js
const REDUCED_MOTION = window.matchMedia('(prefers-reduced-motion: reduce)').matches;
```
- `REDUCED_MOTION === true`이면:
  - 모든 `[data-reveal]` 섹션에 즉시 `.is-in` 부여.
  - KPI `countUp`은 보간 없이 최종값 즉시 출력.
  - 와플 순차 딜레이(`idx * 6ms`), 컬럼 스태거(`idx * 45ms`), 회전 숫자 슬라이드, View Transitions 모두 건너뛰고 즉시 전환.

---

## 2. 스크롤 & 진입 안무 (Scroll & Reveal Choreography)

### A. 원샷 섹션 리빌 (`IntersectionObserver`)
- 각 `.spread[data-reveal]`에 `threshold: 0.20, rootMargin: '0px 0px -10% 0px'`로 옵저버를 걸어 화면에 들어오면 **딱 한 번** `.is-in` 클래스를 추가하고 `io.unobserve(sec)`합니다(재스크롤 시 깜빡임 방지).
- **헤드라인 마스크 리빌**:
  ```css
  .line { display: block; overflow: hidden; padding-bottom: 0.09em; margin-bottom: -0.09em; }
  .line-inner { display: block; transform: translateY(105%); transition: transform var(--d-4) var(--ease-out); }
  .is-in .line-inner { transform: translateY(0); }
  .line:nth-child(2) .line-inner { transition-delay: 80ms; }
  .line:nth-child(3) .line-inner { transition-delay: 160ms; }
  ```
  - `padding-bottom: 0.09em; margin-bottom: -0.09em`은 영문 descender(`g, y, p`)와 한글 받침이 `overflow: hidden`에 잘리지 않도록 보호하는 핵심 디테일입니다.

### B. 단일 `requestAnimationFrame` 스크롤 루프
- 스크롤 이벤트마다 DOM을 직접 건드리지 않고, `ticking` 플래그 + `requestAnimationFrame` 단일 루프에서 다음 2가지만 처리합니다:
  1. 상단 2px 진행 바: `progressBar.style.transform = \`scaleX(${p})\`` (GPU 합성 전용 `transform` 사용, 레이아웃 리플로우 0).
  2. 타임라인 SVG 선 스크러빙: `onRegScroll(sec05)` 호출로 `strokeDashoffset` 갱신.

### C. KPI 카운트업 (`countUp`)
- Cubic ease-out(`1 - Math.pow(1 - t, 3)`) 곡선으로 `900ms~1200ms` 동안 보간.
- 반드시 `tabular-nums`가 적용된 요소에만 실행하여 자릿수가 흔들리지 않게 합니다.

### D. 헤더 페이저 슬라이딩 원형 인디케이터
- `IntersectionObserver`로 현재 활성 섹션 인덱스 `idx`를 추적합니다.
- `.pager-circle`을 `transform: translateX(${idx * 24 + 2}px)`로 슬라이드 이동시키고, 러닝 헤드 텍스트는 `.is-fading`(opacity 0, `160ms`)으로 크로스페이드 교체합니다.

---

## 3. 시그니처 인터랙션 패턴 (Micro-Interactions)

| 요소 | 구현 방식 | 핵심 디테일 |
|---|---|---|
| **테마 전환** | `document.startViewTransition(() => applyTheme(id))` | 미지원 브라우저는 `html.theme-fading` 클래스(`400ms`)로 폴백, `<meta name="theme-color">`도 `--band` 값으로 동시 동기화 |
| **컨트롤 패널 드로어** | 네이티브 `<dialog id="themePanel">` + `showModal()` | `transform: translateX(100%) -> 0` (`320ms --ease-out` 열기, `220ms --ease-in-out` 닫기), `::backdrop` 스크림 페이드, `html.panel-open { overflow: hidden }`, 백드롭 클릭 닫기 및 포커스 복귀(`lastFocus.focus()`) |
| **와플 웨이브 채우기** | 100개 셀을 열 우선(column-major, 좌하단→우상단) 배치 | 세그먼트 전환 시 `idx * 6ms` 지연으로 물결처럼 채워짐(총 `600ms`) |
| **히트맵 십자선 포커스** | 호버/포커스 셀의 `(rIdx, cIdx)` 외 모든 셀에 `.is-dim { opacity: 0.35 }` | 열과 행을 동시에 스캔하기 쉽게 유도 |
| **전역 키보드 단축키** | `J` / `K` (다음/이전 섹션), `1`–`0` (섹션 점프), `G` (12컬럼 스위스 그리드 오버레이 토글), `Esc` (툴팁·드롭다운 닫기) | `INPUT / TEXTAREA / SELECT` 포커스 중이거나 컨트롤 패널이 열려 있을 때는 자동 비활성화 |

---

## 4. 실시간 라이브 업데이트(SSE / Polling / Webhook) 안무

Folio 페이지가 백엔드와 연결되어 실시간으로 데이터를 갱신할 때 **시각적 혼란 없이 생동감만 전달**하는 규칙입니다:

1. **비파괴적 제자리 갱신 (In-Place `.refresh()`)**:
   - 새 페이로드가 도착해도 페이지 스크롤 위치, 사용자가 열어둔 필터/정렬 탭, 테마 선택을 절대 초기화하지 않습니다.
   - `window.__folioApplyDashboard(payload, reason)`가 `DATA`를 갱신한 뒤 각 차트의 `.refresh()`만 호출해 바 높이, 점 좌표, 히트맵 셀, 와플 비율이 기존 상태 그대로 부드럽게 전이되도록 합니다.
2. **변화 감지 해시 (Content-Hash Diffing)**:
   - 서버 폴링 시 이전 페이로드와 SHA-256 해시가 동일하면 전체 `dashboard` 이벤트를 다시 쏘지 않고 경량 `sync_tick` 이벤트로 타임스탬프만 갱신해 불필요한 리렌더링을 막습니다.
3. **절제된 라이브 시그널**:
   - 상단 밴드의 `7×7px` 라이브 점(`.band-live-dot.is-live`)에만 느린 `2.4s` 맥동(`pulse`)을 허용합니다.
   - 실제 변경(`poll` 변화 감지 또는 `webhook` 수신)이 있을 때만 우하단 직각 토스트(`#liveToast`, 1px `--ink` 테두리 + 3px `--violet` 좌측 바)를 `4.5초`간 표시하고 자동 퇴장시킵니다.
   - 외부 웹훅 활동 이벤트는 `#liveFeedGrid` 맨 앞에 즉시 프리펜드(`__folioPrependActivity`)하여 "살아 움직이는 대시보드" 피드백을 제공합니다.
