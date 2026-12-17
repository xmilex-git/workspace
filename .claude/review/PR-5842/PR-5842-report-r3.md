# PR #5842 코드 리뷰 보고서 (r3, :74 스레드 답글)

**PR:** [CUBRID/cubrid-testcases-private-ex#5842](https://github.com/CUBRID/cubrid-testcases-private-ex/pull/5842)
**제목:** [CUBRIDQA-1686] Add the shell rules on ptrace tools, other TCs' cases, executables, heavy TCs and title words
**작성자:** tw-kang (draft)
**HEAD SHA:** `202cf414df` (r2와 같음)
**계기:** ssihil 4957357878 (2026-12-17 04:42Z) -- 우리 r1 :74 스레드(4928480062)의 답글. r1이 든 금지 이유(gdb 8.2 함수 호출 실패, VM daily attach 권한)를 반박하고 gdb 전면 금지 대신 좁힌 규칙 4개를 제안
**리뷰 일시:** 2026-12-17
**리뷰 결정:** 스레드 답글 1건(사실 판정). 리뷰 세션 판단(P41). 우리 입장(사용자 12-15 결정: 금지 유지, fault injection만)은 바꾸지 않고, 사실이 받치는 범위와 방침만 남는 범위를 나눠 적음. 게시: 답글 4957521217 (`202cf414df`)

> **TL;DR** (작성자 확인 필요): ssihil이 든 사실 4개는 모두 맞다. 다만 함수 호출을 없앤 `cbrd_27494`가 복귀 뒤 CI 648 run 중 8번 case 6에서 gdb가 끝나지 않아 NOK였다. core 파일 분석은 ptrace를 쓰지 않아 위험 요인이 다르다.

## Summary

- **판정**: CI 기록과 이미지로 금지 근거가 서는 범위는 strace/ltrace, gdb 함수 호출, gdb 실패 시 `write_ok`, `ptrace_scope` 미확인 동안의 attach(`gdb -p`, pstack). `gdb --args` + breakpoint/메모리 쓰기는 방침만 남음
- **새 사실**: `cbrd_27494` case 6 flake 8/648, core 파일을 읽는 gdb(`cbrd_27406`)
- **확인 필요 사항**: 기존 gdb TC 15개와 열린 PR 처리 -- census(CUBRIDQA-1505 4780816)에서 QA에 이미 물은 질문과 같음

---

## Findings

### Questions for the author

1. `shell/rules/writing-rules.md`:74 -- "such as `gdb`"가 gdb 자체 금지로 읽힘. core 파일을 읽는 gdb(`cbrd_27406.sh`: `gdb -batch -nx -ex bt $CUBRID/bin/cub_server ${core}`)는 attach, XSTATE 쓰기, 함수 호출이 없음 -> 규칙 밖이라고 한 줄 더하자는 제안.

## ssihil 주장별 판정

| 주장 | 근거 | 판정 |
|---|---|---|
| develop `88956dabe`의 gdb TC 15개(이슈 11개) | census grep: 27139, 27346, 27406, 27494, 27549_inject/_kill, 28303, 28314, 28375, 28858, 27194, 27547 x4 | 맞음 |
| 나머지 14개는 gdb 없으면 NOK | 각 TC의 `command -v gdb` 가드 -> `write_nok`/`abort_tc`(27406 `gdb.fail`, 27547 `t27547_init` -> `write_nok`) | 맞음 |
| 28303/28314/28375/28858은 `gdb --args sh -c true` 검사 후 NOK | 각 파일의 `gdb_probe.log` + `abort_tc` | 맞음 |
| 27139/27494 격리(#5363, #5382) -> 함수 호출 제거(#5618, #5387) -> 복귀(#5683, #5593) | `gh pr view` 6건 모두 MERGED | 맞음 |
| 15개 중 `_25_unstable`에 있는 것 없음 | census 경로 | 맞음. 단 `cbrd_27494`는 복귀 뒤 flake (아래) |
| VM daily `ptrace_scope` 미확인 | census 4780816 본문 "확인하지 못했습니다" | 맞음 |
| scope 1이면 `gdb -p`만 막히고 `gdb --args`는 안 막힘 | Yama: scope 1은 PTRACE_ATTACH만 자손으로 제한, PTRACE_TRACEME 그대로. scope 2는 둘 다 CAP_SYS_PTRACE 필요 | 맞음 (1일 때). 15개 중 `gdb -p`는 27494 하나 |
| fault injection은 엔진에 코드가 있는 자리에서만 | census: FI_TEST 87곳, 없는 자리는 엔진에 더해야 함. #5870 r1: case 7-12 구간 FI 없음. CBRD-28909(sync point) Confirmed, hgryoo, 미해결 | 맞음 |

## develop 대비 달라지는 것

이번 라운드는 문서 변경 없음 (head `202cf414df` 그대로). r2 표 유효.

## TC PRs

이 PR 자체가 TC repo 문서 PR. 엔진 PR 없음. r2 판정 유효.

## TLA+ Verification

해당 없음: diff는 `shell/` 아래 markdown 세 파일만 바꾸고 엔진 코드가 없다.

## Runtime Verification

- census: private-ex `88956dabe`(ssihil 기준)에서 `git grep`(gdb/strace/ltrace/pstack/gstack/gcore/vgdb, 주석/답지 제외) -> 182줄, TC 22개 디렉터리(`.git_ignored_dir/scratch/pr5842/r3/census-88956dabe.txt`). gdb 실행 TC 15개, pstack 4개(bug_bts_13474/13845/14982/17519), strace 1개(27093).
- CI 기록: 아티팩트 서버 run 1,059건(2026-12-10 00:02 ~ 12-17 04:56 UTC) 중 shell verdict가 있는 756건의 `shell/collect/failed.list`와 `shell/plan/cases.list`.
  - `cbrd_27494` 원래 경로가 cases.list에 든 run 648건, failed.list 9건. 1건(48476858371)은 옛 버전(case 4-6 "Couldn't write extended state status: Bad address"). 8건은 case 6만 "gdb did not finish"(180 s + service stop 뒤 30 s에도 gdb 생존): 48499198900(CUBRID/cubrid#9106), 49132962760(#9125), 49258287725(#9180), 49322254727(develop dispatch f1d3d6f9be), 49455883390(#9167), 49523435631(#9247), 49818982411(#9291), 49970065841(#9207). total=1인 run 4건. ctp_log에 gdb 로그(`start_failure.log`) 없음 -> 원인 미확인.
  - 그 밖의 gdb TC 실패: 27139 1건(48513700992, 12-10), 27549 x3 한 run(49043486881, 그 run 실패 78건), 28303 1건(49211937808, 실패 5건). 원인 미조사, 답글에 쓰지 않음.
- 엔진 빌드/CTP 없음(문서 PR, 답글은 기존 TC와 CI 기록의 사실 판정).

## Existing Comments

| 코멘트 | 상태 |
|---|---|
| ssihil 4957357878 (:74, r1 스레드 답글) | 답글 4957521217로 답함 |
| xmilex-git 4956237473 (:74 r2), 4956237258 (:39 r2) | 작성자 답 없음 |
