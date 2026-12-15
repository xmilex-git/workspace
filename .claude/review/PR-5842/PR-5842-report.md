# PR #5842 코드 리뷰 보고서

**PR:** [CUBRID/cubrid-testcases-private-ex#5842](https://github.com/CUBRID/cubrid-testcases-private-ex/pull/5842)
**제목:** [CUBRIDQA-1686] Add the shell rules on ptrace tools, other TCs' cases, executables, heavy TCs and title words
**작성자:** tw-kang (draft)
**HEAD SHA:** `ae72569193` (develop merge-base `988cf81212`; 리뷰 시작 때 `fed7772ee8`, 리뷰 중 `ae72569193` 추가 -- 문구만 바뀜)
**JIRA:** CUBRIDQA-1686 (QA 이슈, 담당 twkang, In_Progress; 본문은 JIRA 401로 못 읽음) / 연관: CUBRIDQA-1505 (제안 다섯 건)
**TC PR:** 이 PR 자체가 TC repo 문서 PR. 엔진 PR 없음
**리뷰 일시:** 2026-12-15
**리뷰 결정:** COMMENT, 인라인 2건 (review 6349835764, `ae72569193`). 사용자 답(2026-12-15): ptrace 금지 유지, fault injection만 허용 -> 이유와 대안 문장만 정정 요청

> **TL;DR** (Non-blocking): ptrace 도구 금지(`writing-rules.md`:74)는 유지한다. 규칙이 든 이유("ptrace를 허용하는 머신에서만 동작")가 CI pod에서 맞지 않아 실제 이유로 바꾸고, 대안을 fault injection 한 가지로 못박는 문장을 제안한다. 설치 절차(:39)는 '소스 빌드 불가 도구'로만 한정된 범위를 고치자고 한다.

## Summary

- **변경 요약**: shell 룰북에 ptrace 도구 금지, 다른 TC `cases/` 참조 금지, ELF 커밋 금지와 도구 설치 절차, `shell_perf` 기준, 기존 TC 이동 규칙, 커밋/PR 제목 낱말 다섯 개를 더함
- **주요 이슈**: ptrace 금지의 이유가 CI pod 사실과 다름, 설치 절차 범위가 좁음
- **확인 필요 사항**: 없음 (사용자가 금지 유지로 결정)

---

## Findings

### Non-blocking (should consider)

1. `shell/rules/writing-rules.md`:74 -- 금지는 유지하되, 규칙이 든 이유 "works only on a machine that allows `ptrace`"는 CI pod에서 맞지 않는다.
   - gha-ci run 49492452648 (shell 3913 케이스): cbrd_27093은 번들 strace `-p`로 cub_server에 붙어 두 검사 OK, cbrd_27194는 gdb 아래 두 시나리오 OK(건너뛰기 경로가 아님).
   - 12-09 제안 원문의 이유(이미지에 strace/ltrace 없음, gdb 8.2 inferior call이 CI 워커 CPU에서 실패, 일반 사용자 attach 권한)로 바꾸고, 대안을 "내부 상태를 보거나 타이밍을 만들 때는 fault injection만" 한 문장으로 못박자고 제안.
   - 사실: cbrd_27547은 `valgrind-gdb`(cubridci #129, CUBRIDQA-1674)의 vgdb로 gdb를 붙여 이 금지에 걸린다.
2. `shell/rules/writing-rules.md`:39 -- 설치 절차가 "TC가 소스에서 빌드할 수 없는" 도구로 한정된다. 소스로 빌드되는 외부 도구(예: 이미지에 없는 tcpdump)가 필요한 TC는 문면대로면 QA에 설치를 요청하지 않고 매 실행마다 그 도구를 빌드해야 한다. TC 자기 프로그램(xgcc 클라이언트)과 외부 도구(strace, tcpdump)를 나눠, 외부 도구는 설치 요청으로 보내는 편이 절차의 뜻에 맞는다.

## TC PRs

이 PR이 인용한 사실을 PR head에서 대조했다.

| 규칙이 가리키는 사실 | 근거 | 판정 |
|---|---|---|
| CI 이미지 도구: gdb 8.2, gstack, pstack, gcore, vgdb, valgrind 있음 / strace, ltrace, perf, tcpdump 없음 | `cubridci/cubridci:test_rl8.10` 컨테이너에서 `command -v`, Dockerfile:20-25 | 맞음 |
| `cbrd_27194.sh` 53~57행이 gdb 실패 시 `write_ok` | 파일 53-57행 | 맞음 |
| `cbrd_28061`이 `fault_injection_ids` 사용 | `cbrd_28061.sh`:144, :231 | 맞음 |
| `cbrd_27244` 500문장마다 2048 KB 이하 | `cbrd_27244.sh`:104, :231-257 | 맞음 |
| shell 샤드: case 단위 50개, `keep_cases`가 남의 `cases/` 삭제 | gha-ci.yml:147-153, docker-entrypoint.sh `keep_cases` | 맞음 |
| `cbrd_26896_a`는 `../../common/`, `_03_utility_003`은 남의 `cases/` | 각 스크립트 :28, :3 | 맞음 |
| `cbrd_24741` 04 -> `shell_perf`, 03 -> `_25_unstable` + readme 줄 | 트리, readme.txt:33-36 | 맞음 |
| 링크 anchor (`#operational-facts`, `#what-a-shell-tc-cannot-check`, `#place-and-files`, `#changing-an-existing-tc`) | 각 파일 heading | 맞음 |

판정: 인용 사실은 모두 맞다. 남는 것은 Findings 1(이유와 대안 문장), 2(설치 절차 범위)다.

## TLA+ Verification

해당 없음: diff는 `shell/` 아래 markdown 세 파일만 바꾸고 엔진 코드가 없다.

## Runtime Verification

- CI 이미지: `docker.io/cubridci/cubridci:test_rl8.10` (2026-12-15 pull)에서 도구 유무 확인, 출력 `.git_ignored_dir/scratch/pr5842/image-tools.txt`.
- CI 증거 재사용: gha-ci run 49492452648 shell (verdict fail, 3913 케이스) shard 00 `cbrd_27093` OK 2/2, shard 49 `cbrd_27194` OK 2/2; 최근 9개 shell run의 failed.list(13줄)에 cbrd_27093/27194/27547/27626/27139/27494 없음.
- 빌드/CTP: 돌리지 않음(문서 PR, 규칙이 가리키는 사실은 위 두 출처로 확인).
- JIRA CUBRIDQA-1686/1505: 401로 못 읽음. 12-09 제안 원문은 세션 기록에서 확인.
