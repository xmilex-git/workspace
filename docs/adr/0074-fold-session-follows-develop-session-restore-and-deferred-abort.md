---
status: accepted
date: 2026-11-30
---

# 폴드 세션은 develop의 재접속 복원(CBRD-27950)·SP 문맥 규칙(CBRD-27579)·지연 abort(CBRD-26793)를 CAS·wire와 같은 결과로 따른다

CAS 폴드(CBRD-27430, PR 7837)의 `cas-fold-v2`에 develop `6576b556d5`(173커밋)를 머지하면서([develop 머지 티켓](https://github.com/xmilex-git/workspace/issues/653)), develop이 CAS 프로세스와 wire 요청 경계에 넣은 세 가지가 폴드의 세션 소유 모델과 겹쳤다. 원칙은 지도 Notes대로다: develop에서 되는 문장은 폴드에서도 같은 결과여야 하고, 폴드 경계는 wire 경계와 같은 일을 한다.

1. **재접속 복원(CBRD-27950)은 CAS 코드를 그대로 돌린다.** 폴드 세션도 요청마다 `ux_record_session_restore ()`로 세션 변수 `[cas_session_restore]`를 쓰고, 세션 수립·재개 때 `ux_restore_session_state ()`로 읽는다. 폴드는 보관 세션이 트랜잭션 설정과 세션 파라미터를 직접 들고 있어 그 부분의 복원은 같은 값을 다시 놓는 일이지만, CCI 재전송 무시(resend window)와 `login ()` 사용자 복원은 이 경로로만 develop과 같아진다. 폴드 전용 저장소를 따로 두지 않는다.
2. **보관 세션은 "그 세션의 연결이 처음 로그인한 사용자"가 재개한다(B1b claim C1의 뜻을 좁힘).** 지금까지는 보관 컨텍스트의 현재 사용자와 비교해서, `login ()`으로 사용자를 바꾼 세션은 원래 계정으로 재개할 수 없었다(-165). 보관 컨텍스트에 `connect_user`를 두고 그 사용자로 비밀번호 로그인을 한 뒤, `login ()` 사용자는 develop 규칙으로 되돌린다: 접속 사용자가 DBA 그룹이거나 대상 사용자에게 비밀번호가 없으면 복원, 아니면 -1422로 거절하고 세션은 보관된 채 남는다. 재개 때 "보관된 현재 스키마"를 되돌리던 코드는 지운다 — 현재 스키마는 언제나 사용자 전환이 정하고, 되돌린 스키마 이름이 `au_find_user ()`의 "스키마 이름 = 현재 사용자" 지름길을 속여 복원이 접속 사용자로 성공 처리됐다.
3. **SP 문맥 규칙(CBRD-27579)의 상태는 세션 스레드의 것이다.** `sp_context_rules.cpp`를 서버 라이브러리에 넣고 그 깊이·프레임·캐시를 `thread_local`로 둔다(호출 단위 상태, A4의 규칙). in-process 질의 실행은 SA처럼 `sp_Sa_query_request`로 "질의 안의 콜백"을 표시하고, 폴드의 `method_dispatch ()`가 그 깊이를 센다.
4. **폴드 경계도 실행 토큰을 잡고, 콜백 요청의 abort를 호출에 미룬다(CBRD-26793).** 가장 바깥 in-process 요청이 트랜잭션의 실행 토큰을 잡았다가 끝에서 돌려준다(wire의 `net_server_request ()`와 같음; 다른 클라이언트의 2PC attach가 실행 중인 세션을 가로채지 못한다). 폴드에서는 콜백의 요청이 호출과 같은 스레드에서 돌므로 `session::is_callback_thread ()`가 "가장 바깥 호출의 스레드가 자기 자신이고 브래킷 안"인 경우도 콜백으로 본다 — 데드락 희생자의 롤백이 열린 SP 호출 아래에서 일어나지 않고 그 호출의 종료가 한다. 커밋·2PC prepare가 스스로 abort로 끝난 경우 경계가 한 번 더 abort하지 않으며, abort된 CALL은 -889가 아니라 -72로 보고한다.

검증: 같은 smoke(`tools/fold-v2/harness/m653/smoke/smoke_m653.sh`)를 develop `f638ca095`의 CAS 브로커와 폴드에 돌린 출력 차이 0줄(트랜잭션 설정·client 파라미터·`login ()` 3종·SP 규칙 3종·희생자 CALL). 4번의 지연은 `docs/tla/CBRD-27430-A3`(`FoldBoundary`)에 반영했다: `NoAbortUnderCall`, mutant `no_defer`.

## Considered Options

- **폴드 전용 복원 저장소(보관 컨텍스트에 api 값·login 사용자 필드)**: 기각 — develop의 `cas_execute.c`와 갈라져 다음 머지마다 충돌하고, 같은 일을 두 곳에서 하게 된다.
- **C1을 그대로 두기(`login ()` 세션은 -165)**: 기각 — develop CAS에서 되는 재접속이 폴드에서만 실패한다.
- **실행 토큰을 폴드 경계에서 잡지 않기**: 기각 — 세션 하나에 스레드 하나라 평소에는 차이가 없지만, XA attach가 실행 중인 요청과 겹치는 것을 develop은 막고 폴드만 허용하게 된다. 비용은 요청당 경합 없는 atomic 두 번이다.

## Consequences

- ADR 0060의 결과 항목 "재개된 연결의 … 드라이버가 건 isolation·lock timeout은 새 연결과 같다"는 이 결정으로 대체된다: 재개된 연결은 트랜잭션 설정을 유지하고, CCI가 재전송한 값은 develop처럼 무시된다.
- 거절된 복원(-1422) 뒤 보관 컨텍스트의 현재 사용자는 접속 사용자다. 다음 재개도 같은 복원을 시도하므로 조건이 풀리기 전에는 계속 거절된다(develop과 같음).
- A6의 "최신 커밋 권한 읽기"(ADR 0048)는 develop이 `LC_FETCH_COMMITTED_VERSION`을 `LC_FETCH_CATALOG_VERSION`(요청마다 만든 스냅샷, 자기 트랜잭션의 쓰기는 보임)으로 바꿔 그 이름을 따른다.
- 질의 안의 SP가 쓰는 것을 전제로 한 smoke 케이스(wire 47)는 거절(-889)을 기대하도록 바꿨다.
