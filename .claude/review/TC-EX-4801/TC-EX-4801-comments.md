# private-ex #4801 게시용 리뷰 코멘트

게시 전 확인용. 사용자 승인 뒤에만 GitHub 에 올린다.

## 1. CUBRID/cubrid-testcases-private-ex#4801

- 이벤트: APPROVE
- commit_id: `a66436cee5b493bfc2a318b40ba131ad08742a8a`

### Top-level

합친 `cbrd_27772` 를 최신 develop(`3421d763b`) debug 빌드와 11/12 develop(`a7f220d5d`) debug 빌드에서 돌려 봤고 둘 다 7/7 OK 였습니다. probe 로그를 남겨 보니 시나리오 4, 5 모두 두 입력을 200,000행씩 다 읽은 뒤 해시 테이블을 만들 때 두 번 `-596` 이 났습니다.

### Inline

없음 (bagus-kim 님 스레드의 대조군·`.err` 정리 제안은 그 스레드에서 답변을 기다림, 재게시하지 않음)
