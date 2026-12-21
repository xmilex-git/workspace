# PR #5842 코드 리뷰 보고서 (r5, 증분)

**PR:** [CUBRID/cubrid-testcases-private-ex#5842](https://github.com/CUBRID/cubrid-testcases-private-ex/pull/5842)
**제목:** [CUBRIDQA-1686] Add the shell rules on fault injection, other TCs' cases, executables, measured values, CI memory, heavy TCs and title words
**작성자:** tw-kang (draft)
**HEAD SHA:** `3bda99cb14` (r4 `90bf468114` 이후: develop 병합 2회 `b8f5afb931`, `2b77f16fbc`, 룰북 배포 3회 `a9abefd0b0`, `ac008b2339`, `3bda99cb14`)
**계기:** tw-kang :74 답 3건(4999732631, 4999732848, 4999733108), Resolve 요청 7908901164, swi0110 리뷰 1~6번 답 7908895570 (2026-12-21 10:19Z)
**리뷰 일시:** 2026-12-21
**리뷰 결정:** :74 스레드(`PRRT_kwDOA0FNUc7EWlBL`)에 확인 답글 4999836478을 달고 resolve, head `3bda99cb14`에 Approve (review 6438520401)

> **TL;DR** (Non-blocking): r4의 두 제안이 모두 반영됐다. :74는 fault injection 우선과 디버거로 함수 호출 금지만 정하고, gdb 실패 시 NOK는 Verdicts의 abort path 규칙(:129)이, strace/ltrace는 TC 밖 도구 규칙(:39)과 두 환경 규칙(:72)이 맡는다. 사용자 결정(12-21)과 결과가 같다.

## Summary

- **:74 변경**: 이유 문장을 둘로 나눔(FI 코드가 없는 지점 -> 디버거, debug 전용 -> release에서 검사하는 것을 description block에 적음). 도구 목록(strace/ltrace/pstack/gstack/gcore)과 `ptrace_scope` 조건을 지우고 :39/:72/:129로 넘김
- **swi0110 답 반영(이번 라운드 새 내용)**: 커밋 낱말 Fix 추가와 삭제 커밋 낱말, PR 제목 낱말 나열 형식, ELF 규칙의 압축 안/`.so`/공식 배포 패키지, CI 메모리 사실 셋, `shell_perf` 측정값 범위, 공유 디렉터리를 `cases/` 밖으로 넓힘
- **확인 필요 사항**: 없음

---

## Findings

없음

## develop 대비 달라지는 것

r4 이후 증분만. 사용자 결정(12-21, principles.md "A shell TC forces engine state and timing by fault injection first")과 대조.

| 형태 | 사용자 결정 | head `3bda99cb14` | 판정 |
|---|---|---|---|
| FI 우선, 못 닿는 곳만 디버거 | FI 먼저, 닿지 않는 곳만 `gdb -p` | :74 굵은 규칙 | 같음 |
| 디버거로 함수 호출 | 금지 | :74 굵은 규칙(디버거 전체) | 같음 |
| gdb 실패 시 | NOK | :74가 :129 abort path(`write_nok`, cleanup, `finish`, `exit 1`)로 넘김, test-perspectives :23도 같은 경로 | 같음 |
| strace/ltrace | 금지(이미지에 없음) | :39 TC 밖 도구는 CUBRIDQA 이슈, 팀 회의 합의, 두 환경 설치 후에만 | 지금 결과 같음(이미지 `dnf install` 목록에 없음, Remarks에 `cbrd_27093`) |
| pstack/gstack/gcore | `gdb -p` 규칙을 따름 | 따로 막지 않음, 디버거로 :74를 따름 | 같음 (r4 Finding 2 해소) |
| release 빌드의 FI TC | 검사하는 것을 description에 적음(`cbrd_28061`) | :74 둘째 이유 문장 | 같음 (r4 Finding 1 해소) |
| `ptrace_scope` 조건 | 없음 | 삭제, :72가 맡음 | r4 VM daily 사실(`cbrd_27494` `gdb -p` 30/30, 장비 17대)과 맞음 |

## TC PRs

이 PR 자체가 TC repo 문서 PR. 엔진 PR 없음. 이번 라운드가 인용한 사실:

| 주장 | 근거 | 판정 |
|---|---|---|
| `cbrd_28303`이 서버 함수를 부르지 않음 | head 파일의 gdb 명령: `set`, `handle`, `run`, `thread`, `interrupt`, `continue &`, `break`, `delete`, `bt`, `echo`뿐 | 맞음 |
| :74 앵커 `#place-and-files`(:39), `#verdicts`(:129), "(above)"(:72) | head `writing-rules.md` 제목 `### Place and files` :7, `### Verdicts` :125 | 맞음 |
| CI 로그가 shard마다 memory peak를 찍음 | `CUBRID/cubrid` develop `gha-ci-suite.yml` :223 `Publish results for collect`, :240-:242 `memory.peak` | 맞음 |
| tmpfs가 job 메모리에 듦 | tmpfs 페이지는 쓴 프로세스의 memory cgroup에 잡힘(커널 동작), `memory.peak`가 그 값 | 맞음 |
| 4957521217 답(core 파일 gdb는 새 :74가 막지 않음, `cbrd_27494` case 6은 PR 밖) | :74는 함수 호출만 막음. case 6은 작성자가 범위 밖으로 둠(P56) | 받아들임 |
| 남은 "five words", ptrace/pstack 문구 | head 세 파일 grep 0건 | 맞음 |

## TLA+ Verification

해당 없음: diff는 `shell/` 아래 markdown 세 파일만 바꾸고 엔진 코드가 없다.

## Runtime Verification

- 증분 diff: `90bf468114`..`3bda99cb14` 룰북 세 파일 +7/-6 (`AGENTS.md` +3/-2, `test-perspectives.md` +1/-1, `writing-rules.md` +3/-3). develop 병합 커밋 `65bcfb4539`, `ad97ff6be6`은 룰북을 건드리지 않음. PR 전체 diff는 develop merge-base `ad97ff6be6` 대비 세 파일 +16/-6.
- 마지막 배포 `3bda99cb14`는 `AGENTS.md` :48 낱말 정리뿐(`to make it` -> `makes`, `dropped`, `or TC` 추가).
- 원본: `~/dev/cubrid-tc-ex-worktree/develop`에서 `pull/5842/head` fetch, `gh api` contents로 head 세 파일(`.git_ignored_dir/scratch/pr5842/r5/*.head`).
- runner job 메모리 요청 3.2Gi는 PR 본문 사실이고 규칙 문장에 숫자가 없어 확인하지 않음.
- 엔진 빌드/CTP 없음(문서 PR).

## Existing Comments

| 코멘트 | 상태 |
|---|---|
| :74 스레드 (4928480062 ... tw-kang 4999732631 / 4999732848 / 4999733108) | 반영 확인, 답글 후 resolve |
| :39 스레드 | r4에서 resolve |
| tw-kang 7908901164 Resolve 요청 | :74 처리로 끝남 |
| swi0110 리뷰 1~6 (7908895570) | swi0110 스레드, 내용은 위 표에서 사실 확인 |
