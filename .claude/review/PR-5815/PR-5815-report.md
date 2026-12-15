# PR #5815 코드 리뷰 보고서

**PR:** [CUBRID/cubrid-testcases-private-ex#5815](https://github.com/CUBRID/cubrid-testcases-private-ex/pull/5815)
**제목:** [CBRD-27819] Add shell testcase for the result cache hash of NUMERIC and BIT bind values
**작성자:** swi0110
**HEAD SHA:** `f23bebefe144d8e867c14cb280fac03dbb3bcedb` (base develop, fork 브랜치 `add_CBRD-27819_11.5`)
**JIRA:** CBRD-27819 (Improve Function/Performance, Test, Fix Version guava) / 연관: CBRD-27797, CBRD-27799, CBRD-27703 (모두 고치지 않고 닫힘), CBRD-28060 (이 수정 뒤 해시 교체)
**TC PR:** 엔진 PR CUBRID/cubrid#8349 는 2026-11-06 머지(2b3bb625). 이 PR 은 QA 의 TC 확장 요청(2026-11-25 댓글)에 따른 사후 shell TC 전용 PR.
**리뷰 일시:** 2026-12-15
**리뷰 결정:** private-ex#5815 APPROVE (review 6343823292, f23bebef)

> **TL;DR** (Non-blocking): 새 shell TC 는 결과 캐시(`/*+ query_cache */`, 같은 문장의 결과를 바인드 값별로 저장해 재사용하는 서버 캐시) 해시 분포를 `;info qcache` 의 `NENTRIES`·`NCOLLISIONS` 로 판정한다. 최신 develop optdebug/release 에서 8/8 OK, 수정 직전 develop optdebug 에서 2·3·6·8 NOK(PR 본문 주장과 같음)로 확인했다. 규칙서 위반이나 수정 요청 항목은 없다.

## Summary

- **변경 요약**: `shell/_40_guava/cbrd_27819/cases/` 에 흐름형 TC `cbrd_27819.sh` 와 답지 `cbrd_27819.answer`(140행) 추가. 결과 캐시를 켜고 INTEGER·NUMERIC(10,1)·select 목록 BIT·NUMERIC(20,0) 바인드를 CS 와 SA 에서 두 번씩 실행.
- **주요 이슈**: 없음
- **확인 필요 사항**: 없음

---

## Findings

없음

## JIRA -> Engine PR

엔진 PR 8349 는 머지되어 이번 리뷰 대상이 아니다. 해시 항목(JIRA Description 의 "결과 캐시 해시가 첫 0 바이트에서 멈춤", 커밋 cebb57567, 3cece75de)만 TC 기준으로 아래에서 본다.

## TC PRs

시나리오 = JIRA Description 의 결과 캐시 해시 항목 + 커밋 목록의 해시 커밋 2개 + QA 댓글(2026-11-25)의 "해시 분포 검증 필요".

| 시나리오 | 근거 | 판정 |
|---|---|---|
| NUMERIC 바인드(정규화 분기, scale>0)만 다른 항목이 버킷에 흩어짐 (cebb57567) | verdict 2 (CS), 6 (SA) | 충족 |
| NUMERIC scale 0 분기 (BIGINT 범위 밖 정수 -> NUMERIC(20,0)) | verdict 8 | 충족 |
| 0 바이트로 시작하는 BIT 바인드가 흩어짐 (cebb57567) | verdict 3 (select 목록 바인드) | 충족 |
| 같은 값 재실행이 항목을 찾음 (hit) | verdict 4 (CS 70 hit), 7 (SA 20 hit) | 충족 |
| 결과 값 불변 | verdict 5 (140행 답지), SQL TC `sql/_36_guava/cbrd_27819` | 충족 |
| 1.0 과 1.00 바인드가 같은 항목에 맞음 (3cece75de) | PR 본문: CBRD-28060 이 기대값을 뒤집어 `shell/_40_guava/cbrd_28060/cbrd_28060_result_cache` 가 확인 (develop 에 파일 존재, 106행 `check "1.0 1.0 1.00"`) | 제외 근거 타당 |
| 성능(행당 명령어 수, wall time) | PR 본문: shell_perf 몫 | 범위 밖 |

파일 검토 (QA 규칙서 `shell/rules/writing-rules.md` 대조):
- 배치: Improve 이슈, Fix Version guava -> `_40_guava/cbrd_27819/cases/cbrd_27819.sh` 로 규칙과 같다.
- `#!/bin/bash` + description 블록, `init test`, 따옴표 친 heredoc, `cubrid_createdb --db-volume-size=20M --log-volume-size=20M`, `change_db_parameter`, abort 경로의 `write_nok -> cleanup -> finish -> exit 1`, 끝의 `server stop -> deletedb -> rm -f -> finish` 순서 모두 규칙과 맞다.
- `.result` 줄 수: develop 두 실행 모두 `cbrd_27819-1..8` 8줄로 verdict 호출 수와 같다.
- `NCOLLISIONS -le 2` 범위 비교는 규칙("재시작·재시도·시점만 범위") 밖 예외지만 이유가 주석(`check_spread`)과 PR 본문에 있고, 버그 값(19/20, 9/10)을 확실히 깬다. 최신 develop(CBRD-28060 해시)은 모든 verdict 에서 0 이다.
- `block_stats` 의 표 이름 매칭이 `[dba.t_num]` 처럼 대괄호까지 잡아 `t_num` 과 `t_num0` 을 섞지 않는다.
- 사용 바이너리: `awk`, `seq`, `grep`, `printf`, `csql`, `cubrid` — CI shell 이미지에 없는 바이너리(strace 등) 없음. 실행 시간: develop 컨테이너 CTP 에서 약 11 s.

판정: TC 승인.

## TLA+ Verification

해당 없음 — 변경은 TC 파일 2개(`cbrd_27819.sh`, `cbrd_27819.answer`) 추가뿐이고 엔진 diff 가 없다.

## Runtime Verification

모두 `just ctp shell _40_guava/cbrd_27819`, `TC_REF=refs/pull/5815/head` (f23bebefe144), 컨테이너 1 shard.

| 빌드 | 종류 | libcubrid sha256 (앞 16자) | 결과 |
|---|---|---|---|
| develop 3ba0ee22 (11.5.0.3424-3ba0ee2, CI tarball) | optdebug | aa3739869cc4fabd | OK 8/8, NCOLLISIONS 모두 0, hit 0->70 / SA 20 |
| develop 3ba0ee22 (CI tarball) | release | 8d8a534a1d7a0ac7 | OK 8/8, 같은 값 |
| develop f846c363 (8349 머지 직전, 로컬 빌드) | optdebug | 883c183d7589ed59 | NOK 2, 3, 6, 8 (NCOLLISIONS 19, 9, 19, 19) / OK 1, 4, 5, 7, 코어 0 |

- 실행 디렉터리: `~/ctp-run-out/workspace/shell-20261215T030830Z-651112` (optdebug), `shell-20261215T030832Z-651300` (release), `shell-20261215T031745Z-743107` (수정 전).
- 11.4.7.1995 공식 릴리스로도 돌렸으나 `cubrid_createdb` 단계에서 abort(verdict 1 NOK, createdb rc=1)해 증거로 쓰지 않았다. 이 TC 는 자기 브랜치(develop) 엔진만 시험한다는 규칙에 맞다.
