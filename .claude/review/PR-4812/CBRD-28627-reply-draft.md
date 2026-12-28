isolation TC 의 sleep 을 상관 부질의로 옮기는 방향이 맞습니다. 87306c1 이 의도한 동작입니다.

87306c1 부터 가장 안쪽 인덱스 조회는 OID 묶음을 읽는 동안 heap 페이지를 쥐고, SLEEP 은 페이지나 잠금을 기다리지 않는 연산이라 페이지를 쥔 채로 잡니다. heap 순차 스캔은 87306c1 전부터 같은 방식으로 페이지를 쥔 채 잤습니다. 상관 부질의가 있는 블록은 CBRD-28426 이 정한 대로 행마다 페이지를 놓습니다. 이 규칙은 부질의가 페이지를 쥔 채 다른 문장을 돌려 래치 교착이 나는 것을 막는 규칙이라 비용 판단으로 바뀌지 않습니다. SLEEP 이 든 부질의는 결과 캐시도 쓰지 않아 행마다 sleep 합니다.

아래는 optdebug 빌드 두 개(87306c1 직전 11.5.0.3256-087079f, 87306c1 11.5.0.3257-87306c1)에서 TC 의 문장을 두 세션으로 돌려 다른 세션 DML 이 기다린 시간입니다.

||문장||3256||3257||
|PR #4812 의 7개 TC, 원래 문장|0.0초|1.7~29.0초|
|PR #4812 의 7개 TC, 상관 부질의|0.0초|0.0초|
|update_select_22 에서 인덱스를 빼고 heap 스캔으로 읽은 원래 문장|6.0초|6.0초|
|같은 꼴 TC 5개, 원래 문장|0.0초|1.7~28.0초|
|같은 꼴 TC 5개, 상관 부질의|0.0초|0.0초|

같은 꼴 5개는 _01_ReadCommitted 아래 insert_insert_lastinsertid_03, index_column/common_index/basic_sql 의 update_select_11 과 update_select_13, primary_key_column/basic_sql 의 update_select_11 과 update_select_13 입니다. 이 TC 들은 DML 이 SELECT 가 끝나는 시점과 거의 같이 끝나서 answer 순서가 그때그때 정해집니다. PR 에도 같은 내용을 남겼습니다.

design.md 2절의 "행에 잠금을 거는 스캔(click counter)은 쥐지 않는다"는 여러 테이블 click counter 에만 맞습니다. 단일 테이블 click counter 는 재평가 방식이라 스캔 중에 행 잠금을 걸지 않고 페이지를 쥡니다. 위 select_select_incrdecr_09_3, select_update_incrdecr_05_1 이 그 경우입니다.
