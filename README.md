# my-claude-harness

Claude Code의 메인 세션을 **conductor(지휘 세션)** 로 쓰는 사용자 단위 설정입니다. conductor는 소스를 직접 읽거나 고치거나 검증하지 않습니다. 그 일은 백그라운드에서 도는 headless Claude worker에게 맡깁니다.

## 무엇인가

- **conductor**: 사용자와 대화하고 issue·PR을 다룹니다. gate(PreToolUse 훅)가 소스 읽기·수정을 막아서 worker 리포트만 읽을 수 있습니다.
- **worker**: `analyst`, `implementer`, `reviewer`입니다. `analyst`는 조사·계획을 맡습니다(opus). `implementer`는 구현·테스트·커밋을 맡습니다(sonnet, effort high). `reviewer`는 diff를 검토합니다(opus, effort high). analyst는 effort를 지정하지 않아 모델 기본값을 씁니다. 각각 detached headless 세션(`claude -p`)이고, `/analyze` `/implement` `/review` 스킬이 `harness ask`로 띄웁니다.
- **검증**: implementer가 끝내려 하면 Stop 훅이 `harness-verify`(format, lint, test)를 돌리고, 실패하면 되돌려 보냅니다. implementer는 `git push` 전에 `harness-verify run`을 돌립니다. 같은 트리에서는 Stop 훅과 reviewer가 그 통과 기록을 재사용합니다. reviewer는 리포트를 `VERDICT: PASS|FAIL`로 끝냅니다. PR마다 GitHub Actions의 `suite` check가 `./install.sh --test`를 돌립니다([결정 0024](docs/wiki/decisions/0024-suite-check-in-ci.md)).
- **이유**: conductor 컨텍스트에 소스가 올라가지 않아 긴 세션에서도 토큰과 맥락이 유지됩니다. 구현한 쪽과 검토하는 쪽이 다른 세션이라 리뷰가 독립적입니다.

구조와 데이터 흐름은 [docs/architecture.md](docs/architecture.md), 설정·gate 상세는 [docs/reference.md](docs/reference.md).

## 설치

요구 사항: macOS의 `/bin/bash` 3.2, `jq`, `gh`, Claude Code(`claude`) ≥ 2.1.277, `PATH`에 `~/.local/bin`. `install.sh`는 `jq`만 확인합니다. Claude Code 버전과 `gh`는 직접 확인해야 합니다.

```bash
git clone https://github.com/geonhos/my-claude-harness ~/workspace/my-claude-harness
cd ~/workspace/my-claude-harness
./install.sh        # 여러 번 실행해도 결과가 같습니다
```

`install.sh`가 하는 일:
- `claude/agents/*.md`와 `claude/skills/*/`를 `~/.claude/`에 심링크합니다.
- `bin/*`(`harness`, `harness-verify`, `harness-run`, `harness-view`)를 `~/.local/bin`에 링크합니다.
- `~/.claude/settings.json`에 gate·SessionStart·알림 훅과 환경 변수를 병합합니다(백업을 남깁니다).

