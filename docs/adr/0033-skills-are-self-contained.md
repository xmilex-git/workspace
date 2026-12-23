---
status: accepted
date: 2026-10-28
---

# 스킬 폴더는 자급자족 단위다 — 교훈은 규칙+사례로 스킬 안에, 계약 문장은 출처 표시와 함께 복제한다

2026-10-28 기준 작업 교훈 314건이 Claude 자동기억(`~/.claude/projects/.../memory/`)에만 있었고, 그중 스킬 절차에 걸리는 87건 가운데 스킬 본문에 있는 것은 9건, 스킬이 정반대로 적힌 것이 3건이었다. 자동기억은 이 호스트의 한 하네스에만 있어, 다른 하네스·새 clone·메모리 없는 워커(Sonnet Workflow, Luna)는 같은 스킬을 읽고도 같은 사고를 되풀이했다. 그래서 `.agents/skills/<name>/` 폴더를 **유일한 자급자족 단위**로 정한다: 스킬은 실행에 호출하는 파일(justfile, 자기 스크립트)만 필수 의존으로 두고, GLOSSARY·ADR·리뷰 보고서·자동기억·SSOT 문서는 읽기 의존을 끊고 내용을 흡수한다.

- **교훈은 2층이다.** 규칙 한 줄은 SKILL.md의 해당 실행 단계 본문에 `(P<n>)` 역참조와 함께 인라인하고, 그 규칙이 생긴 사건(날짜·증상·원인·비용)은 같은 폴더의 `PITFALLS.md`에 `P<n>` 항목(Rule / Applies at / Case / Source)으로 적는다. 규칙 문장은 두 파일에서 글자 단위로 같게 유지해 `rg`로 drift를 잡는다. 사례 없는 규칙과 규칙 없는 사례는 둘 다 두지 않는다.
- **계약 문장은 복제한다.** 위임 실행 계약, CTP 실행 규칙, `rm -rf` 리터럴 경로 규칙처럼 `.agents/AGENTS.md`에 사는 문장을 스킬이 자기 단계에서 실제로 쓰면, 그 줄만 verbatim으로 복제하고 옆에 `(source: .agents/AGENTS.md)`를 붙인다. `writing-for-agents`의 단일 출처 원칙을 알고도 어기는 것이다: 계약이 위임 프롬프트에서 빠질 때마다 사고가 재발했다는 기록(2026-08-28 CTP teardown pkill 등)이 drift 비용보다 컸다.
- **용어는 스킬이 쓰는 것만** SKILL.md 상단 `Terms`에 ≤10개 정의한다. GLOSSARY.md는 사람·ADR용으로 남고, 두 정의가 다르면 GLOSSARY를 고친다.
- **호스트 가정은 검사 가능한 한 줄**(명령 + 기대값)로 적어 다른 호스트에서 조용히 틀리지 않게 한다.
- **자동기억에는 열린 일의 상태와, 스킬·ADR·AGENTS.md 어디에도 둘 곳 없는 호스트 사실만 남긴다**(2026-12-14 개정, 아래 Consequences). 스킬 실행 중 얻은 교훈은 그 스킬의 PITFALLS.md와 SKILL.md에 쓰고 즉시 commit+push한다. 엔진 지식(엔진이 어떻게 동작하는지, 다시 들어가지 않을 결정)은 GLOSSARY.md 용어로, 또는 그것을 쓰는 스킬의 규칙+사례로 둔다. 닫힌 일의 상태 파일은 트래커(gh 이슈, JIRA, PR)에 기록이 남은 것을 확인하고, 거기 없는 결정만 옮긴 뒤 지운다. 흡수가 끝난 메모리는 삭제한다.
- `CUBRID_SSOT.md`는 삭제하고 항목별로 스킬 PITFALLS 또는 `.agents/AGENTS.md` 계약 줄로 옮긴다.

## Considered Options

- **메모리를 그대로 두고 스킬이 메모리를 가리키게 한다**: 기각. 메모리는 하네스·호스트 종속이라 워커와 다른 clone에 없다.
- **GLOSSARY를 스킬 폴더로 복사한다**: 기각. 958줄 중 스킬 하나가 쓰는 용어는 열 개 안쪽이다.
- **공통 계약을 스킬에서 참조만 하고 복제하지 않는다**: 기각. 위임 프롬프트는 스킬 본문에서 만들어지므로 본문에 없는 문장은 프롬프트에도 빠진다.
- **`diagnosing-bugs`에 `CUBRID specifics` 절을 둔다**: 기각(같은 날 번복). Matt Pocock 스킬 8개(diagnosing-bugs, domain-modeling, grill-with-docs, grilling, research, setup-matt-pocock-skills, wayfinder, writing-for-agents)는 업스트림 그대로 두라는 사용자 지시(2026-10-28)로, 진단 절차는 새 `cubrid-diagnose` 스킬에 두고 설명문이 `diagnosing-bugs`의 동반 스킬임을 밝힌다. wayfinder·writing-for-agents·grilling으로 가려던 6건은 `.agents/AGENTS.md` 계약 줄로 간다.

