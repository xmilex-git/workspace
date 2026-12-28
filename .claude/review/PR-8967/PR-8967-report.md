# PR #8967 코드 리뷰 보고서

**PR:** [CUBRID/cubrid#8967](https://github.com/CUBRID/cubrid/pull/8967)
**제목:** [CBRD-28074] Keep parallel scan OOS time within scan time in SQL trace
**작성자:** vimkim
**HEAD SHA:** `6fee3dfbf6` (develop merge-base `a76b0c0f68`)
**JIRA:** CBRD-28074 (Sub-task, Confirmed) / 연관: CBRD-28011 (PR #8491, OOS trace 표시를 넣은 작업, 이 결함은 그 리뷰의 R-1), 상위 CBRD-26978
**TC PR:** CUBRID/cubrid-testcases#4745 (`tc/pr-8967` `517e5469e8`, 빈 draft, 변경 0) / CUBRID/cubrid-testcases-private-ex#5474 (`tc/pr-8967` `5900d9fc77`, 빈 draft, 변경 0)
**리뷰 일시:** 2026-12-07
**리뷰 결정:** 엔진 PR Approve (인라인 없음) / TC PR #4745, private-ex #5474 리뷰 없음 (빈 draft) / 설계 질문, TC 요청, JIRA 수행 방안·bitmap 후속 이슈 질의는 게시하지 않음 (P19, 2026-12-07 orchestrator 확인)

> **TL;DR** (Non-blocking): 병렬 scan의 `oos time` 을 leader의 scan `time` 이하로 자르는 두 호출이 모두 leader의 마지막 `next ()` 뒤에 돌고, CI optdebug 빌드에서 develop 5/5 초과 -> PR 5/5 같은 값으로 바뀐다. 머지를 막을 결함은 없다.

## Summary

- **변경 요약**: `scan_bound_oos_read_time ()` 을 추가해 `trace_handler::merge_stats ()` (scan 줄)와 `accumulative_trace_storage::set_last_partition_stats ()` (partition 줄)에서 `oos_reads.elapsed` 를 `elapsed_scan` 이하로 자른다.
- **주요 이슈**: 없음
- **확인 필요 사항**: 없음

---

## Findings

없음

## JIRA -> Engine PR

기준: JIRA Acceptance criteria 3개와 미정 항목(이슈 수행 방안 TBD)을 diff와 실행 결과로 확인했다. JIRA에는 첨부 파일(`design.md` / `test.md`)이 없다.

| 항목 | PR 상태 | 판정 |
|---|---|---|
| AC1: `row by row` 병렬 heap scan에서 `oos time` 이 scan `time` 을 넘는지 결론 | PR 본문 재현 3번 중 2번 초과, 리뷰 재현 develop 5번 모두 초과(154>43, 192>48, 184>44, 121>40, 87>42) | 충족 |
| AC2: 병렬 scan `oos time` 의 의미가 scan `time` 과의 관계와 함께 설명됨 | 출력이 `oos time <= time` 을 지키고, `scan_bound_oos_read_time ()` 주석과 PR 본문이 longest worker 값을 scan 시간에서 자른다고 적음. 사용자 manual에는 `oos time` 항목 자체가 없음(CBRD-28011 범위) | 충족 |
| AC3: 직렬, `mergeable list`, `buildvalue` 출력과 OOS fetch/ioread 합산 불변 | 리뷰 재현에서 세 경로 모두 잘리지 않음(buildvalue 115<136, mergeable list 115<147, 직렬 120<173), OOS fetch/ioread 90000/18000 두 빌드 같음 | 충족 |
| 미정: 이슈 수행 방안(JIRA 후보 3개, TBD) | PR이 후보 1(scan 시간으로 자르기)을 고르고 이유를 analysis.md에 적음. JIRA 본문은 TBD 그대로 | 충족 |

연관 이슈: CBRD-28011은 이 표시를 넣은 기능 이슈로 같은 결함을 따로 서술하지 않는다. 이 PR이 그 리뷰의 R-1을 닫는다.

판정: 충족.

## TC PRs

기준: 엔진 PR 본문의 검증 항목과 JIRA `test.md` (없음)의 시나리오가 TC PR이나 `test.md` 에 나타나는지 본다.

| 시나리오 | 근거 | 판정 |
|---|---|---|
| `row by row` scan 줄 `oos time <= heap time` | TC 없음. SQL 정답은 trace 시간을 `?` 로 가림. 리뷰 재현 PR 5/5 같은 값 | TC 미반영 |
| partition 2개 `row by row`: scan 줄과 partition 줄 | TC 없음. 리뷰 재현 PR 2/2 잘림(34=34, 21=21, 12=12) | TC 미반영 |
| `buildvalue` / `mergeable list` / 직렬 값 불변 | TC 없음. 리뷰 재현 | TC 미반영 |
| 기존 OOS trace TC `cbrd_28011`, `cbrd_26722_list` 통과 | gha-ci 47337186920 sql: 둘 다 ok (head `6fee3dfbf6`, optdebug, `tc/pr-8967` `517e5469e8`) | 통과 |

TC 파일 검토: 두 TC PR 모두 변경 파일 0개라 검토할 파일이 없다. 시간 값 비교는 SQL TC로는 못 하고 shell TC(trace 숫자 파싱)로만 가능하다.

판정: 기준상 미충족(시나리오 3개가 TC에 없음). P19에 따라 게시하지 않는다.

## TLA+ Verification

판정: 해당 없음. 새 호출은 leader가 소유한 `SCAN_STATS` (`m_scan_id->scan_stats`, `spec->curent->scan_stats`)의 `oos_reads.elapsed` 만 자른다. `trace_handler::merge_stats ()` 안의 호출은 `wait_for_workers ()` / `release_workers ()` 뒤 기존 `m_stats_mutex` 범위의 산술 한 줄이고, `set_last_partition_stats ()` 는 leader 스레드의 `qexec_init_next_partition ()` 에서 돈다. 워커가 쓰는 `m_stats` (`add_trace`), merge 순서, latch/lock/atomic은 바뀌지 않는다. `manager::next ()` 는 `merge_stats` 를 부르지 않으므로 두 호출 모두 `scan_next_scan_local ()` 의 시간 구간 밖에서 돌고, 그때 `elapsed_scan` 은 그 open(또는 partition)의 값이 다 쌓여 있다. 뒤이은 `xasl_merge_stats ()` 는 두 값 모두 max로 합쳐 `oos <= scan` 을 지킨다.

## Runtime Verification

- 빌드: gha-ci tarball, debug 슬롯 = optdebug. base `a76b0c0f68` (run 47328912900, `libcubrid.so` sha256 `bd45d6f1...`), head `6fee3dfbf6` (run 47337186920, `18d3f43c...`).
- 서버: CS 모드, port 1714, 매 실행 새 서버. conf는 `data_buffer_size=512M`, `parallelism=4`, `enable_string_compression=no`, DWB off.
- 데이터: 작성자 재현과 같다. `t28074` 6000행(`pad char(1500)`, 행마다 32768자 OOS 값)과 range partition 2개 사본. PL/CSQL `f28074b` 는 행마다 `sleep(0.005)`.
- 결과 (`row by row`, 병렬 4, scan 줄 `heap time` / `oos time`, ms): base 43/154, 48/192, 44/184, 40/121, 42/87. head 44/44, 43/43, 46/46, 31/31, 42/42. worker 줄 `heap time` 은 두 빌드 모두 100..260 범위.
- JSON 출력: base heap 27 / oos 60, 28 / 63. head 19 / 19, 21 / 21.
- partition: base scan 46/145, p1 32/68, p2 14/76. head scan 34/34, p1 21/21, p2 12/12 (2회 같은 양상).
- 서버 로그에 assert와 crash 없음. 실행 중 `/data/core` 에 새 core 없음.
- 돌리지 않은 것: `unit_tests/oos/test_oos_read_time_bound` (이 저장소 정책상 unit test 실행 안 함), memory check (heap/buffer 변경 없음, 스택 위 `timeval` 비교만 추가), release 빌드(assert와 무관한 시간 비교).
- CI는 판정 근거로 쓰지 않았다(P40). 같은 run의 sql NOK `cbrd_28239` 와 shell NOK `cbrd_27099` 는 다른 PR에서도 나는 이미 알려진 실패다.
- 증거: `.git_ignored_dir/scratch/pr8967/evidence/` (trace 발췌 22개 파일, build.meta, 스크립트).
