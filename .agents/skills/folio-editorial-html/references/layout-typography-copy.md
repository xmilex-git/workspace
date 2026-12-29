# Folio Layout Geometry, Spread Anatomy & Editorial Copywriting Reference

## 1. 반응형 브레이크포인트 & 그리드 규칙

| 구간 | 그리드 동작 | 타이포/컴포넌트 조정 |
|---|---|---|
| `>= 1280px` | 12컬럼 풀 스프레드, 중앙 책등선, 상단 밴드 로고타입 표시 | `--t-body: 16px` |
| `1024px ~ 1279px` | 12컬럼 풀 스프레드, 중앙 책등선 | 컨트롤 패널 너비 `380px` |
| `768px ~ 1023px` | 단일 12컬럼 스택 (`.page-headline-first`가 `order: -1`로 우선), 스크롤리텔링은 `5fr 7fr` | 밴드 오버플로 감지(`fitBand()`)로 라벨/폴리오 단계적 숨김 |
| `< 768px` | `--gutter: 16px`, KPI 스트립 2×2 그리드, 모바일 페이저 드롭다운, 히트맵/인덱스 테이블 첫 열 `position: sticky; left: 0` | `--t-numeral: clamp(72px, 26vw, 120px)`, 스크롤리텔링 → 탭 UI 전환 |
| `< 480px` | 초소형 모바일 스케일 | `--t-display: clamp(34px, 9.5vw, 44px)`, `--t-h2: clamp(26px, 7.2vw, 32px)` |

## 2. 표준 양면 스프레드 HTML 마크업 패턴

모든 본문 섹션은 아래 골격을 따릅니다. 좌/우 배치는 섹션마다 번갈아 배치해 시각적 피로도를 줄입니다.

```html
<section class="spread spread--spined" id="s02" aria-labelledby="h02" data-sec-index="1" data-reveal>
  <div class="spread-container">
    <div class="spread-grid">
      <!-- 편집 텍스트 면 (차트가 좌측이면 이쪽에 page-headline-first 부여) -->
      <div class="page-left">
        <p class="kicker">02 — Section Kicker</p>
        <h2 class="headline-h2" id="h02" tabindex="-1">
          <span class="line"><span class="line-inner">짧고 선명한</span></span>
          <span class="line"><span class="line-inner">편집 헤드라인</span></span>
          <span class="line"><span class="line-inner">2~3줄 구성.</span></span>
        </h2>
        <hr class="rule-strong">
        <div class="body-cols">
          <div>
            <p>좌측 컬럼: 이 섹션의 데이터가 말해주는 핵심 패턴과 수치를 설명합니다.</p>
            <p>숫자는 본문 안에서도 명확한 단위와 비교 기준선과 함께 제시합니다.</p>
          </div>
          <div>
            <p>우측 컬럼: 독자가 그래프에서 어떤 필터나 정렬을 조작해 볼 수 있는지 안내합니다.</p>
            <p>예외 상황이나 인사이트의 실무적 의미를 간결하게 정리합니다.</p>
          </div>
        </div>
      </div>

      <!-- 인터랙티브 차트 면 -->
      <div class="page-right">
        <div class="controls-row">
          <h3 class="h3-sub" style="font-size:15px;">차트 소제목 및 단위</h3>
          <div class="seg-group" role="group" aria-label="차트 필터">
            <button type="button" class="seg-btn" aria-pressed="true">옵션 A</button>
            <button type="button" class="seg-btn" aria-pressed="false">옵션 B</button>
          </div>
        </div>
        <div id="chart02"></div>
        <div id="cap02"></div>
      </div>
    </div>
  </div>
</section>
```

## 3. 세그먼트 컨트롤 & 버튼의 1px 결합 테두리 기법

Folio의 시그니처 직각 세그먼트 버튼은 인접 테두리가 2px로 두꺼워지지 않도록 **음수 마진 결합(Collapsed Border)** 패턴을 사용합니다:

```css
.seg-group {
  display: inline-flex;
  flex-wrap: wrap;
  align-items: stretch;
  padding-top: 1px;
  padding-left: 1px;
}
.seg-btn {
  border: 1px solid var(--ink);
  margin: -1px 0 0 -1px;
  border-radius: 0;
  height: 32px;
  padding: 0 var(--s-3);
}
.seg-btn[aria-pressed="true"] {
  background: var(--ink);
  color: var(--paper);
  position: relative;
  z-index: 1;
}
@media (pointer: coarse) {
  .seg-btn { min-height: 44px; } /* 터치 타깃 44px 보장 */
}
```

## 4. 로고타입 & 마스트헤드 규격

```html
<span class="logotype logotype--hero">
  <span class="logotype-brand">folio</span>
  <span class="logotype-rule" aria-hidden="true"></span>
  <span class="logotype-title">Project Title</span>
  <span class="logotype-year">2026</span>
</span>
```
- `brand`: `font-weight: 600; letter-spacing: -0.045em;` (소문자 브랜드 마크)
- `rule`: `width: 1px; height: 0.8em; background: currentColor; opacity: 0.85;`
- `title`: `font-weight: 400; letter-spacing: -0.01em;`
- `year`: `tabular-nums`

## 5. 에디토리얼 카피라이팅 체크포인트

- **마침표 헤드라인**: 선언적이고 저널리스틱한 톤을 위해 2~3줄 `h2` 끝에 마침표(`.`)를 찍어 신문/잡지 사설의 무게감을 부여합니다.
- **능동적 수치 서술**: "매우 많음", "높은 편" 같은 모호한 형용사 대신 `"전체 248건 중 78.4% 완료 (직전 대비 +9.2 pp)"`처럼 절대치·비율·증감을 함께 제시합니다.
- **인터랙션 안내 내재화**: 별도의 "사용법 팝업"을 띄우지 말고, 각 섹션 우측 본문이나 차트 상단 `controls-row`에 자연스럽게 조작 맥락을 녹여냅니다.
