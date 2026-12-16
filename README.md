# harness

Claude Code 플러그인 하나로 요청의 난이도에 맞는 모델을 고릅니다.
메인 세션이 난이도를 판단하고, 그 난이도에 맞는 모델의 서브에이전트에 일을 맡깁니다.
이 플러그인은 아무것도 막지 않고, 검사하지 않고, 테스트 스위트도 없습니다.

## 동작

세션을 시작할 때 훅이 `routing.md`를 컨텍스트에 넣습니다.
메인 세션은 질문과 대화를 직접 처리하고, 코드 변경과 코드 검색은 아래 세 에이전트에 맡깁니다.

| 에이전트 | 모델 | 언제 쓰는가 |
| --- | --- | --- |
| `harness:light` | Haiku | 할 일의 단계를 이미 아는 작업입니다. 오타 수정, 검색, 호출처 찾기, 이름 바꾸기, 포맷팅, 작은 문서 수정이 해당합니다. |
| `harness:standard` | Sonnet | 범위가 분명한 일반 개발입니다. 기능 추가, 재현되는 버그 수정, 테스트가 해당합니다. 판단이 서지 않으면 이 에이전트를 씁니다. |
| `harness:heavy` | Opus | 원인을 모르거나, 설계 결정이 필요하거나, 연결된 파일이 많거나, 실수 비용이 큰 작업입니다. 인증, 결제, 데이터, 배포가 해당합니다. |

## 설치

```
claude plugin marketplace add geonhos/my-claude-harness --scope local
claude plugin install harness@my-claude-harness --scope local
```

`--scope local`은 현재 저장소에만 적용됩니다. 새 세션부터 효과가 나타납니다.

## 업데이트와 제거

```
claude plugin update harness@my-claude-harness
claude plugin uninstall harness@my-claude-harness --scope local
```

## superpowers를 한 저장소에서만 끄기

두 플러그인이 같은 일을 하면 지시가 충돌합니다. 해당 저장소 안에서 다음 명령을 실행합니다.

```
claude plugin disable superpowers@superpowers-marketplace --scope local
```

## 모델 바꾸기

저장소를 포크하고 `agents/light.md`, `agents/standard.md`, `agents/heavy.md`의 `model:` 값을 바꿉니다.
그 뒤에 포크를 마켓플레이스로 추가해 다시 설치합니다.

## 이전 하네스로 돌아가기

이전 하네스는 태그 `legacy`(`e5d718d`)에 남아 있습니다.
`git checkout legacy`로 내용을 확인하고, 그 시점의 `install.sh`로 설치합니다.

## 이전 하네스 제거하기

이전 하네스를 설치했다면 이 변경을 가져오기 전에 제거합니다.
이 변경이 `install.sh`와 훅 파일을 지우기 때문입니다.
설치했던 체크아웃에서 다음 명령을 실행합니다.

```
./install.sh --uninstall
```

이 명령은 링크와 훅, 설치가 넣은 설정 키를 제거합니다.
백업 파일은 남습니다.
`harness init`이 저장소마다 만든 상태도 남습니다.
각 저장소에서 `.harness/`를 지우십시오.
`.claude/settings.local.json`의 `agent`, `autoCompactWindow` 키와 권한 규칙도 지우십시오.
`AGENTS.md`의 `harness:rules` 블록도 지우십시오.
