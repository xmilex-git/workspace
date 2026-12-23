# Install the dependencies

`SKILL.md` "Gate" has the checks and the rule to stop. Show the user the part that is missing.

## frontend-design plugin

> frontend-design 플러그인이 없습니다. 설치해 주세요:
> 1. `/plugin` 실행 → 마켓플레이스 **claude-plugins-official** 에서 **frontend-design** 설치
> 2. `/reload-plugins` 로 적용
> 설치 후 다시 요청해 주세요.

## Playwright MCP server

> Playwright MCP 서버가 없습니다. 추가해 주세요 (예시):
> `claude mcp add -s user playwright -- npx -y @executeautomation/playwright-mcp-server`
> (`@executeautomation/mcp-playwright`는 npm에 없는 이름이다 — 404, 2026-10-19 확인)
> 그런 다음 세션을 재시작/리로드한 뒤 다시 요청해 주세요.
> (검증 단계에서 `mcp__playwright__playwright_navigate / playwright_resize / playwright_evaluate / playwright_screenshot / playwright_console_logs` 를 사용합니다.)

Another Playwright MCP package is also good, when it gives the `mcp__playwright__playwright_*` tools.
