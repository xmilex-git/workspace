---
status: accepted
date: 2026-12-08
issue: CBRD-28680
---

# NATURAL JOIN은 같은 컬럼의 명시 ON 등치 조인과 같은 결과와 같은 에러를 낸다

NATURAL JOIN이 만드는 조인 항 `l.c = r.c`(GLOSSARY "NATURAL JOIN 조인 항")의 컬럼 참조는 ON 절에 직접 쓴 참조와 같은 타입(정밀도, scale, 정렬규칙)을 가진다. 그래서 NATURAL JOIN은 조인 방법(NL, 해시, 머지, 외부 조인)과 관계없이 같은 컬럼의 명시 ON 등치 조인과 같은 결과를 낸다. 정렬규칙이 맞지 않는 두 컬럼의 NATURAL JOIN은 명시 ON 조인처럼 `'=' requires arguments with compatible collations.`(-494)로 실패한다(사용자 결정 2026-12-08, CBRD-28680 Q1·Q1b).

develop에서는 이름 바인딩이 끝난 뒤 만들어진 조인 항의 참조가 타입 종류만 갖고 정밀도, scale, 정렬규칙은 갖지 않았다. CBRD-28345(`19d436cc48`)의 스트리밍 해시 조인이 NUMERIC 키를 기본 정밀도 NUMERIC(40,0)으로 읽으면서 NUMERIC 결함이 드러났다. scale이 다른 키는 맞지 않아 행이 빠졌고, 빌드 쪽 키를 출력하면 debug 서버가 assert로 멈췄다. 정렬규칙 결함은 28345 이전 develop(`2c48c513d8`)에도 있었다.

근거는 2026-12-08 실측이다. 빌드는 develop `ce34603339` optdebug(libcubrid `569b313b`), 수정 빌드 optdebug(`adde4bd6`), 28345 이전 develop `2c48c513d8` optdebug다. 측정 방법은 SA와 CS, 한 프로세스에 한 문장이다.

| 질의 (키 타입) | develop | 수정 빌드 | 명시 ON 조인 |
|---|---|---|---|
| NUMERIC(10,2) ↔ NUMERIC(12,4), `/*+ USE_HASH */` | 0행 | 3행 | 3행 |
| 같은 키, NATURAL LEFT OUTER JOIN, 해시 | 매치된 행의 값이 NULL | 매치 | 매치 |
| NUMERIC(10,2) 양쪽, 해시, 빌드 쪽 키 출력 | optdebug assert(release는 값이 우연히 맞음) | 정상 | 정상 |
| utf8_en_ci ↔ utf8_en_ci, 해시·머지 | 0행 (NL은 2행) | 2행 | 2행 |
| utf8_en_ci ↔ utf8_bin | 1행 | 2행 | 2행 |
| binary ↔ utf8_bin | 0행 | 2행 | 2행 |
| utf8_en_ci ↔ utf8_ko_cs | NL 2행, 해시 1행 | 에러 -494 | 에러 -494 |
| utf8_bin ↔ iso88591_bin, utf8_bin ↔ euckr_bin | 에러(`Context requires compatible collations.`) | 에러 -494 | 에러 -494 |

develop에서는 NATURAL JOIN을 먼저 실행하면 같은 재작성 문장(`... from t1 a, t2 b where a.c=b.c`)의 명시 조인도 XASL 캐시에서 그 잘못된 계획을 받았다.

## Considered Options

- **develop의 NATURAL JOIN 결과를 그대로 둠**: 기각. 같은 문장이 조인 방법에 따라 다른 답을 냈고(utf8_en_ci ↔ utf8_ko_cs: NL 2행, 해시 1행), 지킬 결과가 없다.
- **NUMERIC의 정밀도와 scale만 붙이고 정렬규칙은 붙이지 않음**: 기각. 같은 정렬규칙(utf8_en_ci)의 두 키가 해시·머지 조인에서 0행을 내는 결함이 남는다. 같은 조인 항에 타입 일부만 주는 반쪽 결정이 된다.
- **해시 조인이 키 열을 출력에 다시 쓰지 않게 고침**: 기각. 조인 항의 참조에 타입이 없는 원인은 그대로이고, scale이 다른 키의 행 누락과 정렬규칙 결함이 남는다.

## Consequences

- develop에서 돌던 NATURAL JOIN 중 정렬규칙이 맞지 않는 두 컬럼(coercibility가 같은 두 비이진 정렬규칙)을 잇는 문장은 에러 -494로 실패한다. 명시 ON 조인은 이미 그렇게 실패했다.
- 정렬규칙이 다른 두 컬럼(utf8_en_ci ↔ utf8_bin, binary ↔ utf8_bin)의 NATURAL JOIN 결과가 develop과 달라지고 명시 ON 조인과 같아진다.
- TC: `sql/_13_issues/_26_2h/cases/cbrd_28680.sql`. Case 7은 정렬규칙이 다른 두 컬럼, Case 8은 에러 -494를 고정한다.
- 용어: GLOSSARY "NATURAL JOIN 조인 항".
