# harness-workers

Claude Code 모드입니다. conductor 세션의 프롬프트 위에 harness worker의 진행 상황을 한 줄로 보여 줍니다. 자세한 내용은 `/workers` pane에서 보여 줍니다. 입력할 것은 없습니다. 모드는 `harness status --json --all --recent 3`만 읽습니다(status 계약 버전 1, `docs/reference.md`, 골든 `tests/fixtures/status-v1.json`과 `status-v1-recent.json`).

## 밴드: 항상 한 줄, 버튼 없음

```
● 3 running · impl #341 4/9 · anl 1/4 · rev 1/4 · /workers
```

- `●`는 파란색, 진행도는 기본색, 폴더 태그(`#N`)와 `/workers` 안내는 흐린 색입니다.
- 역할 이름은 `impl`, `anl`, `rev`로 줄입니다. 폴더 태그는 작업 폴더(`#N`)의 worker에만 붙입니다. `n/N`은 현재 단계와 전체 단계이며, 단계를 모르면 생략합니다.
- 줄은 줄바꿈되지 않습니다. 표시 너비(한글 2칸)가 `columns`를 넘으면 다음 순서로 줄입니다. `/workers`, 뒤쪽 worker를 `+N`으로 접기, `● N running`만 남기기, 마지막으로 끝을 `…`로 자르기. 40칸에서 worker 4개는 `● 4 running · impl #341 4/9 · anl 1/4 +2`입니다.
- 실행 중인 worker가 없으면 최근 실행이 있어도 아무것도 그리지 않습니다. 최근 실행은 `/workers` pane에서 봅니다.
- worker는 모든 작업 폴더에서 실행 중인 것만 셉니다. 끝났거나 죽은 worker는 다음 폴링에서 줄에서 빠집니다. 끝난 worker는 토스트로 알리고 `/workers` pane의 최근 실행에 들어갑니다. 시스템 알림은 실패했을 때만 보냅니다. 실패는 종료 코드가 0이 아니거나, dead이거나, verify가 fail인 경우입니다.

## `/workers` pane

`/workers`를 입력하면 pane이 열리고, 한 번 더 입력하면 닫힙니다. 명령은 대화에 아무 글도 넣지 않습니다. 열린 상태는 저장하지 않으므로 세션은 항상 닫힌 채로 시작합니다.

- 목록: 실행 중인 worker, 그다음 최근 실행(2시간 안, 최대 3개)을 그립니다. 1-9로 번호를 매긴 `plain` 버튼이며 숫자 키가 단축키입니다. 9개를 넘으면 `… N more`를 보여 줍니다.
- 상세: 머리줄(역할, 폴더, 경과 시간), `지시`, 모든 단계(한글 이름이 있으면 한글)를 그립니다. 실행 중이면 단계에 `✓` 완료, `▸` 현재, `·` 대기를 붙입니다. 현재 동작(`→ …`)은 영어 그대로 보여 줍니다. 끝난 실행의 단계에는 진행 기호를 붙이지 않습니다. 대신 `마지막 단계 표시: <n>`을 보여 줍니다. 마지막 줄은 끝 상태(`done`, `failed`), 종료 코드, verify 결과입니다. 단계가 없으면 단계 목록을 그리지 않습니다. 긴 `지시`와 단계 이름은 잘리지 않고 다음 줄로 이어집니다. pane 안에서 스크롤됩니다.
- 키: 숫자는 상세 열기, `b`는 목록으로, `q`나 `/workers`는 닫기입니다.
- 최근 실행의 `folder`는 status가 준 값 그대로 보입니다. `recent`가 없거나 형식이 틀리면 기록이 없는 것으로 보고, 오류 줄은 그리지 않습니다.
- 갱신은 기존 3초 폴링을 씁니다. 상세로 보던 worker나 실행이 목록에서 사라지면 목록으로 돌아갑니다.
- 한글 텍스트는 conductor가 쓰는 brief에서 옵니다. 첫 `## ` 제목 위의 `Title-ko: <한글 한 줄>`과 `## Steps` 항목 끝의 `[ko: <한글 단계 이름>]`입니다. 둘 다 선택 사항이며 없으면 영어 이름만 보입니다. `harness status --json`의 `title_ko`와 `steps[].ko`(없으면 `null`)로 모드에 전달됩니다. 두 필드는 추가된 것이며 `version`은 1 그대로입니다. `[ko: …]`는 `steps[].text`에서 잘립니다.

