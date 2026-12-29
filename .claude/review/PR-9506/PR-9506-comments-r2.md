## CUBRID/cubrid#9506 (event: REQUEST_CHANGES, commit 253b4d8e1d)

### body
최상위 SELECT 의 행 순서는 지켜집니다. develop(be3d5f9)과 합친 빌드에서 정렬된 뷰, 파생 테이블, CTE 를 읽는 25개 형태가 debug, release 모두 3회 다 뒤바뀐 행 0곳이고, 이 커밋이 없는 빌드에서는 그중 13개가 뒤바뀝니다. 플랜 캐시를 꺼도 같습니다. `INSERT … SELECT`, `COUNT`, `GROUP_CONCAT`, `row_number() over ()` 는 그대로 워커 4개로 읽습니다.

한 가지만 수정 부탁드립니다. 순서가 없는 UNION ALL 까지 직렬이 되어 develop 보다 1.9~2.9배 느려집니다. 해당 줄에 수치와 시험해 본 조건을 적었습니다.

### inline src/query/parallel/px_scan/px_scan_checker.cpp:1656
develop 은 ORDER BY 없는 UNION ALL 의 list 를 병렬로 읽습니다. 여기서는 테이블 하나를 읽는 블록만 빼 주기 때문에, 지킬 순서가 없는 이 list 도 직렬이 됩니다. 힌트가 없는 질의도 느려집니다(`vplain` 은 정렬 없는 UNION ALL 뷰, 16만 행, release, 교대 9회 중앙값).

| 질의 | develop | 이 PR | 아래 조건 |
|---|---|---|---|
| `select a, id, md5(md5(md5(b))) from vplain` | 122 ms | 357 ms | 128 ms |
| `select a, id from vplain` | 46 ms | 88 ms | 51 ms |

UNION 의 ORDER BY 는 `pt_to_union_proc ()` 가 `orderby_list` 에 남기므로 가지까지 보면 가릴 수 있습니다. 아래 조건으로 바꾼 빌드에서도 순서 질의는 모두 0곳이었습니다. 이렇게 좁히는 것은 어떨까요?

```cpp
static bool
is_unordered_list_source (const XASL_NODE *src)
{
  if (src->type == UNION_PROC)
    {
      return src->option != Q_DISTINCT && src->orderby_list == nullptr
	     && is_unordered_list_source (src->proc.union_.left) && is_unordered_list_source (src->proc.union_.right);
    }
  return is_plain_scan_block (src) && src->instnum_val == nullptr && src->spec_list->type == TARGET_CLASS
	 && src->spec_list->access == ACCESS_METHOD_SEQUENTIAL && src->spec_list->next == nullptr;
}
```

## CUBRID/cubrid-testcases#5418 (event: APPROVE, commit 82ee95521)

### body
`cbrd_28710` 을 develop(be3d5f9)과 합친 debug 빌드 두 개로 돌렸습니다. CUBRID/cubrid#9506 의 지금 엔진에서는 답안과 모두 같고, `253b4d8e1d` 가 없는 엔진에서는 Case 28, 29 의 행 순서와 trace 만 다릅니다. 새 케이스가 이번 수정을 잡아냅니다.

CUBRID/cubrid#9506 에 정렬 없는 UNION ALL 은 병렬로 남기자는 의견을 드렸습니다. 반영하신다면 그 list scan 이 병렬인지 보는 trace 를 하나 더하는 것은 어떨까요?
