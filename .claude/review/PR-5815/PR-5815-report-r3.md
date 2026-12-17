# PR #5815 코드 리뷰 보고서 (r3, 증분)

**PR:** [CUBRID/cubrid-testcases-private-ex#5815](https://github.com/CUBRID/cubrid-testcases-private-ex/pull/5815)
**제목:** [CBRD-27819] Add shell testcase for the result cache hash of NUMERIC and BIT bind values
**작성자:** swi0110
**HEAD SHA:** `f8e346059188a552c19d2234370938a00c91f599` (r2 리뷰 `1bde5151` 이후 커밋 2개: 30e20768a7, f8e3460591)
**JIRA:** CBRD-27819 (Improve Function/Performance, Fix Version guava)
**TC PR:** 엔진 PR CUBRID/cubrid#8349 는 2026-11-06 머지(2b3bb625). 이 PR 은 사후 TC 전용 PR.
**리뷰 일시:** 2026-12-17
**리뷰 결정:** private-ex#5815 APPROVE (f8e34605)

> **TL;DR** (Non-blocking): 증분 두 커밋은 shell_perf TC 의 설명 heredoc(`:<<'DESCRIPTION'`, 실행되지 않는 주석 블록) 8줄만 바꿨고 실행 코드는 0줄 바뀌었다. 새로 적은 f846c363 비율 6개는 r2 에서 리뷰어가 잰 값과 같고, 최신 develop release 에서 새 head 가 OK 6/6 이다.

## Summary

- **변경 요약**: 수정 후 비율 범위를 10회 측정으로 넓힘(30e20768a7: 1.65~1.78, 1.79~2.03, 0.67~0.74), 8349 머지 직전 f846c363 의 비율 6개와 "여유가 가장 작은 판정은 6" 두 줄 추가(f8e3460591, bagus-kim 코멘트 4942945737 반영).
- **주요 이슈**: 없음
- **확인 필요 사항**: 없음

---

## Findings

없음

## develop 대비 달라지는 것

해당 없음 - 엔진 diff 가 없는 TC 전용 PR 이고, 증분은 주석 블록만 바꾼다.

## TC PRs

r1(해시 분포 시나리오), r2(성능 시나리오 6개 + 제외 3개) 판정을 그대로 둔다. 증분 검토:

| 항목 | 근거 | 판정 |
|---|---|---|
| 실행 코드 불변 | heredoc 밖 100줄 diff 0줄, 전체 diff 8줄(3줄 교체 + 2줄 추가), `bash -n` 통과, 비 ASCII 0줄 | 충족 |
| f846c363 = 8349 머지 직전 | 2b3bb62543 의 부모가 f846c36344 | 충족 |
| f846c363 비율 9.42, 6.85, 2.80, 2.13, 5.28, 3.97 | r2 보고서 Runtime Verification 표(release, 로컬 빌드)와 같음 | 충족 |
| "Verdict 6 has the smallest margin" | 수정 전 값 / 상한: v6 1.42, v5 1.55, v4 1.78, v3 1.87, v2 1.96, v1 3.14. 절대 차로는 v4(0.93)가 v6(1.17)보다 작지만, 판정 값이 시간의 비율이라 배율로 읽는 것이 맞고 문장이 3.97 과 2.8 을 함께 적는다 | 충족 |
| 수정 후 범위 | PR 본문 표와 같음 | 충족 |

판정: TC 승인 유지.

## TLA+ Verification

해당 없음 - 증분은 TC 파일 1개의 주석 블록 변경뿐이고 엔진 diff 가 없다.

## Runtime Verification

`BUILD=<develop ac6dd56b release> TC_REF=refs/pull/5815/head just ctp shell_perf _40_guava/cbrd_27819`, 컨테이너 1 shard, 이 공유 호스트(32 코어, load 16)에서 실행.

| 빌드 | 종류 | testcase | libcubrid sha256 (앞 16자) | ratio 1-6 | 결과 |
|---|---|---|---|---|---|
| develop ac6dd56b (11.5.0.3521, CI tarball) | release | f8e346059188 | 59a525a185718a49 | 1.53 1.59 0.73 0.66 1.80 1.66 | OK 6/6, 75 s, 코어 0 |

- 기준 질의 시간: `b = d` 0.643 s, `cast(b as varchar)` 1.708 s.
- 실행 디렉터리: `~/ctp-run-out/workspace/shell_perf-20261217T003019Z-1378480`.

## Existing Comments

bagus-kim 코멘트 4942945737(설명 블록에 f846c363 비율 추가 제안)은 f8e346059 로 반영됐고 작성자가 답글 4955284688 을 달았다. 스레드 해결은 bagus-kim 몫이라 답글을 달지 않는다.
