# Folio Editorial Interactive HTML — Gemini / Antigravity Skill Suite

이 디렉터리(`.agent/skills/`)에는 Folio 스타일의 **에디토리얼 인터랙티브 HTML 페이지·데이터 리포트·실시간 대시보드**를 어떤 주제에서도 동일한 미학적 완성도와 인터랙션 품질로 재사용할 수 있도록 설계된 Gemini / Antigravity 전용 스킬 3종이 들어 있습니다.

## 포함된 스킬 구성

| 스킬 경로 | 역할 | 언제 자동 호출되는가 |
|---|---|---|
| `.agent/skills/folio-editorial-html/` | **마스터 디자인 헌법 & 레이아웃/타이포그래피/7테마 시스템** | Folio 형식의 HTML 페이지, 에디토리얼 리포트, 인터랙티브 대시보드, 스토리텔링 웹페이지를 새로 만들거나 리디자인할 때 |
| `.agent/skills/folio-interactive-charts/` | **10종 순수 SVG/CSS 인터랙티브 차트 & 데이터 테이블 아키텍처** | 유닛 매트릭스, 회전 숫자 바, 스크롤 타임라인, 스크롤리텔링 컬럼, 히트맵, 와플, 리커트, OLS 산점도, 스파크라인 테이블 등 인터랙티브 시각화를 구현할 때 |
| `.agent/skills/folio-motion-interaction/` | **에디토리얼 모션 안무, 스크롤 연동, 키보드 UX & 라이브 업데이트** | 헤드라인 마스크 리빌, 스크롤 진행/스크러빙, 클립패스 수치 전환, View Transitions 테마 전환, SSE/웹훅 실시간 애니메이션을 설계할 때 |

## 사용 방법 (Gemini / Antigravity)

이 레포지토리를 워크스페이스로 열면 Antigravity가 `.agent/skills/*/SKILL.md`를 자동 인식합니다. 새 HTML 페이지를 만들 때 아래와 같이 요청하면 모든 디자인 토큰, 글꼴 규칙, 10종 차트 패턴, 모션 커브, 접근성 기준이 일관되게 적용됩니다.

- 예: *"folio-editorial-html 스킬을 써서 우리 팀 분기별 OKR 리포트를 인터랙티브 HTML로 만들어줘"*
- 예: *"folio-interactive-charts와 folio-motion-interaction 기준으로 제품 퍼널 분석 스크롤리텔링 페이지 만들어줘"*
