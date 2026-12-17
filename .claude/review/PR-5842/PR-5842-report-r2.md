# PR #5842 코드 리뷰 보고서 (r2, 증분)

**PR:** [CUBRID/cubrid-testcases-private-ex#5842](https://github.com/CUBRID/cubrid-testcases-private-ex/pull/5842)
**제목:** [CUBRIDQA-1686] Add the shell rules on ptrace tools, other TCs' cases, executables, heavy TCs and title words
**작성자:** tw-kang (draft)
**HEAD SHA:** `202cf414df` (r1 `ae72569193` 이후: `83153593b7` 문구, `13e2597aa1` develop 병합, `202cf414df` :39 반영)
**JIRA:** CUBRIDQA-1686 (QA 이슈) / 연관: CUBRIDQA-1505
**TC PR:** 이 PR 자체가 TC repo 문서 PR. 엔진 PR 없음
**리뷰 일시:** 2026-12-17
**리뷰 결정:** COMMENT, 기존 스레드 답글 2건 (:39 반영 확인 + `strace` 예시, :74 미반영 확인). 리뷰 세션 판단(P41). 게시: review 6383879865 (`202cf414df`), 답글 4956237258 (:39), 4956237473 (:74)

> **TL;DR** (Non-blocking): :39 설치 절차는 r1 제안대로 고쳐졌다. 다만 새 문장이 설치 요청 예로 `strace`를 들어, 같은 파일 :74가 모든 shell TC에 금지한 도구를 요청 경로에 올린다. :74의 이유와 대안 문장(r1 스레드)은 답글도 수정도 없이 그대로다.

## Summary

- **변경 요약**: r1 이후 `writing-rules.md`:39가 "TC 자기 프로그램만 소스 커밋, TC 밖 도구는 소스 빌드 여부와 상관없이 CUBRIDQA 설치 요청"으로 바뀜. `shell/AGENTS.md`:37에서 squash 사실 중복 문장을 뺌(:35에 남음)
- **주요 이슈**: :39 예시 `strace`가 :74 금지와 부딪힘. :74 스레드 미반영
- **확인 필요 사항**: :74 스레드도 반영할 계획인지

---

## Findings

### Non-blocking (should consider)

1. `shell/rules/writing-rules.md`:39 -- TC 밖 도구의 예로 `strace`를 든다. 같은 파일 :74는 `strace`를 ptrace 도구로 모든 shell TC에서 금지한다.
   - :39: "For a tool or library from outside the TC, such as `strace` or `tcpdump`, open a CUBRIDQA issue ..."
   - :74: "Use no tool that attaches to a process through `ptrace`, such as `gdb`, `strace`, ..."
   - 결과: `cbrd_27093`처럼 `strace -p`가 필요한 TC 작성자는 :39를 따라 설치 이슈를 열고 회의 합의까지 받지만, :74 때문에 그 도구를 쓸 수 없다. 예를 `tcpdump`만 남기면 두 규칙이 맞는다.

### Questions for the author

1. `shell/rules/writing-rules.md`:74 -- r1 스레드(이유 "works only on a machine that allows `ptrace`"가 CI pod 사실과 다름, 대안을 fault injection 한 문장으로)는 `202cf414df`에서 문장이 그대로이고 답글이 없다. PR 본문 "리뷰 반영"도 :39만 적는다. swi0110 리뷰 2번(fault injection은 `NDEBUG` 빌드에서 꺼짐)과 같은 문장이라 함께 고칠 수 있다.

## develop 대비 달라지는 것

r1 이후 증분만 적는다 (develop `988cf81212`..`develop`은 룰북 세 파일을 건드리지 않음, compare 37 커밋 중 0).

| 형태 | r1 head `ae72569193` | head `202cf414df` | 필요한가 |
|---|---|---|---|
| :39 설치 절차 범위 | 소스로 빌드할 수 없는 기계어 도구만 | TC 밖 도구 전부(소스 빌드 가능 포함) | 필요 (r1 제안 2) |
| :39 굵은 규칙 | "a program the TC needs"의 소스 | "the TC's own program"의 소스 | 필요 (외부 도구와 나눔) |
| `shell/AGENTS.md`:37 | squash 사실을 다시 적음 | 뺌, :35에 한 번 | 필요 (중복 제거) |

## TC PRs

| 규칙/주장 | 근거 | 판정 |
|---|---|---|
| r1 :39 제안 반영 | `83153593b7`..`202cf414df` diff 1줄(:39), 답글 4956130877 | 충족 |
| r1 :74 제안 반영 | :74 문장 `ae72569193`과 같음, 스레드 `PRRT_kwDOA0FNUc7EWlBL` 답글 없음 | 미반영 |
| squash 사실 한 번만 | :35에 "the squash merge keeps the PR title", :37에서 뺌 | 맞음 |
| PR 본문 "리뷰 반영" 1번 | :39 head 문장과 같음 | 맞음 |

판정: 증분은 r1 제안 2를 그대로 담았다. 남는 것은 Finding 1(:39 예시)과 Question 1(:74).

## TLA+ Verification

해당 없음: diff는 `shell/` 아래 markdown 세 파일만 바꾸고 엔진 코드가 없다.

## Runtime Verification

- 문서 증분이라 빌드/CTP를 돌리지 않았다. 증분 diff는 세 커밋의 파일을 `contents?ref=`로 받아 비교했다(`.git_ignored_dir/scratch/pr5842/r-*`): `ae72569193`->`83153593b7` `shell/AGENTS.md` 1줄, `83153593b7`->`202cf414df` `writing-rules.md` 1줄, 나머지 0줄.
- 전체 PR diff(`pr5842-202cf414.diff`) 변경 줄 17, 파일 3개(+4/-3, +3/-1, +8/-2)로 develop 병합 `13e2597aa1`이 PR diff에 끌고 온 것 없음.
- r1 증거(CI 이미지 도구 목록, gha-ci run 49492452648의 cbrd_27093/27194 OK)는 :74 스레드 근거로 그대로 유효.

## Existing Comments

| 코멘트 | 상태 |
|---|---|
| xmilex-git 4928480062 (:74) | 작성자 답 없음, 문장 그대로 |
| swi0110 이슈 코멘트 7758111122 (6건) + APPROVE(`83153593b7`) | 본문 "리뷰 반영"에 없음. 이 리뷰 범위 밖(P56), 2번만 Question 1과 같은 문장 |
