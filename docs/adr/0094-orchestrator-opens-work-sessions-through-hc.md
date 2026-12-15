---
status: accepted
date: 2026-12-15
supersedes: 0080
---

# 오케스트레이션 세션은 hc(herdr-core) 터미널에서 연다 — ADR 0080의 herdr를 대체

ADR 0080은 `cubrid-orchestrate`가 돌 때에 한해 오케스트레이터 세션이 herdr로 탭을 열고 작업 세션·알림 세션·틱
탭을 띄우게 했다. 그 결정의 내용(이슈마다 오래 사는 작업 세션, 실행하지 않는 오케스트레이터, 아래 방향은 사용자
입력으로, 위 방향은 SendMessage로, CI는 알림 세션 하나가 기다림, 변동은 스크립트가 찾고 판단은 알림 세션이 함)은
그대로 두고, 세션을 띄우고 말을 넣는 도구만 herdr 0.9.5에서 hc 0.1.23(herdr-core)으로 바꾼다. hc는 창을 배치하지
않고 프로그램을 살아 있는 터미널에서 돌리며, 이름이 곧 주소라서 탭·pane·agent 이름을 따로 맞출 일이 없다. herdr의
zsh-nix 거부(0080의 P1 우회)와 `/clear --wait` 정지(P2)도 hc에는 없다(2026-12-15 격리 smoke: `/clear` 직후의 send가 처리됨).

- **모든 세션은 `--outlive-parent` hc 터미널이다.** 작업 세션, 알림 세션, 틱 터미널, teamclaude, 오케스트레이터 모두.
  hc의 자식 터미널은 기본으로 부모와 함께 끝나므로, 오케스트레이터가 끝나거나 다시 시작해도 나머지가 살아 있게 한다.
  teamclaude는 systemd 서비스가 아니라 hc 터미널(`teamclaude server --headless`)에서 돈다.
- **아래로 가는 것은 전부 `hc send`다.** `hc run --bg`는 첫 메시지 없이 띄우고 `hc wait`로 준비를 기다린 뒤, 핸드오프
  블록·답·라우팅된 알림·슬래시 명령을 모두 `hc send`로 넣고 `hc read`로 들어갔는지 확인한다. hc 매뉴얼은 첫 과제를
  `run`에 넣으라고 권하지만, 사용자가 한 채널로 통일하기로 정했다(grill Q7, `principles.md`). 보낼 때는 호출자 신원을 비운다
  (`HC_TERMINAL_ID= HC_SCOPE= hc send`): 에이전트 터미널에서 보낸 send는 `<hc from=...>` 태그로 감싸여 받는 세션이 다른
  세션의 보고로 읽고, 태그 안의 슬래시 명령은 실행되지 않는다(smoke 실측, `cubrid-orchestrate` P37). 자식 알림(notes)은
  부모 관계를 따라가므로 이것과 무관하게 계속 온다.
- **위로 가는 것은 그대로 SendMessage다.** SendMessage가 없는 agy 세션과 틱 터미널은 `hc send orchestrator`로 보내고,
  사용자 입력 자리로 들어온다(`<hc from=...>` 태그가 붙을 수 있다). 태그가 있든 없든 세션의 보고이지 사용자의 답이 아니다.
- **막힌 세션은 hc가 알린다.** 자식이 `blocked`·`error`·종료되면 hc가 부모인 오케스트레이터에 알림을 넣는다(notes 켬).
  오케스트레이터는 `hc read`로 화면을 읽고, 권한 창은 `hc keys`로 답한다(`blocked`에는 `hc send`가 거부된다).
- **알림 세션이 멈추면 틱 터미널이 오케스트레이터에 `hc send`로 알린다.** herdr의 데스크톱 알림을 대신한다.
- **시작은 `cubrid-orchestrate/scripts/hc-start.sh` 한 줄이다.** teamclaude가 응답하지 않으면 띄우고, 오케스트레이터를
  `claude -n orchestrator`로 띄워 `/cubrid-orchestrate`를 넣고 붙는다. 이미 떠 있는 것은 건너뛴다.

## Considered Options

- **herdr 유지**: 기각. 사용자가 hc로 갈아타기로 했고, herdr에서만 필요한 우회(P1, P2)가 사라진다.
- **핸드오프를 `hc run`의 첫 메시지로 넣는다**: 기각(Q7). 부팅 중 send 유실은 `hc wait` 뒤에 보내고 `hc read`로
  확인하는 것으로 막는다.
- **teamclaude를 systemd 사용자 서비스로**: 기각(Q13). 다른 세션처럼 hc 터미널에서 보고 붙을 수 있게 둔다.

## Consequences

- `.agents/AGENTS.md`의 Division of labor 예외가 이 ADR을 가리킨다. `cubrid-orchestrate` 밖에서는 hc든 다른
  멀티플렉서든 작업 호스팅에 쓰지 않는다.
- 오케스트레이터가 상태를 따로 두지 않는다는 0080의 결과는 그대로다. 살아 있는 세션은 hc가 안다
  (`hc ls --label orch=session`, `open-session.sh`가 붙이는 라벨).
- 오케스트레이터 세션의 이름 확인은 `/rename` 대신 `hc-start.sh`가 정한 이름(`orchestrator`)을 확인하는 것이다. (ADR 0095가 대체: 스킬을 부른 세션이 오케스트레이터다.)
- 일시정지했던 세션은 같은 route 이름의 새 hc 세션을 열어 auto-memory 상태로 이어 간다(Q4).
