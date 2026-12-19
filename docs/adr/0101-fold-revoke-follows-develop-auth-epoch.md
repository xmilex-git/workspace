---
status: accepted
date: 2026-12-19
---

# 폴드 서버의 REVOKE와 권한 검사는 develop의 auth epoch를 따른다

CAS 폴드(CBRD-27430, PR 7837)는 ADR 0048에서 `au_revoke_class`에 `sm_touch_class`(`SCH_M_LOCK`)를 넣고 권한 읽기에 `LC_FETCH_CATALOG_VERSION`과 `ws_increment_mvcc_snapshot_version ()`을 써서(#118 D2) 열린 트랜잭션이 만든 plan의 temporal 갭을 막았다. 이후 develop에 `CBRD-28482`(#8811, statement cache)와 `CBRD-28724`(#9038, `logtb_Auth_epoch`와 `Au_cache.kept_epoch`)가 들어왔다.

폴드는 ADR 0048을 폐기하고 develop의 `CBRD-28724` + `CBRD-28482` 설계를 그대로 쓴다.

이유:

1. **권한·인증·보안은 develop 동작 그대로 둔다.** `REVOKE`가 `SCH_M_LOCK`을 요구하면 grantee의 열린 읽기 트랜잭션이 `REVOKE`를 막아 develop에서 통과하던 `cbrd_28482`·`cbrd_28724`가 실패한다.
2. **#118 D2의 목적을 develop의 auth epoch가 맡는다.** TLA+ 모델(`docs/tla/CBRD-27430-A6`, `RevokeRecompile.tla`)로 develop 설계를 폴드의 in-process 세션에 모델링해 검사한 결과, REVOKE 커밋 전에 시작한 REPEATABLE READ 트랜잭션이 커밋 뒤에 컴파일한 plan(H1)도 다음 트랜잭션의 `still_holds` → `lock_classes` → `check_kept`에서 무효화된다.
3. **H2/H3 locator 두 줄은 호출자가 사라졌다.** `db_set_read_fetch_instance_version (LC_FETCH_CATALOG_VERSION)`의 유일한 호출자가 `authenticate_cache.cpp`였으므로, `locator_sr.c`(`locator_decide_operation_type`)와 `locator_cl.c`(`locator_lock_and_doesexist`)의 두 줄도 develop과 같게 되돌린다.

## Considered Options

- **develop의 `CBRD-28724` auth epoch + `CBRD-28482` stmt_cache 그대로 사용**: 채택. `au_revoke_class`의 `sm_touch_class`, `authenticate_cache.cpp`의 `LC_FETCH_CATALOG_VERSION` / `ws_increment_mvcc_snapshot_version ()`, locator H2/H3 두 줄을 모두 되돌린다. develop에 없는 새 무효화(`ALTER USER DROP MEMBERS` 등)는 더하지 않는다.
- **ADR 0048 유지 및 `cbrd_28482`·`cbrd_28724` 예외 처리**: 기각. develop에서 되던 문장(열린 읽기 트랜잭션 중 non-blocking REVOKE)을 깨고, 이미 develop의 auth epoch가 대체한 메커니즘을 중복으로 둔다.

## Consequences

- `cbrd_28482`·`cbrd_28724`는 develop 답지 그대로 폴드와 develop에서 모두 통과한다.
- `cbrd_20149_xasl` revoke01/02와 `cbrd_25619` test7의 폴드 전용 스펙 변화가 사라지고 develop 답지로 되돌아간다.
- `REVOKE` 전에 열어 둔 채 닫지 않은 `PreparedStatement`는 develop과 마찬가지로 닫고 다시 `prepare`해야 새 권한 검사를 거친다(`cbrd_27430_jdbc_poc` test R 수정).
- 권한 검사는 트랜잭션 스냅샷과 `snapshot_auth_epoch`를 따르며, CS/SA/폴드가 모두 같다.
