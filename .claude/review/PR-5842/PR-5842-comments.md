# PR #5842 게시용 코멘트

## CUBRID/cubrid-testcases-private-ex#5842

리뷰 이벤트: COMMENT, commit_id `ae72569193001fd4c4436c61aa6debd339a63c99`
방향: ptrace 도구 금지는 유지(사용자 2026-12-15 확인 요청 답), 이유와 대안 문장만 정정, :39는 설치 절차 범위만.

**top-level**

인용된 TC 파일과 CI 설정은 head에서 모두 확인했고 맞았습니다. ptrace 규칙의 이유와 대안, 설치 절차의 범위 두 곳에 의견 남깁니다.

**inline `shell/rules/writing-rules.md`:74**

ptrace 도구를 쓰지 않는다는 금지에는 동의합니다. 다만 이 규칙이 든 이유인 "`ptrace`를 허용하는 머신에서만 동작"은 CI pod에서는 맞지 않습니다. gha-ci run 49492452648에서 cbrd_27093은 strace `-p`로 cub_server에 붙어 검사 2개가 OK였고, cbrd_27194는 gdb 아래 시나리오 2개를 다 돌았습니다.
12-09 제안에 적었던 이유(이미지에 strace, ltrace가 없고, 이미지의 gdb 8.2는 CI 워커 CPU에서 프로세스의 함수 호출에 실패하고, VM daily의 일반 사용자는 attach 권한이 없을 수 있음)로 바꾸는 건 어떨까요?
대안도 한 문장으로 못박으면 좋겠습니다. 예: `To see an internal state of the engine or to make a timing, a TC uses only fault injection (fault_injection_test or fault_injection_ids with a fault injection code of the engine), never a ptrace tool.`
참고로 cbrd_27547은 CUBRIDQA-1674로 이미지에 들어간 vgdb로 gdb를 붙이고 있어서 이 규칙에 걸립니다.

**inline `shell/rules/writing-rules.md`:39**

설치 절차가 "TC가 소스에서 빌드할 수 없는" 도구로만 한정되어 있어서, 소스로 빌드되는 외부 도구(예: 이미지에 없는 tcpdump)가 필요한 TC는 문면대로면 QA에 설치를 요청하지 않고 매 실행마다 그 도구를 빌드하게 됩니다.
TC 자기 프로그램(xgcc로 빌드하는 클라이언트)만 소스를 커밋해 빌드하고, 외부 도구는 소스 빌드 여부와 상관없이 CUBRIDQA 설치 요청으로 보내는 건 어떨까요?