인자, 링크 정리와 백업 규칙은 [docs/reference.md](docs/reference.md#요구-사항과-설치)에 있습니다.

### 규칙 plugin

plugin `ko`, `en`, `git`, `testing`은 선택 사항입니다. 켜려면 marketplace를 먼저 추가하고 plugin을 설치합니다.

```
/plugin marketplace add geonhos/my-agent-guidance
/plugin install ko@my-agent-guidance
/plugin install en@my-agent-guidance
/plugin install git@my-agent-guidance
/plugin install testing@my-agent-guidance
```

설치 범위는 user로 골라야 합니다. local 범위로 설치하면 작업 폴더(lane)에는 적용되지 않습니다. 명령줄에서는 `claude plugin install ko@my-agent-guidance --scope user`처럼 씁니다. `en`, `git`, `testing`도 같습니다.

plugin이 없으면 빠지는 것:

| plugin | 제공하는 것 | 없으면 harness에 빠지는 것 |
|---|---|---|
| `ko`, `en` | `ko`: 한국어로 글을 쓰는 규칙. `en`: 영어로 글을 쓰는 규칙 | 글에 맞는 글쓰기 규칙(사람이 읽는 글은 사용자의 언어로 평이하게 작성) |
| `git` | 이슈, branch, commit, PR, label의 규칙 | commit 메시지의 형식, PR 제목과 본문의 형식, `Fixes #N`과 `Refs #N`의 사용 규칙, 이슈에 종류 label을 붙이지 않는 규칙, 파일을 지정해 stage하라는 지시, history를 다시 쓰지 말라는 지시 |
| `testing` | test를 쓰고 고르고 실행하는 규칙 | implementer가 받지 못하는 항목: 바꾼 동작의 test를 추가·수정하는 지시, test 선택 기준(`AGENTS.md`가 test를 정하지 않은 저장소), 새 test가 한 번 실패해야 한다는 규칙(risky change가 아닌 변경), lint 실행 지시(verify 설정이 없는 저장소) |

조건, 예외와 근거 결정은 [docs/reference.md](docs/reference.md#규칙-plugin)에 있습니다.

## 레포에 적용

harness를 쓸 저장소에서 한 번 실행합니다.

```bash
cd ~/workspace/<your-repo>
harness init            # 기본: 나만 씁니다
harness init --shared   # 팀 설정으로 커밋합니다
claude                  # 평소처럼 시작합니다
```

- 기본은 `.claude/settings.local.json`(사용자별, 추적 안 됨)에 `"agent": "conductor"`를 씁니다. `--shared`는 `agent` 키만 커밋되는 `.claude/settings.json`에 씁니다. `--no-agent`는 `agent` 키를 쓰지 않습니다.
- `.harness/`(리포트, 로그, 진행 기록, 설정)는 git에 들어가지 않습니다. `harness init`이 git 제외 목록에 추가합니다.
- init하지 않은 저장소에서는 gate와 훅이 아무것도 하지 않고 `harness ask`는 거부됩니다.
- `init`의 `autoCompactWindow`, deny·allow·ask 규칙, `AGENTS.md` 블록, GitHub 라벨, 되돌리기는 [docs/reference.md](docs/reference.md#저장소마다-harness-init)에 있습니다.

## 최신화

harness 체크아웃에서 한 번 실행합니다.

```bash
cd ~/workspace/my-claude-harness
git pull --ff-only
./install.sh
```

이 한 번의 갱신이 모든 저장소에 반영됩니다. agents, skills, bin, 훅은 이 체크아웃에서 심링크되고 기본값은 코드에 있기 때문입니다. `./install.sh`는 새로 추가된 파일과 settings 병합에 필요하며 반복 실행해도 안전합니다.

새 저장소는 `harness init`을 실행합니다(위 "레포에 적용" 참고).

열려 있는 conductor 세션은 시작할 때의 프롬프트를 유지합니다. 갱신 후 `claude`를 다시 시작합니다. worker가 도는 동안에는 갱신하지 않습니다(`harness status`로 확인). 이유는 [실행 중 스크립트를 제자리에서 고치면 깨진다](docs/wiki/troubleshooting/in-place-edit-breaks-running-scripts.md)에 있습니다.

## 제거

```bash
cd ~/workspace/my-claude-harness
./install.sh --uninstall --dry-run   # 지울 것만 출력합니다. 아무것도 바꾸지 않습니다
./install.sh --uninstall             # 실제로 지웁니다
```

- 먼저 conductor 세션을 모두 종료합니다. 제거하면 그 세션의 gate 훅이 사라져서 세션이 깨집니다. 일반 터미널에서 실행합니다.
- 지우는 것, 남기는 것, 거부하는 조건은 [docs/reference.md](docs/reference.md#제거-installsh---uninstall---dry-run---force)에 있습니다.
- 실제로 지울 때는 `settings.json`을 먼저 `*.bak.<타임스탬프>`로 백업합니다.
- 저장소별 상태는 직접 지웁니다. 방법은 [docs/reference.md](docs/reference.md#저장소마다-harness-init)의 되돌리기 항목에 있습니다.

### 체크아웃 옮기기·이름 바꾸기

열려 있는 conductor 세션을 종료하고 `harness-run`이 없는지 확인한 뒤 `mv`로 옮깁니다. 새 폴더에서 `./install.sh`를 실행하면 끊어진 링크와 오래된 훅이 정리되고 새 경로로 다시 연결됩니다. Claude Code의 세션·메모리·trust는 경로별로 저장되므로 `~/.claude/projects/` 이동 같은 추가 단계가 있습니다. 순서와 이유는 [docs/wiki/how-to/move-checkout.md](docs/wiki/how-to/move-checkout.md)에 있습니다.

## 작업 흐름

1. 사용자는 대화로 요청합니다. 작업마다 issue를 만들지는 않습니다. 사용자가 지정한 issue나 계획 issue가 있으면 연결합니다. 사용자가 결정·승인·조치해야 하는데 지금 물을 수 없으면 conductor가 issue를 엽니다. 해당하는 경우는 다음과 같습니다.
   - 승인을 기다리는 큰 작업의 계획
   - 날짜나 사건을 기다리는 결정
   - 사용자만 할 수 있는 조치(기기 설정, 다른 저장소의 `harness init`, GitHub에서 삭제)
2. 큰 작업은 `/analyze`로 계획을 세워 issue에 올리고 사용자 승인을 기다립니다. 큰 작업은 동작·설계 변경, 보안·권한·훅 같은 위험 영역, 예상 비용 $5 이상입니다. agent 프롬프트·스킬 변경(`claude/agents/`, `claude/skills/`, `AGENTS.md`)도 큰 작업입니다. 작은 작업은 승인 없이 진행합니다. 승인이 필요 없는 계획은 PR 본문에 씁니다.
3. `harness lane <issue#>`가 작업 폴더를 만듭니다. 저장소 옆 `../<repo>-<issue#>`의 git worktree이고 브랜치는 `feat|fix|docs/<issue#>-<slug>`입니다. 코드 변경은 항상 여기서 합니다. 기본 폴더에서 `harness ask implementer`는 거부됩니다. `harness lane`은 지금은 issue 번호만 받습니다. 그래서 issue 없이 코드를 바꿀 때도 폴더에 쓸 issue를 하나 엽니다.
4. `harness -C <폴더> ask implementer '...'`로 구현합니다. lint·test를 통과해야 리포트가 나옵니다.
5. PR은 크기와 관계없이 열기 전에 `/review`를 거칩니다. 문서만 바꾸는 PR은 예외입니다. 바뀐 파일이 모두 Markdown이어야 문서만 바꾸는 PR입니다. prompt 파일, `CLAUDE.md`, `.claude/` 아래 파일이 하나라도 있으면 아닙니다. prompt 파일은 agent prompt, skill, `AGENTS.md`, 도구가 여기에 써 넣는 template입니다.
   - Critical/Major가 있으면 FAIL입니다. FAIL을 고친 뒤에는 `/review`를 다시 합니다. 마지막 리뷰가 FAIL인 PR은 열지 않습니다. 이 규칙은 gate가 검사하지 않습니다.
   - conductor는 한 PR의 세 번째 FAIL 수정 round를 보내기 전에 사용자에게 묻습니다.
   - risky change가 아닌 변경이 PASS하면 conductor가 바로 PR을 엽니다. Minor와 `Style` 항목은 backlog에 적습니다.
   - risky change가 PASS하면 conductor가 Minor와 `Style` 항목을 implementer에게 한 번 보냅니다. 판단이 어려우면 risky change로 봅니다. 그 round 뒤에 남은 Minor는 backlog에 적습니다. risky change의 정의는 [AGENTS.md](AGENTS.md)에 있습니다.
   - backlog는 주 폴더의 `.harness/backlog.md`입니다. flake 기록이나 범위 밖 버그처럼 PR이 담지 못하는 항목도 여기에 한 줄로 적습니다. 이런 항목에는 issue를 만들지 않습니다. 사용자가 결정하거나 조치해야 하는 항목은 예외입니다.
   - 근거는 [결정 0028](docs/wiki/decisions/0028-issues-for-what-the-user-reads.md)에 있습니다. 0028은 [결정 0023](docs/wiki/decisions/0023-minors-in-the-same-pr.md)의 일부를 바꿉니다.
6. conductor가 PR을 만듭니다. issue가 있으면 본문에 `Fixes #N`을 씁니다. issue를 닫지 않는 PR은 `Refs #N`을 씁니다. issue가 없으면 두 줄 모두 쓰지 않습니다. conductor는 `gh pr checks <n> --watch`로 `suite` check의 통과를 확인합니다. merge는 사용자가 하거나, 사용자가 시킨 대로 conductor가 `gh pr merge <n> --squash`로 합니다. 이때 ask 규칙이 매번 사용자에게 확인을 받고, gate는 `--admin`을 거부합니다.
7. merge 뒤 `harness lane rm <issue#>`가 폴더와 브랜치를 지웁니다. PR이 merge됐으면 원격 브랜치도 지웁니다. 거부하는 경우는 [docs/reference.md](docs/reference.md#harness-lane-rm-issuepath---force)에 있습니다.

겹치지 않는 파일을 건드리는 작업은 폴더를 나눠 병렬로 돌립니다. 상태(`.harness/`)가 폴더마다 따로라 implementer 여럿이 동시에 돕니다. 자세한 규칙은 [docs/wiki/how-to/work-folders.md](docs/wiki/how-to/work-folders.md).

## 진행 보기

- worker 진행 표시(mod): 실행 중인 worker를 conductor 프롬프트 위 한 줄로 봅니다. 최근 실행은 `/workers` pane에서 봅니다(다음 절).
- `harness report <role>`: 끝난 실행의 리포트를 다시 봅니다. 원본 스트림은 `.harness/log/`에 있습니다.
- 데스크톱 알림: conductor가 사용자 입력을 기다리면 macOS 알림이 뜹니다(`osascript` 필요).
- `harness status`와 `.harness/progress.md`로 worker 상태와 최근 ask를 봅니다.

## 워커 진행 표시 (mod)

`mods/harness-workers`는 conductor 프롬프트 위에 worker 진행을 보여 주는 Claude Code mod입니다. `harness status --json --all`만 읽으므로 입력할 것이 없습니다.

- 밴드, `/workers` pane, 토스트와 알림의 동작은 [`mods/harness-workers/README.md`](mods/harness-workers/README.md)에 있습니다.
- 설치(명령은 Claude Code 안에서 입력합니다). marketplace는 `./install.sh`를 실행한 **기본 체크아웃**에서 추가합니다. 작업 폴더(`harness lane`)에서 추가하면 안 됩니다. 폴더 marketplace는 그 폴더를 계속 읽는데, 작업 폴더는 `harness lane rm`이 지웁니다.
  ```
  /plugin marketplace add ~/workspace/my-claude-harness
  /plugin install harness-workers@my-claude-harness
  ```
- 제거: `/plugin uninstall harness-workers@my-claude-harness`, `/plugin marketplace remove my-claude-harness`. `install.sh`는 mod 설정을 건드리지 않습니다.
- 필요한 Claude Code 최소 버전은 [mod README](mods/harness-workers/README.md)의 "최소 버전"에 있습니다.

## 주요 명령

| 명령 | 용도 |
|------|------|
| `harness ask <agent> '<instruction>'` | worker에게 맡깁니다(보통 스킬이 호출). `--timeout MS`, `--keep`, `--no-lane`은 지시문 앞뒤 어디에나 둘 수 있고, `--`로 옵션을 끝냅니다 |
| `harness wait <agent>` | 실행 중인 worker가 끝날 때까지 기다립니다 |
| `harness report <agent>` | 리포트를 다시 봅니다 |
| `harness status [--json [--all]]` | worker 상태. `--json`은 기계가 읽는 JSON, `--all`은 모든 작업 폴더([형식](docs/reference.md)) |
| `harness lane <issue#> [slug]`, `lane ls`, `lane rm` | 작업 폴더 생성·목록·삭제 |
| `harness close <agent>` | 끝난 슬롯을 비웁니다. 실행 중이면 exit 4로 거부하고, `--force`를 주면 멈춥니다 |
| `harness metrics` | ask·종료·소요 시간 통계와 wiki 상태 |
| `harness wiki-lint` | wiki 형식 검사 |
| `harness -C <폴더> <명령>` | 다른 작업 폴더에서 실행합니다 |

exit code, 설정 키, 전체 CLI는 [docs/reference.md](docs/reference.md).

## 규칙과 지식이 있는 곳

- [AGENTS.md](AGENTS.md): 다음을 담습니다.
  - 모든 agent가 따르는 프로젝트 규칙(언어, 브랜치, 테스트, wiki 규칙)
  - Claude Code 전용 메모(역할, gate, 완료 판정)

  `CLAUDE.md`, `.claude/CLAUDE.md`, `CLAUDE.local.md`를 만들면 Claude Code가 `AGENTS.md`를 읽지 않으므로 만들지 않습니다(`tests/install.test.sh`가 검사합니다, [wiki](docs/wiki/troubleshooting/agents-md-ignored-when-claude-md-exists.md)).
- [claude/agents/conductor.md](claude/agents/conductor.md): conductor의 동작 지침.
- [docs/wiki/index.md](docs/wiki/index.md): 함정(troubleshooting), 절차(how-to), 결정(decisions). 리포트의 Notes는 `wiki` label이 있는 저장소에서만 `wiki inbox` issue의 댓글이 됩니다. `harness init`이 이 label을 만듭니다. label이 없으면 Notes는 리포트에 그대로 남습니다. 댓글이 된 Notes는 검토를 거친 PR로 wiki 페이지가 됩니다.
- `docs/research/`: 실험과 조사의 요약.

## 테스트

```bash
./install.sh --test    # tests/*.test.sh를 병렬로 돌립니다(약 70초)
bash tests/<x>.test.sh # 스위트 하나만
```

가짜 `tests/fake-claude`를 쓰므로 Claude 없이 돕니다.
