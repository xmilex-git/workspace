# private-ex #4802 게시용 리뷰 코멘트

- 이벤트: APPROVE
- commit_id: `4786159d6550eccf48799c92ab14778c093c27c1`

### Top-level

최신 develop(`406d2d87a`) debug 빌드에서 이 TC 를 돌려 9/9 OK 였습니다. 본문의 "검사 7·8 은 `85984d18d` 에서 실패할 것" 이라는 예상은 #4357 을 쓸 때의 측정과 맞습니다. 그때 그 빌드에서는 파생 테이블 13가지 모양 모두 list 스캔이 병렬로 열리지 않았습니다.

### Inline

**shell/_06_issues/_26_2h/cbrd_26839/cases/cbrd_26839.sh:262**

`dump_stats_text()` 의 워커가 없는 분기는 covered 여부를 보지 않고 lookup 괄호를 늘 찍어서, 검사 9 는 검사 3 과 같은 줄을 지납니다. 워커 통계가 없으면 covered 여부를 알 수 없으니 지금 출력이 틀렸다고 보기는 어렵지만, 나중에 이 분기가 covered 를 반영하면 검사 9 만 NOK 가 됩니다. lookup 괄호는 있어도 없어도 받는 건 어떨까요? 그러면 헤더의 9번 설명도 같이 고쳐야 합니다.

```suggestion
zero_line=`grep -cE "\(parallel workers: 0, index time: 0\.\.0, readkeys: 0\.\.0, filteredkeys: 0\.\.0, rows: 0\.\.0, gather: (mergeable list|row by row|buildvalue)\)( \(lookup time: 0\.\.0, rows: 0\.\.0\))?" covered_text.log`
```

