# PR #5842 코드 리뷰 보고서 (r4, 증분)

**PR:** [CUBRID/cubrid-testcases-private-ex#5842](https://github.com/CUBRID/cubrid-testcases-private-ex/pull/5842)
**제목:** [CUBRIDQA-1686] Add the shell rules on ptrace tools, other TCs' cases, executables, heavy TCs and title words
**작성자:** tw-kang (draft)
**HEAD SHA:** `90bf468114` (r3 `202cf414df` 이후: `82e68df2d3` develop 병합, `90bf468114` :39/:74 반영)
**계기:** tw-kang 답글 4건(4998883855, 4998884089, 4998884317, 4998884556)과 Resolve 요청 7906858163 (2026-12-21 08:56Z)
**리뷰 일시:** 2026-12-21
**리뷰 결정:** :39 스레드 resolve (`PRRT_kwDOA0FNUc7EWlBU`, 반영 확인). :74는 사용자 답(12-21, A: 12-15 전면 금지를 바꿔 조건부 gdb 허용을 받아들임)에 따라 comments-r4의 A 게시: 답글 4999103610 (release 문장), 4999103862 (pstack/gstack/gcore, VM daily attach 사실), head `90bf468114`. cubrid-tc-author P20과 `references/judge.md`를 같은 결정으로 고침

> **TL;DR** (작성자 확인 필요): :39는 r2 제안대로 `strace` 예시가 빠져 resolve했다. :74는 ssihil 제안 네 항목을 받아 gdb를 조건부로 허용했고, 인용 사실은 모두 맞다. 다만 이유 문장이 debug 전용 사실을 gdb의 이유로 엮어 release 빌드를 gdb로 보내는 것으로 읽히고, `gdb -p`와 같은 attach인 pstack/gstack/gcore만 이유 없이 금지한다.

## Summary

- **변경 요약**: :39 예시 `strace, tcpdump` -> `tcpdump`. :74 "ptrace 도구 금지" -> "fault injection 먼저, 안 되면 gdb + 규칙 셋(함수 호출 금지, gdb 실패 시 `write_nok`, VM daily `ptrace_scope` 1이면 `gdb --args`), strace/ltrace/pstack/gstack/gcore 금지"
- **새 사실**: VM daily 12월 shell/shell_debug에서 `cbrd_27494`(`gdb -p`로 cub_master attach, 실패 시 NOK) 30/30 OK, 장비 17대 -> 지금 VM daily에서 attach는 된다
- **확인 필요 사항**: 없음 (사용자 12-21: 조건부 gdb 허용을 받아들임)

---

## Findings

### Non-blocking (should consider)

1. `shell/rules/writing-rules.md`:74 -- "Fault injection runs only on a debug build and only at a point where the engine has its code, so `gdb` stays for the points it does not reach."가 debug 전용 사실을 gdb의 이유로 엮는다.
   - 굵은 규칙 "use `gdb` only when it [fault injection] cannot"와 함께 읽으면, fault injection이 상태를 만들지 못하는 release 빌드는 gdb로 간다.
   - 규칙의 예 `cbrd_28061`은 반대로 한다: release에서는 fault를 걸지 않고 description block에 "Test (release builds): there are no faults, so the TC cannot see the bug"(:39)라고 적는다(`is_debug`, :53).
   - swi0110 리뷰 2번이 요청한 문장(release에서 무엇을 검사하는지 description block에 적기)이 이 자리에 없다. 두 사실을 나눠 쓰자는 제안.
2. `shell/rules/writing-rules.md`:74 -- `pstack`, `gstack`, `gcore`를 금지하는 이유가 없고, 셋은 허용된 `gdb -p`와 같은 attach다.
   - CI 이미지 `/usr/bin/gstack`(= `pstack`): `$GDB --quiet -nx $GDBARGS /proc/$1/exe $1` + `thread apply all bt`. `/usr/bin/gcore`: `-ex "attach $pid" -ex "gcore $name.$pid" -ex detach`. 함수 호출 없음.
   - 이유 문장은 strace/ltrace(이미지에 없음)만 설명한다. `bug_bts_14982`의 `pstack ${server_pid}`는 금지, 같은 gdb 8.2로 같은 attach를 하는 `gdb -batch -nx -p ${server_pid} -ex "thread apply all bt"`는 허용.
   - `ptrace_scope` 조건: VM daily 12월 결과에서 `cbrd_27494`가 장비 17대에서 30/30 OK, pstack TC 4개도 OK. 지금 장비에서 조건이 참인 곳이 없다. 사실을 Operational facts의 VM daily 항목에 적고, 세 도구는 gdb 규칙을 따르게 하자는 제안.

## develop 대비 달라지는 것

r3 이후 증분만 (develop 병합 `82e68df2d3`은 PR diff에 아무것도 더하지 않음: 3파일 +4/-3, +3/-1, +8/-2로 r2와 같음).

| 형태 | r3 head `202cf414df` | head `90bf468114` | 필요한가 |
|---|---|---|---|
| :39 TC 밖 도구 예 | `strace` 또는 `tcpdump` | `tcpdump` | 필요 (r2 제안) |
| :74 gdb | ptrace 도구로 금지 | fault injection이 못 만들 때 규칙 셋을 지켜 허용 | 규칙 주인 결정 (ssihil 제안 1~4) |
| :74 pstack/gstack/gcore | 금지 (ptrace 도구) | 금지, 이유 없음 | Finding 2 |
| :74 이유 | "ptrace를 허용하는 머신에서만" | FI debug 전용/코드 필요, CI 함수 호출 실패, `cbrd_27194` `write_ok`, 이미지에 strace/ltrace 없음 | 필요 (r1 제안), 단 Finding 1 |
| :74 vgdb 문장 | vgdb attach도 규칙 안 | 문장 삭제 | gdb 허용에 따른 정리 |

## TC PRs

이 PR 자체가 TC repo 문서 PR. 엔진 PR 없음. 이번 라운드가 인용한 사실:

| 주장 | 근거 | 판정 |
|---|---|---|
| `fault_injection.h` :33 `#if !defined(NDEBUG)`, :39 `#else`, :43 `FI_TEST` -> `(NO_ERROR)` | `CUBRID/cubrid` develop `7decf9e937` | 맞음 |
| run 48094161802 shard 16 `feedback.log`에 `Couldn't write extended state status: Bad address` | 아티팩트 서버 `feedback.log` 9줄 (cbrd_27494) | 맞음 |
| `cbrd_27194.sh` 53~57행 gdb 실패 시 `write_ok` | head `90bf468114` 파일 :53-:57 | 맞음 |
| `cbrd_28303`이 gdb로 `log_commit_local ()` 안에서 T1을 세움, 그 함수에 FI 없음 | TC description :8-:25, code-index `log_commit_local` 본문에 `FI_` 없음 | 맞음 |
| `cbrd_28061`이 `fault_injection_ids`(200003)로 할당을 세움 | TC :24, :52, :144 | 맞음 |
| 리뷰 반영 2 (:39 `strace` 제거) | head :39 | 맞음 -> resolve |
| 리뷰 반영 4 "네 항목을 그대로" | 항목 4의 "값을 확인하고"가 빠짐 | 부분 (Finding 2) |

## TLA+ Verification

해당 없음: diff는 `shell/` 아래 markdown 세 파일만 바꾸고 엔진 코드가 없다.

## Runtime Verification

- 증분 diff: `202cf414df`..`90bf468114` 룰북 세 파일 중 `writing-rules.md`만 +2/-2.
- CI 이미지 `cubridci/cubridci:test_rl8.10`에서 `podman cp`로 `/usr/bin/{pstack,gstack,gcore}`를 꺼내 읽음(`.git_ignored_dir/scratch/pr5842/r4/img/`).
- VM daily: QA 결과 DB `qaresu`(`shell_main`/`shell_items`), category shell + shell_debug, 2026-12-03 ~ 12-19. `cbrd_27494` OK 30/30(각 15), env_node 17개(192.168.1.104-106, 192.168.2.129-151). 12-17~12-19 4회에서 bug_bts_13474/14982/17519/13845, cbrd_28303, cbrd_27194도 모두 OK(`qa-27494-dec.tsv`).
- `cbrd_27494`의 attach: `attach_gdb`가 `gdb -batch -nx -x $1 -p $3`로 `$master`(cub_master, gdb의 자손 아님)에 붙고, 마커가 없으면 `abort_tc "gdb did not attach"`(:456, :478). 엔진에 `PR_SET_PTRACER` 호출 없음(develop `git grep`). -> VM daily의 `shell` 사용자는 자손 아닌 프로세스에 attach할 수 있다.
- 엔진 빌드/CTP 없음(문서 PR).

## Existing Comments

| 코멘트 | 상태 |
|---|---|
| :39 스레드 (4928480078 / 4956237258 / tw-kang 4998884089) | 반영 확인, resolve함 |
| :74 스레드 (4928480062 ... ssihil 4957357878 / tw-kang 4998883855, 4998884317, 4998884556) | 사용자 답 A, 답글 4999103610, 4999103862 |
| tw-kang 7906858163 Resolve 요청 | :39만 처리 |
