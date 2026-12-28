# PR #5090 코드 리뷰 보고서 (r2, 증분)

**PR:** [CUBRID/cubrid-testcases#5090](https://github.com/CUBRID/cubrid-testcases/pull/5090)
**제목:** [CBRD-27819] Extends cbrd_27819 ... and add a parallel index scan testcase (11.5)
**작성자:** swi0110
**HEAD SHA:** `596664406ee3b2c0350ddc2ae5edbb35fdb7cca2` (r1 은 `afe408df`, 그 뒤 커밋 2개: b68858f7a, 596664406)
**JIRA:** CBRD-27819 (Improve, status Test). 엔진 PR CUBRID/cubrid#8349 는 2026-11-06 머지(2b3bb625).
**리뷰 일시:** 2026-12-16
**리뷰 결정:** testcases#5090 APPROVE (review 6366266344, 596664406), 인라인 없음

> **TL;DR** (Non-blocking): 증분 두 커밋은 r1 의 주석 제안과 ssihil 의 제안 두 건(c4n, INTEGER/NUMERIC(9,0) 키의 IN 목록)을 그대로 반영했다. 최신 develop 450e05e2 optdebug/release 에서 두 케이스 모두 OK, 8349 머지 직전 f846c363 에서 c4n 이 값 그대로 돌려줘 NOK 다. 새 지적은 없다.

## Summary

- **변경 요약**: `cbrd_27819.sql` 주석 3곳 고침 + c4n(행마다 계산되는 큰 음수 DOUBLE 자리) 추가, `cbrd_27819_parallel_index.sql` Case 2/3 에 IN 목록 `parallel(4)` 질의와 `no_parallel_scan` 쌍둥이 2쌍 추가. 답지 +55/-2.
- **주요 이슈**: 없음
- **확인 필요 사항**: 없음

---

## Findings

없음

## JIRA -> Engine PR

엔진 PR 8349 는 머지되어 이번 리뷰 대상이 아니다(r1 과 같음).

## TC PRs

r1 표(7행 모두 충족)에 증분 시나리오 3행을 더한다.

| 시나리오 | 근거 | 판정 |
|---|---|---|
| r1 주석 제안: "far below the BIGINT range" 를 실제 자리에 맞게 | b68858f7a, 헤더 7행/Coverage 23행/129행 고침. 129행은 "DOUBLE constants, two of them past the BIGINT range, BIGINT constants, and a BIGINT column" 로 c4j 상수와 맞는다 | 충족 |
| 행마다 계산되는 큰 음수 DOUBLE 자리(`-1e19 - id`, `-2e14 - id`)가 0 (c4i 의 짝) | c4n, `n numeric(12,4)` 라 `0.0000`, id 6 은 null. f846c363 NOK -> 450e05e2 OK | 충족 |
| INTEGER 키 + NUMERIC 값, NUMERIC(9,0) 키 + INTEGER/BIGINT 값의 등호(IN) 경계에서 병렬 = 직렬 | 짝수 키로 손계산: `ki in (-1000, 5.5, 4)` -> 2행, 합 -996, `kn9 in (-1000, 3, 4, 80000, 80002)` -> 4행, 합 159006. 답지 값과 같고 쌍둥이와 같음 | 충족 |

파일 검토:
- 답지: c4n 과 IN 2쌍 모두 `.answer` 에 있다. 출력은 NUMERIC, BIGINT, count 뿐이라 `.answer_cci` 가 필요 없다(P37).
- 헤더 주석의 `;`: 이 증분이 바꾼 줄에는 없다.
- 병렬 실행: 새 `parallel(4)` 질의 2개 모두 답지에 `parallel workers` 줄과 `gather: buildvalue` 가 있다.
- `evaluate` 라벨과 Coverage 줄이 같은 표현("an IN list")으로 함께 바뀌었다.

판정: TC 승인.

## TLA+ Verification

해당 없음 — 변경은 TC 파일 4개(`.sql` 2, `.answer` 2)뿐이고 엔진 diff 가 없다.

## Runtime Verification

모두 `just ctp sql _36_guava/cbrd_27819`, `TC_REF=refs/pull/5090/head` (596664406, run 의 provenance 로 확인), 컨테이너 1 shard.

| 빌드 | 종류 | libcubrid sha256 (앞 16자) | 결과 |
|---|---|---|---|
| develop 450e05e2 (11.5.0.3507, CI tarball) | optdebug | eeb77a0f9ae0636f | OK 2/2, 코어 0 |
| develop 450e05e2 (CI tarball) | release | a589b212df3df1c8 | OK 2/2, 코어 0 |
| develop f846c363 (11.5.0.2837, 8349 머지 직전, 로컬 빌드) | release | bed38b3584a9e589 | `cbrd_27819` NOK: 다른 줄 22개가 모두 c4j(2), c4k(2), c4l(8), c4n(10) 이고 값을 그대로 돌려줌. `cbrd_27819_parallel_index` OK |

- 실행 디렉터리: `~/ctp-run-out/workspace/sql-20261216T065444Z-282299`(optdebug), `sql-20261216T065451Z-282298`(release), `sql-20261216T065800Z-351271`(f846c363).
- f846c363 는 r1 의 optdebug 빌드를 지운 뒤라 release 로 다시 빌드했다. fail-before 는 결과 값만 보면 되므로 assert 가 꺼져도 판정에 영향이 없다.
