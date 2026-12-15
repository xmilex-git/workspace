---
status: accepted
date: 2026-12-15
---

# 오케스트레이터는 `/cubrid-orchestrate`를 부른 세션이고, 그 주소는 파일에 적는다

ADR 0094는 오케스트레이터를 `hc-start.sh`가 `orchestrator`라는 이름으로 띄운 세션으로 정했고, 위로 가는 SendMessage와
`hc send`가 모두 그 고정 이름을 주소로 썼다. 그래서 다른 이름의 세션(예: teamclaude가 띄운 `workspace-79`)에서 스킬을
부르면 시작 절차가 멈췄고, 사용자는 `hc-start.sh`로 세션을 새로 띄워야 했다. 사용자 결정(2026-12-15): "어떤 세션에서 이
스킬을 호출할 경우 그 세션이 이제 오케스트레이터".

- **스킬을 부른 세션이 오케스트레이터다.** 시작 절차 2단계에서 `cubrid-orchestrate/scripts/claim.sh`가 그 세션의 Claude
  세션 이름과 ListAgents ref, hc 터미널 주소를 `.git_ignored_dir/scratch/orchestrate/orchestrator`(오케스트레이터 파일)에
  `session=`, `ref=`, `hc=` 세 줄로 적는다. 이전 내용은 덮어쓴다. 이전 오케스트레이터에는 아무것도 보내지 않는다.
- **위로 보내는 쪽은 보낼 때마다 파일을 읽는다.** 작업 세션과 알림 세션은 `session=`에 SendMessage를 보내고, agy 세션과
  틱 터미널은 `hc=`에 `hc send`를 한다. 주소를 핸드오프 블록에 박아 두지 않으므로, 오케스트레이터가 바뀌어도 열려 있는
  세션은 다음 보고부터 새 오케스트레이터에 보낸다.

## Considered Options

- **고정 이름 `orchestrator` 유지**: 기각. 사용자가 이미 쓰고 있는 세션을 오케스트레이터로 삼을 수 없다.
- **hc 라벨(`orch=orchestrator`)로 찾기**: 기각. hc 주소만 알려 주고 SendMessage가 쓰는 Claude 세션 이름은 알려 주지 않는다.

## Consequences

- ADR 0094 Consequences의 "이름 확인은 `hc-start.sh`가 정한 이름(`orchestrator`)을 확인하는 것"을 대체한다. `hc-start.sh`는
  그대로 쓸 수 있다. 그 세션도 스킬을 부를 때 자신을 파일에 적는다.
- hc의 자식 알림(blocked, error, 종료)은 부모 관계를 따르므로, 이전 오케스트레이터가 연 세션의 알림은 계속 그쪽 터미널로 간다.
- 세션 이름을 바꾸면(`/rename`) 스킬을 다시 불러 파일을 고쳐야 한다.
