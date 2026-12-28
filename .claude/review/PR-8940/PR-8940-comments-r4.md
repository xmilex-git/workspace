# PR #8940 게시용 코멘트 (4차)
게시됨 12-09: 엔진 review 6253609884 (inline 4851170998, line 343 RIGHT, commit 634c3d7ee4), #5446 review 6253610084 (commit 4e405a74e2). payload: `r4-evidence/review-payload-*-r4.json`.

## 엔진 PR CUBRID/cubrid#8940 (head `634c3d7ee4`)

리뷰 이벤트: Request changes

### 상위 코멘트

3차에 남긴 세 모양은 `634c3d7ee4` 에서 develop과 같아졌습니다(release 행당 546, 552, 456바이트). 같은 헤더 길이에 꼬리가 짧은 update도 두 번째 update 기준 748 -> 747바이트, 끝 8자 유지 741 -> 741바이트였고, 끝 12~24자를 남기는 모양도 develop과 1바이트 안이었습니다. optdebug, release, system malloc 빌드에서 flashback과 `kill -9` 뒤 복구가 가운데로 나뉜 레코드까지 기대한 행으로 나왔고, 이전 바이너리는 새 로그에서 기동을 거부했습니다. 다만 마지막 컬럼이 길어지는 update에서 표본을 건너뛰는 분기가 남아 인라인으로 남겼습니다.

### 인라인 `src/transaction/log_compress.c` line 343 (RIGHT)

꼬리 앞 본문 끝(`rest`)이 undo 레코드 길이를 넘으면 표본 없이 앞쪽을 본문 시작끼리 XOR하는데, 먼저 저장된 컬럼이 헤더가 늘어난 만큼(16바이트) 줄고 마지막 컬럼이 꼬리보다 많이 길어지면 이 분기로 들어옵니다. 사이 컬럼은 원래 오프셋에 남아 있어서 PR 본문의 "헤더 길이가 다르고 꼬리 앞 본문이 8바이트 이상이면 꼬리 앞 8곳만 찍어 봅니다", "이 경우는 develop의 0번 바이트 XOR이 맞는 방식이라 그쪽을 따릅니다"가 이 모양에서는 지켜지지 않습니다. `(k int primary key, c varchar(300), b varchar(300), a varchar(300))` 로 선언해 `a`(20자)가 본문 맨 앞, `b` 200자, `c`(마지막) 30자인 2,000행 테이블을 vacuum한 뒤 `update z1 set a = substr(a, 1, 4), c = <37자 새 값>` 을 하면 행당 로그가 develop 9506a1b8e2 에서 471바이트, 이 PR 에서 664바이트입니다(release). `c = c || <5자>` 로 늘려도 440 -> 664바이트입니다. 계측 빌드에서 두 update의 레코드 4,000개가 모두 앞과 꼬리(평균 1바이트)로만 나뉘었고, LZ4 길이는 평균 291.0바이트로 `log_diff` 였을 때 83.4바이트보다 깁니다. `0e30e8d826` 때부터 있던 분기인데 3차에서 보지 못했습니다.
표본을 두 레코드가 모두 가진 바이트에서 찍고, 같은 오프셋 쪽이 맞는데 가운데가 undo 안에 들지 않으면 `log_diff` 를 쓰도록 바꾼 빌드(optdebug, 같은 conf)로 재 보면 두 경우가 471, 440바이트로 develop과 같았습니다. probe 스크립트 8개의 update 레코드 89,832개 중 결정이 바뀐 것은 이 4,000개뿐이었고, 다른 39개 모양의 행당 크기는 이 PR과 8바이트 안이었습니다. 아래처럼 바꾸는 것은 어떨까요?

```c
  rest = redo_length - *suffix_length;
  body_start = MAX (undo_offset, redo_offset);
  /* probe only where both records hold the words */
  probe_end = MIN (rest, MIN (undo_length, redo_offset + (undo_length - undo_offset)));
  if (probe_end - body_start < (LOG_ZIP_SIZE_T) sizeof (UINT64))
    {
      return true;
    }
  /* ... the same probe loop, over [body_start, probe_end) ... */
  if (same_offset <= same_body)
    {
      return true;
    }
  if (undo_length == redo_length || rest > undo_length)
    {
      /* no middle fits inside the undo: log_diff makes the same zeros without the lengths */
      return false;
    }
```

## TC PR CUBRID/cubrid-testcases-private-ex#5446 (head `4e405a74e2`)

리뷰 이벤트: Comment

### 상위 코멘트

`just ctp shell _40_guava/cbrd_28349` 로 develop 9506a1b8e2 optdebug 빌드에서는 판정 1·3이 NOK(행당 2,274, 2,290바이트)이고, 엔진 PR `634c3d7ee4` optdebug 빌드에서는 9개 모두 OK였습니다(판정 5는 develop 545, head 546바이트).
BIGINT 40개 모양을 판정 4·5가 지키는지 보려고, 그 모양이 커지던 `bd0b9feeb2` optdebug 빌드(행당 857바이트, develop 772)에서 지금 TC를 돌려 보았습니다. 판정 4·5는 1,353, 546바이트로 OK였고 NOK는 꼬리 기준 XOR이 없던 탓인 판정 3(1,877)뿐이어서, 문자열 행만 재는 판정으로는 숫자 컬럼 행에서 방식을 잘못 고르는 변경이 가려지지 않습니다. 지금 head에서 그 모양은 617바이트(release)이니 700바이트 미만 같은 문턱으로 더하는 것은 어떨까요?
엔진 PR에 남긴 마지막 컬럼이 길어지는 모양(release develop 471, 지금 head 664바이트, 고친 optdebug 빌드 471바이트)도 엔진을 고친 뒤 판정으로 더하면 수정 전후를 가립니다.
판정 5는 문턱 여유가 29바이트라, 설치본 conf에 `supplemental_log=1` 이 남은 채로 돌렸을 때 develop과 head 모두 608바이트로 NOK였습니다. 로그 크기 판정 앞에 `change_db_parameter "supplemental_log=0"` 을 두는 것은 어떨까요?

## TC PR CUBRID/cubrid-testcases#4716

리뷰 없음: 변경 없는 draft, 머지 때 닫음.

## 기존 스레드

- `log_compress.c:340` 3차 스레드(4843761403)와 `log_compress.c:334` hornetmj 스레드(4841940807)는 `634c3d7ee4` 에서 해결되었고 작성자 답글(4850731148, 4850730944)이 있습니다. 답글을 달지 않고 상위 코멘트 첫 두 문장으로 확인을 남깁니다.
- `log_compress.c:257` 2차 스레드(4840175278)의 작성자 답글(4850909672, 함수 제거)은 맞습니다(W1 release 617 < develop 772). 답글을 달지 않습니다.
