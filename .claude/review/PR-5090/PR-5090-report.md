# PR #5090 코드 리뷰 보고서

**PR:** [CUBRID/cubrid-testcases#5090](https://github.com/CUBRID/cubrid-testcases/pull/5090)
**제목:** [CBRD-27819] Extends cbrd_27819 for ROUND and TRUNC places far below the BIGINT range, and add a parallel index scan testcase (11.5)
**작성자:** swi0110
**HEAD SHA:** `afe408dfeeef974c050eb017e83ac69ba29c3dca` (브랜치 `tc/cbrd-27819`, develop merge-base `99f84f6e`, develop 보다 14 커밋 뒤)
**JIRA:** CBRD-27819 (Improve, status Test) / 연관: CBRD-27797, CBRD-27799, CBRD-27703 (고치지 않고 닫힘)
**TC PR:** 엔진 PR CUBRID/cubrid#8349 는 2026-11-06 머지(2b3bb625). 이 PR 은 QA 의 TC 확장 요청(2026-11-25 댓글)에 따른 사후 sql TC 전용 PR. 같은 이슈의 shell TC private-ex#5815 는 APPROVE(6343823292).
**리뷰 일시:** 2026-12-15
**리뷰 결정:** testcases#5090 APPROVE (review 6346709278, afe408df), 인라인 1건(Non-blocking)

> **TL;DR** (Non-blocking): 추가한 c4j~c4l 은 8349 머지 직전 develop 에서 NOK, 최신 develop 에서 OK 로 Specification Changes(큰 음수 자리의 ROUND/TRUNC 가 0)를 잡는다. 새 병렬 인덱스 스캔 TC 는 18쌍 모두 손계산 값과 같고 develop optdebug/release 에서 OK 다. 주석의 "far below the BIGINT range" 가 BIGINT 범위 안의 자리(-1e15, -2e14 등)까지 가리켜 사실과 다르다는 점만 고치기를 제안한다.

## Summary

- **변경 요약**: `cbrd_27819.sql` Case 4 에 c4j~c4m(답지 31줄 추가), 새 파일 `cbrd_27819_parallel_index.sql`(10만 행, `parallel(4)` 18개와 `no_parallel_scan` 쌍둥이).
- **주요 이슈**: 주석 표현 1건
- **확인 필요 사항**: 없음

---

## Findings

### Non-blocking (should consider)

1. `cbrd_27819.sql:129` (헤더 7행, Coverage 23행 같은 표현) — 주석은 c4j~c4l 을 "places far below the BIGINT range" 로 적는데, BIGINT 범위 밖은 c4j 의 DOUBLE `-1e19`, `-1.5e300` 둘뿐이다. `-1e15`, `-200000000000000`, `cast(-9223372036854775808 as bigint)`, `t_rp.p` 값은 모두 BIGINT 범위 안이다. 같은 줄의 "as a BIGINT column" 도 BIGINT 열에는 범위 밖 값이 들어갈 수 없어 앞말과 맞지 않는다. JIRA Specification Changes 는 "BIGINT 로 대략 -1e14 아래" 로 적고 있다. 나중에 TC 를 고치는 사람이 이 주석을 보고 상수를 잘못 바꿀 수 있다.
   ```sql
   -- places far below the BIGINT range, as DOUBLE and BIGINT constants and as a BIGINT column
   ```

## JIRA -> Engine PR

엔진 PR 8349 는 머지되어 이번 리뷰 대상이 아니다. TC 가 보는 두 동작(Specification Changes 의 ROUND/TRUNC 큰 음수 자리, 커밋 01092958a 의 병렬 인덱스 스캔 거울 비교)만 아래 TC 표에서 본다.

## TC PRs

시나리오 = JIRA Specification Changes + 커밋 01092958a + QA 댓글(2026-11-25)의 TC 확장 요청 중 sql 몫.

| 시나리오 | 근거 | 판정 |
|---|---|---|
| ROUND 큰 음수 자리(DOUBLE -1e19, -1.5e300, BIGINT -1e15, -2e14, BIGINT 최솟값)가 0 | c4j, f846c363 NOK -> 6c2db3e6 OK | 충족 |
| TRUNC 같은 자리가 0 (DOUBLE 자리는 모든 빌드에서 `Invalid format`, 6c2db3e6 release SA 확인) | c4k | 충족 |
| 열로 들어온 자리(BIGINT 열 `t_rp.p`), NULL 값 | c4l | 충족 |
| 모든 자리가 지워지는 경계(-37/-38/-39) | c4m, 두 빌드 같음 | 충족 |
| 양수 큰 자리는 값 그대로 | 기존 c4h, c4i | 충족 |
| 병렬 인덱스 스캔이 직렬과 같은 행(정수 키 + NUMERIC 경계, NUMERIC(9,0) 키 + 정수 경계 = 정확 비교 거울, NUMERIC(20,0) 키/DOUBLE/VARCHAR = 변환 대조군, host 변수, 내림차순) | 새 파일 Case 1~5, 18쌍 결과가 쌍둥이와 같고 손계산 값과도 같음(예: -1000~80000 짝수 40501행, 합 1599789500) | 충족 |
| 성능, 해시 분포 | shell 은 private-ex#5815, 성능은 범위 밖 | 해당 없음 |

파일 검토:
- 답지: 바뀐 케이스 2개 모두 `.answer` 가 있다. 출력은 NUMERIC, BIGINT, count 뿐이라 `.answer_cci` 가 필요 없다(P37).
- 헤더 주석의 `;`: 이 PR 이 바꾼 줄에는 없다. `cbrd_27819.sql` 14행의 `;` 는 develop 에 있던 줄이다.
- 병렬 실행: 답지에 `parallel workers` 줄이 18개(`parallel(4)` 질의 수와 같음), 직렬 쌍둥이 trace 1개는 줄이 없다.
- 새 테이블 `t_rp` 를 시작과 끝의 drop 목록에 넣었다.

판정: TC 승인.

## TLA+ Verification

해당 없음 — 변경은 TC 파일 4개(`.sql` 2, `.answer` 2)뿐이고 엔진 diff 가 없다.

## Runtime Verification

모두 `just ctp sql _36_guava/cbrd_27819`, `TC_REF=refs/pull/5090/head` (afe408df), 컨테이너 1 shard.

| 빌드 | 종류 | libcubrid sha256 (앞 16자) | 결과 |
|---|---|---|---|
| develop 6c2db3e6 (11.5.0.3463, CI tarball) | optdebug | 5a8af6141597bb0e | OK 2/2, 코어 0 |
| develop 6c2db3e6 (CI tarball) | release | a62d30a1752a171d | OK 2/2, 코어 0 |
| develop f846c363 (8349 머지 직전, 로컬 빌드) | optdebug | 9aab28b397215fd3 | `cbrd_27819` NOK: c4j, c4k, c4l 줄만 다름(값 그대로 반환), `cbrd_27819_parallel_index` OK |
| 8349 브랜치 7c1130bed (거울 수정 01092958a 직전, 로컬 빌드) | optdebug | 4af4a443d2a77ad8 | `cbrd_27819_parallel_index` OK. `cbrd_27819` 는 Case 6 plan 과 Case 12 만 다름(당시 base 의 다른 엔진 변경), c4j~c4m 같음 |

- 실행 디렉터리: `~/ctp-run-out/workspace/sql-20261215T072801Z-2704377`(optdebug), `sql-20261215T072759Z-2704381`(release), `sql-20261215T075626Z-2988214`(f846c363), `sql-20261215T074325Z-2847382`(7c1130bed).
- 새 병렬 TC 는 거울 결함이 남은 7c1130bed 에서도 OK 다. 01092958a 커밋 설명대로 그 결함은 구 클라이언트가 보낸 XASL(정수 쪽을 NUMERIC 으로 바꾼 경계)에서만 생겨, 같은 빌드의 클라이언트로 도는 CTP 로는 닿지 않는다. PR 본문도 이 TC 를 "두 빌드 모두 통과하는 불변식 TC" 로 적어 주장과 증거가 맞는다.