## 동작

- 상태 형식이 버전 1이 아니거나 `harness status`가 실패하거나 시간 초과가 나면 흐린 한 줄 `harness-workers: <reason>`을 그리고 느리게 폴링합니다.
- harness 체크아웃 안이 아니거나 `HARNESS_ROLE=worker`이면 아무것도 하지 않습니다. 체크아웃 안이 아니라는 것은 cwd나 git 루트까지의 조상에 `.harness/asks`가 없다는 뜻입니다.
- 폴링: worker가 실행 중이면 3초, 아니면 30초마다 하며, 루프 하나가 한 번에 한 번만 실행합니다. 다만 세션 종료나 리로드가 남긴 실행은 다음 루프의 첫 실행과 겹칠 수 있습니다. 경과 시간용 1초 시계는 worker가 실행 중일 때만 돕니다. 모드는 그리기만 합니다. 파일을 쓰거나 대화에 글을 넣지 않습니다.

## 알려진 한계

- 세션이 도는 중에 모드를 핫 리로드하면 새 사본이 곧바로 자기 루프를 시작합니다. 옛 사본의 루프는 옛 사본이 내려갈 때까지 계속 돕니다(호스트 문서는 `clock.after` 루프가 계속 돈다고 설명합니다). 이때 토스트가 중복될 수 있습니다. API가 옛 사본에 내려간다는 신호를 주지 않으므로 더 일찍 멈출 방법이 없습니다.
- 체크아웃 밖에서 시작한 세션은 `/clear`나 resume 뒤에야 폴링합니다. 세션 안의 `cd`로는 시작하지 않습니다.
- 시작 단계(환경, cwd, 파일 확인)가 실패하면 `harness-workers: start gate failed: <message>`를 그리고 30초마다 다시 시도합니다. `/clear`는 필요 없습니다.
- 호스트가 `/workers` 명령 등록을 거부하면(내장 명령의 이름일 때) pane은 열 수 없습니다. 같은 이름을 다시 등록하면 앞의 등록을 바꿉니다. 밴드는 그대로 동작합니다.

## 설치

marketplace는 **기본 체크아웃**, 곧 `./install.sh`를 실행한 폴더에서 추가해야 합니다. 작업 폴더(`harness lane`)에서 추가하면 안 됩니다. 폴더 marketplace는 그 폴더에서 바로 읽고, `harness lane rm`이 작업 폴더를 지우기 때문입니다.

```
/plugin marketplace add ~/workspace/my-claude-harness
/plugin install harness-workers@my-claude-harness
```

제거할 때는 `/plugin uninstall harness-workers@my-claude-harness`를 실행합니다. 그다음에 `/plugin marketplace remove my-claude-harness`를 실행합니다.

## 최소 버전

Claude Code 2.1.332입니다. 모드 API를 이 버전의 타입으로 확인했고, 이전 버전은 시험하지 않았습니다. harness 자체는 2.1.277 이상을 지원합니다.

확인한 API는 `AbovePrompt`와 `Pane`의 `ui.render`, `$.command.register`, `$.ui.open/close/panes`, `$.clock.after/every`, `$.process.run`, `$.ui.toast/notify`, `$.session.cwd`, `$.fs.exists`, `$.env.get`입니다.

## 테스트

저장소 루트에서 `bash tests/mod.test.sh`를 실행합니다(`./install.sh --test`에도 들어 있습니다). manifest와 필드 경로 검사는 항상 돕니다. `claude plugin validate`와 단위·계약 테스트는 실제 `claude` 바이너리가 필요하고, 없으면 suite가 실패합니다.

## 문제 해결

- 아무것도 보이지 않음: 실행 중인 worker가 없거나, 세션이 harness 체크아웃 안이 아닙니다. 최근 실행은 `/workers`에서 봅니다.
- `harness-workers: harness status did not run`: `harness`가 PATH에도 `~/.local/bin`에도 없습니다. `./install.sh`를 실행합니다.
- `harness-workers: status format v2 is not supported`: 체크아웃에서 모드를 업데이트합니다.
