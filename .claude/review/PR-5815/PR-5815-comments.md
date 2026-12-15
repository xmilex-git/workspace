# PR-5815 post-ready comments

## CUBRID/cubrid-testcases-private-ex#5815

- event: APPROVE
- commit_id: f23bebefe144d8e867c14cb280fac03dbb3bcedb
- inline: 없음

### top-level body

결과 캐시 해시 분포를 `;info qcache` 의 `NENTRIES`, `NCOLLISIONS` 로 판정하는 TC 확인했습니다.
최신 develop 3ba0ee22 CI 빌드(optdebug, release)에서 8/8 OK 이고 NCOLLISIONS 는 모든 verdict 에서 0 입니다.
8349 머지 직전 develop f846c363 를 optdebug 로 빌드해 돌려 보면 verdict 2, 3, 6, 8 이 NCOLLISIONS 19, 9, 19, 19 로 NOK 이고 1, 4, 5, 7 은 OK 로, 본문 표와 같습니다.
`NCOLLISIONS -le 2` 범위는 CBRD-28060 이후 해시가 바뀌어도 버그 값(19, 9)을 깨는 상한이라 그대로 두어도 된다고 봅니다.
