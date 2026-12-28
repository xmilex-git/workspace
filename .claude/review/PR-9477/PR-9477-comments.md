# PR #9477 코멘트

리뷰 이벤트: Comment

## Top-level

외래 키가 없는 테이블의 비용은 저도 줄어드는 것을 확인했습니다. 21열 50,000행 `UPDATE` 에서 한 행에 쓰는 명령어가 인덱스 1개일 때 28,127 -> 27,095, 5개일 때 30,436 -> 28,297 입니다 (release, SA 모드).
debug 빌드에서 자기 참조, 분할 테이블, `MERGE`, `ON DUPLICATE KEY UPDATE`, 트리거, 외래 키 추가·삭제를 돌린 결과는 develop 과 같습니다. 의견 하나 남깁니다.

## src/transaction/locator_sr.c:4691

외래 키가 있는 테이블은 클래스 표현을 두 번 얻게 되어 `UPDATE` 비용이 조금 늘어납니다. 21열 50,000행에서 외래 키와 상관없는 열을 고칠 때 한 행에 쓰는 명령어가 28,615 -> 28,963 입니다 (release, SA 모드, 3회 중앙값).
그런데 기본 키와 외래 키 열을 하나도 고치지 않는 `UPDATE` 는 아래 루프가 외래 키를 모두 건너뜁니다. 그 경우도 여기서 바로 돌아가면 어떨까요? 이 파일만 고치기 전후로 다시 컴파일해 재어 보니 28,840 -> 27,448 로 줄었고, 자기 참조와 분할 테이블을 포함한 검사 결과는 그대로였습니다.

```c
  bool has_fk = false, key_assigned = false;
  for (i = 0; i < classrepr->n_indexes; i++)
    {
      index = &classrepr->indexes[i];
      has_fk = has_fk || index->type == BTREE_FOREIGN_KEY;
      if (index->type == BTREE_FOREIGN_KEY || index->type == BTREE_PRIMARY_KEY)
	{
	  key_assigned = key_assigned || locator_index_has_attr (index, att_id, n_att_id);
	}
    }
  heap_classrepr_free_and_init (classrepr, &classrepr_cacheindex);
  if (!has_fk || !key_assigned)
    {
      return NO_ERROR;
    }
```
