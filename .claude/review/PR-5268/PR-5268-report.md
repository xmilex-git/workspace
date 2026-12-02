# PR #5268 코드 리뷰 보고서

**PR:** [CUBRID/cubrid-testcases-private-ex#5268](https://github.com/CUBRID/cubrid-testcases-private-ex/pull/5268)
**제목:** [CBRD-27217] Extend shell testcase for QFILE_LIST_ID leak in row-by-row parallel heap scan
**작성자:** ssihil
**HEAD SHA:** `f45cd50ca` (develop merge-base `0b046d9fa`)
**JIRA:** CBRD-27217 (Correct Error, Test; 엔진 PR CUBRID/cubrid#7656 `4c59c568f` 머지 완료, 기존 TC PR #4359 머지 완료) / 연관: 없음
**TC PR:** 이 PR 자체가 TC 확장·수정 PR (`shell/_06_issues/_26_2h/cbrd_27217/cases/cbrd_27217.sh` 1개 파일, +76/-23)
**리뷰 일시:** 2026-11-30
**리뷰 결정:** `CUBRID/cubrid-testcases-private-ex#5268` Approve (인라인 제안 2건: `cbrd_27217.sh:382`, `cbrd_27217.sh:77`), 엔진 PR 리뷰 없음(머지 완료)

> **TL;DR** (Non-blocking): 기존 12개 판정을 유지하면서 `XASL_SNAPSHOT` 경로에 닿는 검사 4개(이슈 원질의, `GROUP BY`, 분석 함수, `UNION ALL`)를 더하고 룰북 위반(`exit 0`, `WINDOWS_NOT_SUPPORTED`, `deletedb < /dev/null`, 20M 볼륨)을 고쳤으며, 최신 `develop` `fe55e3d2ee` 컨테이너 CTP에서 `optdebug`(25초)와 `release`(18초) 모두 16/16 OK로 통과한다. 새로 넣은 검사 13(382행)이 `[ ]` 안에 명령 치환 `` `expr 200 \* ${loop_runs}` ``을 직접 넣었고, `do_cleanup`(77행)이 `optdebug` 서버 종료 시 생기는 `finalize_dump.txt`(43,526바이트)를 지우지 않아 두 곳을 고치면 더 깔끔하다.

## Summary

- **변경 요약**: `shell/_06_issues/_26_2h/cbrd_27217/cases/cbrd_27217.sh`에 `QFILE_LIST_ID`(임시 리스트 파일 메타데이터 구조체, 184바이트) 누수 검사 4건(검사 11~14)을 추가하고, 기존 검사 11·12를 15·16으로 밀었으며, `shell/rules/writing-rules.md`에 맞춰 중단 경로 `exit 1`, `WINDOWS_NOT_SUPPORTED` 제거, `deletedb < /dev/null`, 20M 볼륨 크기, 설명 블록 2행 시작을 적용한다.
- **주요 이슈**: 382행의 `[ ]` 안 직접 명령 치환(룰북 위반 1건)과 `optdebug`(assert를 켠 디버그 빌드) 실행 뒤 남는 `finalize_dump.txt` 미삭제(1건). 기존 `bagus-kim` 코멘트 2건(16행 설명 문구, 371행 `GROUP BY` 1그룹만 검사)은 아직 미반영 상태다.
- **확인 필요 사항**: 없음.

---

## Findings

### Non-blocking (should consider)

- `shell/_06_issues/_26_2h/cbrd_27217/cases/cbrd_27217.sh:382, 385` -- PR 본문이 "적재 확인의 명령 치환을 변수에 담아 `[ ]`로 비교"(`shell/rules/writing-rules.md` "Script": 명령 치환 결과를 변수에 담은 뒤 기본값과 함께 따옴표로 감싸 `[ ]`에 전달)로 130행을 고치면서, 새로 추가한 검사 13의 382행에서는 `` `expr 200 \* ${loop_runs}` ``을 `[ ]` 안에 직접 넣었고 385행에서도 같은 `expr`을 한 번 더 돌린다. `expected_anl_rows=\`expr 200 \* ${loop_runs}\``로 한 번 계산해 두 곳에 `"${expected_anl_rows}"`로 쓰면 룰북과 중복 호출이 함께 정리된다.
  ```bash
  if [ "${verdict}" = "OK" ] && [ "${anl_rows:-0}" -eq `expr 200 \* ${loop_runs}` ]; then
      write_ok "analytic_no_list_file_growth"
  else
      write_nok "analytic_no_list_file_growth : ${verdict}, ${anl_rows} rows with count 200 (expected `expr 200 \* ${loop_runs}`) (CBRD-27217: QFILE_LIST_IDs leaked under an analytic function)"
  ```
- `shell/_06_issues/_26_2h/cbrd_27217/cases/cbrd_27217.sh:77` -- `enable_memory_monitoring=yes`를 켠 `optdebug` 서버는 `cubrid server stop` 때 작업 디렉터리(`cases/`)에 `finalize_dump.txt`를 남긴다(`src/base/memory_monitor_sr.cpp:302`, `fe55e3d2ee` `optdebug` CTP 실행에서 43,526바이트 파일 잔존 확인). 기존 #4359에서 넘어온 줄이지만 이 PR이 `do_cleanup`을 룰북에 맞춰 고치는 중이므로 `rm -f` 목록에 `finalize_dump.txt`를 더하면 `optdebug` 실행 뒤 `cases/`에 임시 파일이 남지 않는다(`shell/_25_unstable/_39_fig_cake/cbrd_25278_memmon/cbrd_25278_option/cases/cbrd_25278_option.sh:230-232`와 같은 방식).
  ```bash
      cubrid deletedb ${dbname} > /dev/null 2>&1 < /dev/null
      rm -rf ${dbname}
      rm -f *.sql *.log mm_*.txt csql.err
  ```

## JIRA -> Engine PR

엔진 PR #7656(`CBRD-27217`, `4c59c568f`, 2026-08-14)과 기존 TC PR #4359(2026-10-13)는 모두 `develop`에 머지됐다. 이 PR은 JIRA 2026-11-25 QA 검토 코멘트(표준권고 hard)와 TC 보강 요청을 반영하는 TC 전용 PR이다.

| 항목 (CBRD-27217 JIRA / 첨부 `test.md` / QA 코멘트) | PR #5268 상태 | 판정 |
|---|---|---|
| QA 표준권고(hard): 중단 경로 `exit 0 -> exit 1` | `abort_test`(85행) `exit 1`로 변경, 검사 1 실패 경로(248행)도 `abort_test`로 통일 | 충족 |
| QA 표준권고(hard): 신규 TC `WINDOWS_NOT_SUPPORTED` 제거 | 57~58행 삭제 | 충족 |
| 이슈 원질의 및 `test.md` T2 (`select * from t limit 1000`) | 검사 11 추가 (`any` gather, 1000행 x 20회, `cubrid memmon`(할당 위치별 미해제 바이트를 출력하는 메모리 모니터) `list_file.c` 합 비교; `develop` `fe55e3d`에서는 `mergeable list` 회귀 가드) | 충족 |
| `test.md` T1 (병렬 vs `NO_PARALLEL_SCAN` 결과 일치) | 기존 검사 2(집계 질의 비교) 유지; `LIMIT` 무정렬 비결정성 사유 본문 명시 | 충족 |
| `XASL_SNAPSHOT`(병렬 힙 스캔 결과를 워커별 리스트 파일에 담아 메인 스레드가 한 행씩 읽는 수집 방식, trace `gather: row by row`) 해제 경로 추가 모양 | 검사 12(`GROUP BY`), 13(분석 함수), 14(`UNION ALL` 양쪽 암) 추가; 파생 테이블·CTE·상관 부질의·NL 조인·index/list 제외 사유는 `px_scan.cpp:1475, 2136`과 일치 | 부분 (`GROUP BY` 3그룹 검사 미반영: Existing Comments, 382행 Non-blocking 1건) |

## TC PRs

| 시나리오 | 근거 | 판정 |
|---|---|---|
| 기존 검사 1~10, 15(구 11), 16(구 12) 보존 | 질의·판정 변경 없음, `fe55e3d2ee` `optdebug`·`release` 컨테이너 CTP에서 모두 OK | 통과 |
| 검사 11 (`select * from t limit 1000;`) | `fe55e3d2ee` trace `parallel workers: 4, gather: mergeable list`, 20회 모두 1000행, `growth=0` OK; 수정 전 `11.5.0.2431-198b42a` PR 표 `+16,000` NOK | 통과 |
| 검사 12 (`GROUP BY` + `ROWNUM`) | `fe55e3d2ee` trace `parallel workers: 4, gather: row by row`, `GROUPBY` 확인, `growth=0` OK; 수정 전 `2431` PR 표 `+16,016` NOK. 다만 결과 행 판정이 `2 200` 1그룹만 검사(`bagus-kim` 미해결 코멘트) | 부분 (Existing Comments) |
| 검사 13 (`count(*) over ()` + `ROWNUM`) | `fe55e3d2ee` trace `parallel workers: 4, gather: row by row`, `ANALYTIC #1` 확인, `anl_rows=4000`(200 x 20), `growth=0` OK; 수정 전 `2431` PR 표 `+16,032` NOK. 382행 `[ ]` 안 명령 치환 | 부분 (Non-blocking 1건) |
| 검사 14 (`UNION ALL` 양쪽 암 `row by row`) | `fe55e3d2ee` trace `UNION (parallel workers: 2)` 아래 두 `SCAN` 모두 `parallel workers: 4, gather: row by row`, `row_by_row_scans=2`, `uni_first_rows=20`, `growth=0` OK (`px_worker_manager_global.cpp:113`상 힙 스캔은 워커 2개 미만을 예약하지 않으므로 `gather: row by row` 2회 출현만으로 두 암의 병렬 스캔이 확인됨); 수정 전 `2431` PR 표 `+32,016` NOK | 통과 |
| 룰북 정비 (`deletedb < /dev/null`, 20M 볼륨, 설명 2행, `loaded` 변수화) | 20M 볼륨 자동 확장으로 `optdebug`(25초)·`release`(18초) 모두 정상 적재·정리 확인; 16행 설명 문구 불일치는 `bagus-kim` 코멘트, 77행 `finalize_dump.txt`는 Non-blocking | 부분 (Non-blocking 1건, Existing Comments 1건) |

TC 파일 검토:
- `bash -n` 통과, CTP 전역 변수 덮어쓰기 없음, `write_ok`/`write_nok` 인자에 확장되는 glob 문자 없음(385행 `\*`는 백틱 `expr` 평가 뒤 `4000`으로 치환됨), `.result` 16판정 + CTP 타임스탬프 1줄 = 17줄 일치.
- 판정: Blocking 없음. 기존 `bagus-kim` 코멘트 2건과 Non-blocking 2건(382행, 77행) 반영 여부 확인 뒤 승인 가능.

## TLA+ Verification

- 판정: 면제 (TC 전용 PR로 엔진 실행 구문 변경 없음; 사용자 요청으로 TLA+ 검증 제외)

## Runtime Verification

| 실행 | 빌드 (SHA, `libcubrid.so` sha256 앞 16자) | 종류 | TC ref | 결과 |
|---|---|---|---|---|
| 로컬 컨테이너 CTP (`just ctp shell _06_issues/_26_2h/cbrd_27217`, pin `data_buffer_size=512M,parallelism=4,max_parallel_workers=100`) | `fe55e3d2ee` (`aa5d96f5c1dcda72`) | `optdebug` | PR #5268 HEAD (`f45cd50ca`) | **PASSED 16/16 OK** (25초, 코어 0개, `cases/finalize_dump.txt` 43,526B 잔존) |
| 로컬 컨테이너 CTP (`just ctp shell _06_issues/_26_2h/cbrd_27217`, 동일 pin) | `fe55e3d2ee` (`b0a850cb464e8ed6`) | `release` | PR #5268 HEAD (`f45cd50ca`) | **PASSED 16/16 OK** (18초, 코어 0개, 잔존 파일 없음) |
| 로컬 컨테이너 trace 확인 실행 (검사 11~14 `trace_*.log` 출력) | `fe55e3d2ee` (`b0a850cb464e8ed6`) | `release` | PR #5268 HEAD + trace 출력 | 11: `workers: 4, mergeable list`; 12: `workers: 4, row by row` + `GROUPBY`; 13: `workers: 4, row by row` + `ANALYTIC #1`; 14: `UNION workers: 2` + 두 `SCAN` 각 `workers: 4, row by row` |
| 작성자 검증 (PR 본문, `cubridci:test_rl8.10`) | `11.5.0.3116-509ca2c`, `11.5.0.3094-435b0b7`, `11.5.0.2431-198b42a` | `release` / `debug` | `f45cd50ca` | 수정 후 6회 모두 16/16 OK; 수정 전 `2431` 11/16 NOK (검사 3~9, 11~14 누수 `+4,000`~`+80,000`B) |

## Existing Comments

| 작성자 | 위치 / 내용 | 상태 |
|---|---|---|
| `bagus-kim` | `cbrd_27217.sh:16` -- 설명이 `growth of exactly 0`이라 적었으나 `not_grown()`(`0\|-[0-9]*`)과 검사 3(`-le 0`)은 0 이하를 허용하므로 `0 or less (not_grown)`로 맞추자는 제안 | 미답변 / 미반영 (Approve와 함께 게시) |
| `bagus-kim` | `cbrd_27217.sh:371` -- `GROUP BY` 결과 `v = 0, 1, 2` 세 그룹 중 `2 200` 한 행만 검사하므로 세 그룹 모두(`3 * loop_runs`) 확인하자는 제안 | 미답변 / 미반영 (Approve와 함께 게시) |
