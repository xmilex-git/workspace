# PR #4812 post-ready comments (r2)

## CUBRID/cubrid-testcases#4812 (head `b7ffd36125`)

- review event: APPROVE (게시 12-08 review 6233977452, 오케스트레이터 확인; r1 본문 "넣으면 다시 보고 승인하겠습니다" 의 이행)
- inline: 없음

### top-level body

b7ffd3612 에 들어온 5개 문장은 지난 리뷰에서 잰 상관 부질의 문장과 글자까지 같습니다. 그래서 그때 측정이 이 커밋에 그대로 맞습니다. optdebug 87306c1 빌드(11.5.0.3257)에서 원래 문장은 다른 클라이언트의 DML 이 1.7초(insert_insert_lastinsertid_03), 28.0초(update_select_11, 13 의 common_index 판과 primary_key_column update_select_11), 10.0초(primary_key_column update_select_13) 기다렸고, 이 문장은 5개 모두 0.0초였습니다. 결과 값과 끝난 뒤 테이블 값도 원래 문장과 같습니다.

87306c1 이후 optdebug 빌드(11.5.0.3258)에서 각 TC 의 준비 문장 뒤 `;plan simple` 로 보면, 5개 모두 t1 은 원래 문장과 같은 인덱스(insert_insert_lastinsertid_03 은 u_t1_id, common_index 판은 idx, primary_key_column 판은 pk_t1_id)로 읽고, db_root 를 읽는 부질의만 더해집니다. isolation 도구로는 돌리지 않았고 본문의 3266 결과(5개 각 3/3 OK)를 함께 근거로 봤습니다. 승인합니다.