## Consequences

- 같은 계약 문장이 `.agents/AGENTS.md`와 여러 스킬에 있다. 계약을 바꿀 때는 `rg '(source: .agents/AGENTS.md)'`로 복제본을 모두 찾아 함께 고친다.
- SKILL.md가 35KB를 넘으면 긴 템플릿·예시 출력을 같은 폴더의 참조 파일로 "잘라서 옮기기"만 한다.
- 스킬이 메모리 없이 돌아가는지는 메모리를 못 보는 Sonnet Workflow 에이전트에게 스킬 폴더와 과업만 주어 드라이런시키고, 흡수된 규칙의 적용 여부를 리드가 채점해 확인한다.
- 개정(2026-12-14, 사용자 "메모리 -> GLOSSARY나 CLAUDE.md 혹은 해당 스킬에 자기개선"): 처음 결정은 절차가 아닌 엔진 동작 사실을 자동기억에 두었다. 그 결과 자동기억은 157개 파일로 불었고, 엔진 사실 25여 건이 이 호스트의 한 하네스에만 있어 다른 하네스·새 clone이 읽지 못했다(이 ADR이 처음 막으려던 문제와 같다). 엔진 사실은 GLOSSARY 용어나 스킬 규칙으로 옮기고, 자동기억은 열린 일의 상태와 둘 곳 없는 호스트 사실만 갖는다. Oracle 이름이 든 내용은 공개 문서로 옮기지 않고 자동기억이나 `.git_ignored_dir/` 아래에 둔다.
- 예외(2026-12-06): `cubrid-pr-merge`와 `cubrid-pr-sync`는 CI 결과 처리(판정, temporary exclusion, rerun)를 `ci-test-result-handle`에 맡기고 그 스킬을 참조한다. 같은 절차를 두 스킬에 복제하면 서로 어긋나기 때문에, 사용자 결정으로 공유 스킬 하나에 둔다.
- 개정(2026-12-15, 규칙 감량·은퇴 원칙): 사고마다 규칙을 더하기만 하면 `SKILL.md`·`PITFALLS.md`가 6,600줄을 넘어 충돌과 인지 과부하를 만든다. 다음 세 기준을 함께 적용한다:
  1. **스크립트·설정 우선**: `.gitignore`, 정리 타이머(`home-disk-prune`), 스킬 스크립트나 빌드 설정으로 막을 수 있는 실수는 문장 규칙 대신 코드/설정으로 막는다.
  2. **추가 전 통합·대체 검토**: 새 `P<n>`을 추가하기 전에 기존 규칙을 보강하거나 합칠 수 있는지 먼저 확인한다.
  3. **즉시 은퇴(Retirement)**: 폐기된 워크플로(예: Sonnet Workflow), 스크립트가 이미 강제하는 제약, 더 이상 해당하지 않는 전환 규칙은 `SKILL.md`와 `PITFALLS.md` 양쪽에서 함께 삭제하고 `tools/skills/check-pitfalls-drift.sh`로 정합성을 검증한다.
  4. **리뷰 메모리 일원화**: APPROVE·MERGED로 완료된 PR 리뷰 상태는 `.claude/review/PR-<N>/`와 GitHub 트래커에 남기고 자동기억에서 제거한다.
- 개정(2026-12-23, 사용자 "스킬좀 압축해서 줄이고 ... ASD-STE100 언어로"): 규칙 문장은 이제 SKILL.md 한 곳에만 둔다. PITFALLS.md에는 같은 번호의 사건(Case, Source)만 두고 `- Rule:` 줄을 없앤다. 두 파일에 같은 문장을 두면 고칠 때마다 두 번 고쳐야 했고, `cubrid-orchestrate`에서만 26KB가 겹쳤다. 스킬과 지침, 세션끼리의 글, 자동기억은 ASD-STE100 영어로 쓴다. `check-pitfalls-drift.sh`는 번호의 짝을 검사한다.
