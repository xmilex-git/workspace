# PR #5815 코드 리뷰 보고서 (r2, 증분)

**PR:** [CUBRID/cubrid-testcases-private-ex#5815](https://github.com/CUBRID/cubrid-testcases-private-ex/pull/5815)
**제목:** [CBRD-27819] Add shell testcase for the result cache hash of NUMERIC and BIT bind values
**작성자:** swi0110
**HEAD SHA:** `1bde5151852c59347719067a92dcf15ac05731e6` (r1 리뷰 `f23bebef` 이후 커밋 1개)
**JIRA:** CBRD-27819 (Improve Function/Performance, Fix Version guava)
**TC PR:** 엔진 PR CUBRID/cubrid#8349 는 2026-11-06 머지(2b3bb625). 이 PR 은 사후 TC 전용 PR.
**리뷰 일시:** 2026-12-16
**리뷰 결정:** private-ex#5815 APPROVE (review 6365519512, 1bde5151)

> **TL;DR** (Non-blocking): 증분은 shell_perf TC 하나다. DOUBLE/FLOAT 변환과 ROUND·TRUNC·FLOOR·CEIL 의 시간을 같은 csql 세션의 기준 질의 시간으로 나눠 판정한다. 최신 develop release 에서 OK 6/6(2회), 8349 머지 직전 release 에서 NOK 6/6 으로 두 빌드를 가르고, 기준 질의는 두 빌드에서 시간이 같다.

## Summary

- **변경 요약**: `shell_perf/_40_guava/cbrd_27819/cases/cbrd_27819.sh` 추가(131행). 2,000,000행을 독립 모드(SA)로 스캔하는 질의 6개를 기준 질의 `b = d` / `cast(b as varchar)` 와 비율로 비교. ssihil 코멘트 7726977399 의 제안을 반영(답글 7760304433).
- **주요 이슈**: 없음
- **확인 필요 사항**: 없음

---

## Findings

없음

## JIRA -> Engine PR

엔진 PR 8349 는 머지되어 대상이 아니다. 아래 TC 표에서 JIRA 의 성능 항목만 본다.

## TC PRs

시나리오 = JIRA Description 의 성능 항목(27-31행) + QA 댓글(2026-11-25)의 "성능 검증 필요". r1 의 해시 분포 시나리오는 r1 에서 충족.

| 시나리오 | 근거 | 판정 |
|---|---|---|
| DOUBLE -> NUMERIC 변환 (`b = cast(d as numeric(38,0))`) | verdict 1 | 충족 |
| FLOAT -> NUMERIC 변환 | verdict 2 | 충족 |
| DOUBLE / FLOAT -> 문자열 변환 (`_dtoa` 제거) | verdict 3, 4 | 충족 |
| ROUND, TRUNC, FLOOR, CEIL (문자열 왕복 제거) | verdict 5, 6 | 충족 |
| 정수와 NUMERIC 비교, scale 이 다른 NUMERIC 비교, 덧셈·곱셈 | 헤더 Not covered 와 PR 본문: 스캔 시간이 대부분이라 비율 차이가 작음(`b = n` 1.35 -> 1.01) | 제외 근거 타당 |

파일 검토 (`references/shell-rules.md` 25 와 기존 shell_perf TC 대조):
- 배치 `shell_perf/_40_guava/cbrd_27819/` 는 이슈 유형(Improve)과 같다. debug 빌드 건너뛰기는 기존 shell_perf TC 와 같은 `parse_build_version` + `IGNORE_TEST_PERFORMANCE` 형태다.
- 이 수정에는 옛 경로를 켜는 힌트나 파라미터가 없어 쌍둥이(twin) 비교를 할 수 없다. 대신 수정이 바꾸지 않은 기준 질의를 같은 세션에서 잰다. JIRA 69행 명령어 수 비율이 `b = d` 0.997, `cast(b as varchar)` 0.996 이고, 2b3bb625 가 바꾼 문자열 변환은 `tp_ftoa_buffer`·`tp_dtoa_buffer` 뿐이다. 아래 실행에서도 기준 질의 시간이 두 빌드에서 같다.
- 상한과 측정값의 거리: 수정 후 최댓값보다 49% 이상 높고, 수정 전(f846c363) 최솟값보다 29% 이상 낮다(verdict 6: 1.88 / 2.8 / 3.97).
- 상태 확인: 모든 실행이 2,000,000행을 세야 비율을 계산한다(`min_sec` 의 `n == runs`). 실패한 질의는 첫 ERROR 줄을 NOK 메시지에 남긴다.
- 정리: `cleanup` 이 DB, `run.sql`, `*.log`, `csql.*` 를 지운다. abort 경로는 `write_nok <file>` 로 로그 내용을 `.result` 에 남긴다(CTP `write_nok` 가 파일이면 `cat`).

판정: TC 승인.

## TLA+ Verification

해당 없음 - 증분은 TC 파일 1개(`shell_perf/.../cbrd_27819.sh`) 추가뿐이고 엔진 diff 가 없다.

## Runtime Verification

모두 `just ctp shell_perf _40_guava/cbrd_27819`, `TC_REF=refs/pull/5815/head` (1bde5151852c), 컨테이너 1 shard, 이 공유 호스트(32 코어)에서 실행. 이 호스트의 비율은 방향만 보여 준다.

| 빌드 | 종류 | libcubrid sha256 (앞 16자) | ratio 1-6 | 결과 |
|---|---|---|---|---|
| develop 264aad60 (11.5.0.3503, CI tarball), 1회차 (load 28, 빌드 동시) | release | 29a1de41fb090bfd | 1.81 1.93 0.75 0.70 2.11 1.88 | OK 6/6, 71 s |
| 같은 빌드, 2회차 (load 12) | release | 29a1de41fb090bfd | 1.58 1.75 0.74 0.68 1.84 1.65 | OK 6/6, 68 s |
| f846c363 (11.5.0.2837, 8349 머지 직전, 로컬 빌드) | release | 06f84a1d715dee90 | 9.42 6.85 2.80 2.13 5.28 3.97 | NOK 6/6, 152 s |

- 기준 질의 시간: `b = d` 수정 전 0.478 s, 수정 후 0.487 / 0.518 s. `cast(b as varchar)` 1.394 s, 1.401 / 1.435 s.
- verdict 5, 6 의 수정 전 비율(5.28, 3.97)은 PR 본문의 수정 전 범위(2780 빌드, 5.6~6.3, 4.3~4.7)보다 낮지만 상한과 거리가 있다.
- 실행 디렉터리: `~/ctp-run-out/workspace/shell_perf-20261216T053448Z-3512696`, `shell_perf-20261216T054204Z-3558666` (develop), `shell_perf-20261216T053925Z-3546993` (수정 전). 코어 0.
