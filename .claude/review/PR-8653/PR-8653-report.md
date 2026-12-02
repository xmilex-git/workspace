# PR #8653 코드 리뷰 보고서

**PR:** [CUBRID/cubrid#8653](https://github.com/CUBRID/cubrid/pull/8653)
**제목:** [CBRD-26793] Lock: Introduce group locking primitive for threads sharing a transaction
**작성자:** hgryoo
**HEAD SHA:** `802149e07c` (base 브랜치 `group_lock_base` = develop `fde470c3a` + #8548, `82be597386`)
**JIRA:** CBRD-26793 (Improve Function/Performance, Develop, 첨부 `design.md`·`test.md`·`CBRD-26793_test.tar.gz`) / 연관: CBRD-26180, CBRD-26305(#8548), CBRD-28180, CBRD-27579(#8182), CBRD-27782
**TC PR:** 없음. `tc/pr-8653` 브랜치가 두 저장소 모두에 없다(base 가 develop 이 아니어서 봇이 만들지 않음)
**리뷰 일시:** 2026-11-24
**리뷰 범위:** 44 파일 +2789/-233, 33 커밋. 입구(`lock_group.cpp`), 실행권(`transaction_exec_token.cpp`), 트랜잭션 끝 규약(`transaction_sr.c`, `log_manager.c`), PL 콜백 희생자(`network_interface_sr.cpp`, `pl_*`), hold list 확인(`lock_manager.c`)을 읽고 TLA+ 모델 둘로 확인했다. 성능은 작성자·shparkcubrid 측정을 인용한다.
**리뷰 결정:** 엔진 #8653 Approve, 게시함 (review 6038649354, 2026-11-24) (인라인 질문 1건 `lock_group.cpp:764`, 상단 질문 1건 #8629 `wait_target`). TC PR 없음. Finding 1·4·5 는 보고서에만 둔다.

> **TL;DR** (작성자 확인 필요): 새로 찾은 엔진 결함은 없다. 실행권·트랜잭션 끝 규약은 TLA+ 모델(`RESULT: OK`, mutant 9개 검출, 계측 빌드 trace 4건 수용)로, 입구는 반복 단계의 cfg 실행으로 보았고(기록 실행은 중단해 미완), 둘 다 CTP sql·medium 전수 통과로 확인했다. 남은 것은 hornetmj 의 수정 요청 가운데 `13fd292e7` 뒤에도 남은 경우(owner 가 같은 클래스·루트를 기다리는 동안의 페이지 고정 클래스 요청, composite·`lock_subclass ()`, 할당 실패한 행·디렉터리 OID 해제)를 Remarks 와 debug assert 로 두는 것을 받아들일지, 그리고 develop 으로 옮길 때 `cbrd_25619` 답안 갱신이다.

## Summary

- **변경 요약**: 병렬 구간이 열린 트랜잭션의 스레드를 락 매니저에 한 번에 하나만 들이고(`lock_group`), 요청 처리에서 한 트랜잭션의 요청을 하나씩 실행하며(`tx_exec_token`), 구간 안의 커밋은 거부·abort 는 미루고, PL 콜백 희생자의 abort 를 바깥 요청에 미루고, 망가진 hold list 에서 `-644` 로 서버를 멈춘다.
- **주요 이슈**: 새 Blocking 없음. hornetmj 4674379614 의 남은 경우가 작성자 답글(4677588660) 뒤 응답을 기다린다.
- **확인 필요 사항**: develop 재기반 시 #8182(-1405 중복 정의)·#8629(트랜잭션마다 한 칸인 `wait_target` 기록) 충돌, owner 가 루트를 기다리는 경우의 Remarks 포함 여부, `cbrd_27338` 혼합 shard 실패.

---

## Findings

### Non-blocking (should consider)

1. **develop 으로 옮기면 TC 답안이 바뀐다** (`shell/_10_plcsql/cbrd_25619`). 실행권 때문에 6·7단계 debug 답안의 fetch 수가 바뀐다(FUNC fetch 12 -> 0, SELECT fetch 24 -> 12). `design.md`·`test.md` 10장이 이를 예고했으나, base 가 develop 이 아니어서 TC 브랜치가 없고 CI 도 돌지 않았다. develop 으로 옮길 때 private-ex TC PR 에서 `_debug` 답안을 함께 고쳐야 shell CI 가 통과한다.
2. **develop 과 충돌 4곳** (`error_code.h`, `cubrid.msg` 두 개, `lock_manager.c`). #8182 가 11-24 develop 에 `ER_SP_TCL_DDL_IN_QUERY` (-1405) 를 넣었고 이 PR 도 같은 번호를 정의한다. #8629 (CBRD-27710) 는 `LK_TRAN_LOCK` 에 트랜잭션마다 한 칸인 `wait_target` 을 더했다. 구간 안에서 owner 와 guest 가 함께 기다리면 이 칸도 `design.md` 7.3 의 진단 기록처럼 나중에 쓴 쪽이 이긴다. 재기반 때 같은 정책으로 둘지 정해야 한다.

### Questions for the author

3. **owner 가 루트 클래스를 기다리는 경우** (`lock_group::enter ()`, guest 조건 `guest_key->type != LOCK_RESOURCE_CLASS || m_owner_wait_key.type != LOCK_RESOURCE_ROOT_CLASS`). 이때 페이지를 고정한 IS 이하 클래스 획득은 guest 로 못 들어가고 `wait_for_owner ()` 로 간다. debug 는 바로 아래 assert 가 잡고 release 는 기다린다. Remarks 는 "owner 가 같은 클래스를 기다리는 동안의 클래스 요청"만 적는다. 루트 대기도 같은 갈래로 적어 두는지 묻는다. TLA+ `witness-hole-root` 가 이 순서에 닿는다(런타임 미재현).
4. **`cbrd_27338` 혼합 shard 실패**. head 의 9개 묶음 실행에서 실패했고 서버 오류 로그에 `-1066` (Session expired) 이 남았다. 단독으로는 head 2/2, base 2/2 통과했다. 원인은 확인하지 못했다.
5. NIT: PR 본문·JIRA 는 가드가 "공개 함수 25 개"라 하나 `lock_group_guard` 를 두는 함수는 `lock_manager.c` 에 23 개다. `lock_group.cpp` `timed_wait ()` 의 `10 * 1000 * 1000` (10 ms) 은 이름 붙은 상수가 낫다.

## JIRA -> Engine PR

기준: JIRA 본문 Specification Changes·A/C(11-23), `design.md` 4장·9장.

| 항목 | PR 상태 | 판정 |
|---|---|---|
| 구간 안 다른 스레드의 커밋·2PC prepare -> `ER_SP_TCL_DDL_IN_QUERY` | `xtran_end_is_refused_or_aborted ()`; test4 commit 재현, TLA `NoCommitUnderWorker` | 충족 |
| 구간 안 롤백 -> 워커를 거둔 뒤 트랜잭션 abort | `lock_group_defer_abort ()`; test4 rollback, TLA `NoAbortUnderWorker` | 충족 |
| PL 콜백이 첫 희생자 -> 멈추거나 assert 없이 바깥 요청이 오류 | `tran_defer_abort_to_pl_caller ()`; test4 victim 재현, TLA mutant 2개 | 충족 |
| 워커가 첫 희생자 -> 형제 대기 루프를 건너뜀 | `lock_suspend ()` 첫 희생자 분기; TLA `mutant-pre-change-worker-victim` | 충족 |
| 구간 밖 같은 트랜잭션 요청 둘 (CBRD-27782) | `tx_exec_token`; TLA `OneRunner`, trace 4건 | 충족 |
| hold list 손상 -> `-644` 로 멈춤 | `lock_unlock_all_hold_list ()` (코드 읽기, test15 는 작성자 결과 인용) | 충족 |
| 출력(`tranlist`·`lockdb`·`killtran`) 불변 | 작성자 test9; CTP `_14_lockdb` 통과 | 충족 |
| 성능 A/C (M-1~M-6) | `test.md` 11장, shparkcubrid 성능서버 측정(7126636081) | 충족 |
| 9장 남은 질문 8개 | Remarks 에 페이지 고정 무조건 요청의 남은 자리를 debug assert 로 둔다고 적음. 나머지는 열린 질문으로 남음 | 부분 (Finding 3) |
| 머지 순서: #8548·#8182 뒤 | #8182 머지됨, #8548 미머지, base 는 별도 브랜치 | 부분 (Finding 2) |

판정: 충족 (부분 두 줄은 Remarks·재기반으로 남는 항목).

연관 이슈: CBRD-26180(이중 발급 원인과 무한 루프 방어)과 CBRD-28180(중첩 SP 희생자)을 이 PR 이 닫는다.

## TC PRs

| 시나리오 | 근거 | 판정 |
|---|---|---|
| test1~test15 (A/C 전부) | JIRA `test.md` 3장, 첨부 패키지 | 통과 (test.md) |
| `cbrd_25619` 6·7단계 답안 변경 | `test.md` 10장이 예고, TC PR 없음 | 미충족 (Finding 1) |

판정: 부분. 시나리오는 `test.md` 에 모두 있다. develop 으로 옮길 때 `cbrd_25619` 답안을 고치는 TC PR 이 필요하다.

## TLA+ Verification

TLA+ 검증: TxEnd 통과, LockGroup 미완 — `.claude/review/PR-8653/tla/tx-end/`, `.claude/review/PR-8653/tla/lock-group/`
- 속성 (LockGroup): C1 safety `SingleWriter` / C2 safety `GuestOffOwnerResource` / C3 safety `NoHiddenPageWait` (PR 이 Remarks 로 인정한 범위 안: 주 cfg 는 PR 이 guest 로 받는 요청 모양만 넣는다) / C4 safety `PendingDrained`·`HandedRunInOrder`·`NoLostRelease` / C5 liveness `AbortEndsCalls`. 반복 단계에서 각 cfg 가 통과했고 최종 스펙(sha256 `7d0934271450…`)의 `apalache-indinv` 는 통과했다. 최종 스펙의 주 cfg(약 1억 상태)는 기록 실행을 사용자 요청으로 중단해 `RESULT:` 가 없다(미완). 출처: PR 본문, `lock_group.cpp` 주석, hornetmj 4674379614.
- 속성 (TxEnd): E1 safety `OneRunner` / E2 liveness `Ends` / D1 `NoCommitUnderWorker` / D2 `NoAbortUnderWorker` / D3 `NoAbortUnderCallback` / D4 `AbortedOnce`·`DeferredAbortDone`. 모두 TLC 통과, IndInv 귀납성: Apalache. 출처: JIRA Specification Changes, CBRD-28180. TLAPS 요청 없음.
- 결함: 새 결함 없음. 알려진 남은 경우 3개를 witness 로 둔다(`hole-same-class`, `hole-oom-row`, `hole-root`): 페이지를 고정한 요청이 잠든 owner 뒤에서 기다린다. 모두 모든 단계가 코드에 대응하나 런타임 재현은 없다(gdb 금지로 순서 고정 불가). 앞의 둘은 PR Remarks·작성자 답글이 인정한 경우, 셋째는 Finding 3.
- mutant: TxEnd 9개 모두 위반 검출(기록 실행, merge-base 동작 6개 포함). LockGroup 13개는 반복 단계의 앞선 스펙에서 검출했고 최종 스펙으로는 다시 돌리지 않았다 / 살아남은 mutant: 없음. 루프의 abort 검사 하나만 지우면 잠들기 직전 검사가 대신 잡는다(둘 다 지운 mutant 가 검출).
- 경계: LockGroup 스레드 3, 호출 2, 요청 모양 8, scale 스레드 4. TxEnd 콜백 2회·요청 2개, scale 3·3. IndInv 귀납성은 Apalache 로 정수 상수 전 범위(스레드 집합 크기는 고정), liveness 는 TLC 경계 안에서만. 모델 밖: 2PC attach, 중첩 구간, 여러 클라이언트, hold list 내부.
- trace validation: TxEnd 수용 4건(read·rollback·commit·victim)·거부 2건은 기록 실행. LockGroup 수용 3건(guest·victim·timeout)·거부 2건은 반복 단계 실행. `802149e07` + TLATRACE 줄만 더한 optdebug, libcubrid sha256 `694bf8df5924…`. `Leave` 의 맡긴 해제 실행·잠든 guest 는 gdb 없이 닿지 못해 trace 가 없다.
- 반례: 주 cfg 첫 실행의 `NoHiddenPageWait` 위반 1건은 모델 오류(코드 assert 가 owner 가 깨어 있으면 대기를 허용함)로 분류해 속성을 assert 에 맞췄다.
- TxEnd: `RESULT: OK` (21 cfgs, run `.git_ignored_dir/scratch/tla/tx-end-20261124-193746-2814130`). LockGroup: 기록 실행 없음(주 cfg 3600초 제한에 걸린 뒤 다시 돌리던 실행을 중단).

## Runtime Verification

- 빌드: head `802149e07` optdebug (`~/optdebug/CUBRID-pr8653`, libcubrid sha256 `5b7d681912be…`), base `82be597386` optdebug, 계측 빌드. CI 는 base 가 develop 이 아니어서 돌지 않았다.
- CTP sql 17858/17858, medium 975/975 통과 (testcases `908b6be48f`, core 0).
- CTP shell 부분집합(잠금·교착·`_10_plcsql`·`_12_javasp`·`_40_guava` 등 235개, private-ex `12cbf8795b`): 12개 실패.
  - `cbrd_25619`: 답안 변경 (Finding 1).
  - `cbrd_26349`·`cbrd_26866`: develop `fde470c3a` CI 빌드에서도 실패.
  - 8개 (`cbrd_26921` 셋, `cbrd_27034_2pc`, `cbrd_27105_cubrid`, `cbrd_27336_forms`, `cbrd_26501`, `cbrd_26743`): 로컬 base 빌드에서도 실패. 로컬 빌드에 CCI_XA·cubrid manager 가 없어서다(빌드 설정).
  - `cbrd_27338`: Finding 4.
- 첨부 패키지 시나리오를 계측 빌드에서 gdb 없이 실행: test2 guest(1250행)·victim(`unilaterally aborted`)·timeout, test4 read(200행)·rollback(abort)·commit(`ER_SP_TCL_DDL_IN_QUERY`)·victim(미룬 abort 1회). 서버 assert 없음.

## Existing Comments

top-level 코멘트 4건 모두 작성자 답글이 있다. 남은 것은 다음 둘이다.

| 코멘트 | 상태 |
|---|---|
| hornetmj 4674379614 (페이지를 고정한 스레드가 잠든 owner 를 기다림) | `13fd292e7` 이 두 갈래를 줄였고 나머지를 Remarks·debug assert 로 둔다는 답글(4677588660). hornetmj 의 응답·승인 대기 |
| greptile 4677592666 (할당 실패한 행·디렉터리 OID 해제도 기다리는가) | 작성자 답글 없음. 코드상 기다린다(`lock_pending_release_may_drop ()` 이 행을 false 로 둠); TLA `witness-hole-oom-row` |
