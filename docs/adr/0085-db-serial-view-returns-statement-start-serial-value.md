---
status: accepted
date: 2026-12-07
issue: CBRD-27590 (comment 4780548), CBRD-28684
---

# db_serial 뷰의 current_val은 문장 시작 시리얼 값이다 (읽는 시점 의미의 예외)

CBRD-28127(develop `ca5c2153ed`, 2026-11-26)부터 `db_serial` 뷰는 `current_val`을 `serial_current_value_by_oid ([serial])`로 만든다. 이 식이 있는 뷰는 바깥 질의에 병합되지 않고, 파생 테이블로 바깥 질의가 행을 읽기 전에 먼저 다 만들어진다. 그래서 같은 문장이 부른 `NEXT_VALUE`는 뷰의 `current_val`에 보이지 않는다. 이 문장 시작 시리얼 값을 스펙으로 받아들인다(사용자 결정 2026-12-07). 읽는 시점 의미(ADR 0026)는 `_db_serial` 클래스를 직접 읽을 때의 의미로 남는다. 그 자리에서 결과가 페이지 배치에 따라 갈리는 결함은 CBRD-28684가 고친다.

근거는 2026-12-07 실측이다(CBRD-27590 댓글 4780548). 실측 빌드는 develop `7ccb5bc867` release·optdebug와 CBRD-28684 수정 빌드(PR #9011 `38d40a8917`) optdebug다. 같은 페이지 배치는 OID `0|3777|1`과 `0|3777|2`, 다른 페이지 배치는 `0|3777|3`과 `0|3780|42`다. 질의 모양은 NL 조인 바깥·안쪽, 단일 테이블, 저장 함수의 네 가지다. 앞 행이 `NEXT_VALUE`로 뒤 행의 시리얼을 v에서 v+1로 바꾸게 했다.

| 배치 | 대상 | develop | 수정 빌드 |
|---|---|---|---|
| 같은 페이지 | `db_serial` 뷰 | v | v |
| 다른 페이지 | `db_serial` 뷰 | v | v |
| 같은 페이지 | `_db_serial` | v (옛 값) | v+1 |
| 다른 페이지 | `_db_serial` | v+1 | v+1 |

## Considered Options

- **뷰도 읽는 시점 의미로 바꿈**: 기각. 11.4.7은 같은 질의에서 바뀐 값(v+1)을 돌려준다. 하지만 지금 값은 배치와 질의 모양에 관계없이 하나로 정해지므로 결함이 아니다. 바꾸려면 CBRD-28127이 만든 뷰 정의를 바꿔야 한다.

## Consequences

- 11.4에서 올라온 응용이 한 문장 안에서 `NEXT_VALUE`를 부르면서 `db_serial.current_val`을 읽으면, 바뀐 값 대신 문장 시작 값을 받는다. 이 변화는 CBRD-28127에서 시작됐다.
- 한 문장이 `db_serial` 뷰와 `_db_serial`을 함께 읽으면 같은 시리얼의 값이 다를 수 있다(뷰 v, 클래스 v+1).
- `db_serial` 뷰로 쓴 TC는 CBRD-28684를 검출하지 못한다. CBRD-28684의 TC는 `_db_serial`을 dba로 직접 읽어야 한다.
- 용어: GLOSSARY의 "문장 시작 시리얼 값"과 "읽는 시점 의미".
