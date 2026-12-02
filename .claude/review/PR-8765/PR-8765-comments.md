# PR #8765 post-ready comments

- 대상: CUBRID/cubrid#8765, commit `aa6ca40ccd5f07a869e7b3b32e138e2caa12a015`
- 리뷰 이벤트: Approve (본문만, 인라인 없음)
- TC PR(cubrid-testcases#4487, cubrid-testcases-private-ex#5179): 빈 draft, 리뷰 없음
- 기존 코멘트: kangmin5505 issuecomment-7238022625 (`src/sp/AGENTS.md:17` 2건)는 다시 쓰지 않고 본문에서 반영 요청만 한다

## 본문

바뀐 Markdown 31개에 백틱으로 적힌 파일·함수 이름과 상대 링크·앵커를 head(`aa6ca40ccd`) 트리와 대조해 봤는데, 없는 이름이나 깨진 앵커는 없었습니다. 에러 코드, recovery index, 서버 요청, admin utility, CAS 함수 코드 추가 절차와 빌드 모드, TC 게이트 설명도 해당 코드와 맞았습니다.

kangmin5505님이 마지막에 남기신 `src/sp/AGENTS.md:17` 두 건(`SERVER_MODE`에서 fork 실패가 10번을 넘으면 boot가 실패하는 것, `SA_MODE`의 normal client가 아닌 utility에서는 `cub_pl`을 띄우지 않는 것)은 `pl_sr.cpp`에서 확인해 보니 둘 다 맞았습니다. 머지 전에 함께 반영 부탁드립니다.
