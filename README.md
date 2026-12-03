# my-claude-harness

Claude Code의 메인 세션을 **conductor(지휘 세션)** 로 쓰는 사용자 단위 설정입니다. conductor는 소스를 직접 읽거나 고치거나 검증하지 않습니다. 그 일은 백그라운드에서 도는 headless Claude worker 셋에게 맡깁니다.

## 무엇인가

- **conductor**: 사용자와 대화하고 issue·PR을 다룹니다. gate(PreToolUse 훅)가 소스 읽기·수정을 막아서 worker 리포트만 읽을 수 있습니다.
- **worker**: `analyst`, `implementer`, `reviewer` 셋입니다. `analyst`는 조사·계획을 맡습니다(opus). `implementer`는 구현·테스트·커밋을 맡습니다(sonnet, effort high). `reviewer`는 diff를 검토합니다(opus, effort high). analyst는 effort를 지정하지 않아 모델 기본값을 씁니다. 각각 detached headless 세션(`claude -p`)이고, `/analyze` `/implement` `/review` 스킬이 `harness ask`로 띄웁니다.
- **검증**: implementer가 끝내려 하면 Stop 훅이 `harness-verify`(format, lint, test)를 돌립니다. 실패하면 되돌려 보냅니다. implementer는 `git push` 전에 `harness-verify run`을 돌려야 합니다. git의 `pre-push` 훅이 통과 기록이 없는 트리의 push를 거부합니다. `harness-run`은 이 훅을 implementer의 환경 변수로만 설정하며, 저장소의 설정은 바꾸지 않습니다. implementer의 PreToolUse 훅은 `--no-verify`가 든 push 명령을 막습니다. 이 검사는 보안 경계가 아니며, 한계는 `docs/architecture.md`에 있습니다. 같은 트리에서는 Stop 훅이 그 기록을 재사용합니다. reviewer는 리포트에 `reviewed: <sha>` 줄을 쓰고 `VERDICT: PASS|FAIL`로 끝냅니다. `harness`가 판정을 `<git-common-dir>/harness/review.verdicts`에 `<tree> PASS|FAIL <epoch> <ask-id>`로 남깁니다.
- **이유**: conductor 컨텍스트에 소스가 올라가지 않아 긴 세션에서도 토큰과 맥락이 유지됩니다. 구현한 쪽과 검토하는 쪽이 다른 세션이라 리뷰가 독립적입니다.

구조와 데이터 흐름은 [docs/architecture.md](docs/architecture.md), 설정·gate 상세는 [docs/reference.md](docs/reference.md).

## 설치

요구 사항: macOS의 `/bin/bash` 3.2, `jq`, `gh`, Claude Code(`claude`) ≥ 2.1.277, `PATH`에 `~/.local/bin`. `install.sh`는 `jq`만 확인합니다. Claude Code 버전과 `gh`는 직접 확인해야 합니다.

```bash
git clone https://github.com/geonhos/my-claude-harness ~/workspace/my-claude-harness
cd ~/workspace/my-claude-harness
./install.sh        # 여러 번 실행해도 결과가 같습니다
```

`install.sh`가 받는 인자는 `--test`, `--uninstall [--dry-run] [--force]`, `--help`(`-h`)입니다. 인자가 없으면 설치합니다. 모르는 인자나 남는 인자가 있으면 오류 한 줄과 usage를 stderr에 출력합니다. 이때 exit 1이고 아무것도 바꾸지 않습니다. `--help`와 `-h`는 usage만 출력합니다. 작업 폴더(`harness lane`)에서 설치하면 링크가 그 폴더를 가리키게 됩니다.

`install.sh`가 하는 일:
- `claude/agents/*.md`와 `claude/skills/*/`(한국어 작성 스킬 `korean-writing` 포함)를 `~/.claude/`에 심링크합니다.
- `bin/*`(`harness`, `harness-verify`, `harness-run`, `harness-view`)를 `~/.local/bin`에 링크합니다.
- `~/.claude/settings.json`에 gate·SessionStart·알림 훅과 환경 변수를 병합합니다(백업을 남깁니다).
- 체크아웃을 옮겨서 끊어진 harness 링크는 백업 없이 새 링크로 바꿉니다. 존재하지 않는 경로를 가리키는 harness 훅 항목은 지웁니다. 다른 체크아웃의 훅 항목은 지우지 않고 경고합니다.
- 싣는 이름의 자리에 다른 링크가 있을 수 있습니다. 살아 있는 다른 체크아웃의 링크이거나, 끊어졌어도 harness 모양이 아니면 아래처럼 처리합니다.
  - `agents`에서는 `agents/<이름>.bak.<타임스탬프>`로 백업하고 새로 링크합니다.
  - `skills`에서는 `skills.bak/<이름>.<타임스탬프>`로 백업하고 새로 링크합니다.
  - `~/.local/bin`에서는 백업 없이 덮어씁니다.
- `skills`의 끊어진 링크는 대상에서 마지막 `/` 앞 부분을 실제 경로로 풉니다. 그 값이 이 체크아웃의 `claude/skills`와 정확히 같으면 `pruned dangling link …` 줄을 출력하고 지웁니다. 경로를 다른 표기로 적었어도 같은 것으로 봅니다. 그 디렉터리도 이미 없으면 `$REPO/claude/skills`와 `$REPO_P/claude/skills`(논리 경로와 `pwd -P` 경로) 두 표기만 같은 것으로 봅니다. 다른 체크아웃의 `claude/skills`나 이 체크아웃의 다른 디렉터리·하위 디렉터리를 가리키는 링크는 건드리지 않습니다. 일반 디렉터리와 살아 있는 링크도 건드리지 않습니다.

## 레포에 적용

harness를 쓸 저장소에서 한 번 실행합니다.

```bash
cd ~/workspace/<your-repo>
harness init            # 기본: 나만 씁니다
harness init --shared   # 팀 설정으로 커밋합니다
claude                  # 평소처럼 시작합니다
```

- 기본은 `.claude/settings.local.json`(사용자별, 추적 안 됨)에 `"agent": "conductor"`를 씁니다. `--shared`는 `agent` 키만 커밋되는 `.claude/settings.json`에 씁니다. `--no-agent`는 `agent` 키를 쓰지 않습니다.
- `agent`와 같은 파일에 `"autoCompactWindow": 400000`도 씁니다. conductor 세션이 컨텍스트 40만 토큰 근처에서 자동 압축하게 하는 값입니다. 그 파일에 이미 값이 있거나 추적되는 `.claude/settings.json`에 값이 있으면 그 값을 존중해 쓰지 않습니다. 그 파일이 다른 `agent`를 두고 있거나 `--no-agent`면 쓰지 않습니다. 작업 폴더(`harness lane`)에서는 추적되는 `.claude/settings.json`에 이 키를 쓰지 않고 로컬 파일에 씁니다. 다만 추적되는 파일이 다른 `agent`를 두고 있으면 작업 폴더에서도 쓰지 않습니다. worker는 환경 변수로 16만 토큰을 씁니다.
- worker deny 규칙 스물세 개를 옵션과 상관없이 항상 `.claude/settings.local.json`에 추가합니다. 목록은 [docs/reference.md](docs/reference.md)에 있고, 대상은 다음과 같습니다.
  - reset·clean 규칙 2개: `git reset *--hard*`, `git clean *`
  - force push 규칙 4개: `git push *--force*`, `git push -f*`, `git push * -f*`, `git push * +*`
  - 작업 트리와 stash를 버리는 명령 규칙 5개: `git checkout -- .`·`git checkout .`·`git restore .`·`git stash drop*`·`git stash clear*`
  - 원격 브랜치 삭제 규칙 4개: `git push *--delete*`, `git push -d*`, `git push * -d*`, `git push * :**`
  - 읽기 차단 규칙 8개: `.env`·`.env.*`·`~/.ssh/**`·`~/.aws/**`·`~/.config/gh/**`·`~/.gnupg/**`·`~/.npmrc`·`~/.git-credentials`
- 이 deny 규칙은 init을 실행한 체크아웃에만 생기고 끌 수 없습니다. 기존 `permissions` 항목은 유지하고 빠진 규칙만 덧붙입니다. 다음 경우에 init은 아무것도 만들지 않고 파일을 그대로 둔 채 이유를 stderr에 출력하고 실패합니다.
  - 쓸 파일이 JSON이 아니거나 비어 있는 경우
  - 최상위나 `permissions`가 객체가 아닌 경우
  - `permissions.deny`가 배열이 아닌 경우
- allow 규칙 `Bash(harness)`, `Bash(harness *)`도 같은 파일에 추가합니다. ask 규칙 `Bash(harness * --force*)`(#316)와 `Bash(gh pr merge*)`(#413)도 추가합니다. allow 규칙이 없으면 conductor의 `harness` 호출이 모두 auto 모드 분류기로 갑니다. 분류기는 `harness lane rm`을 53번 중 3번 막았고 `harness wait`·`status`는 판정 없이 두 번 막았습니다. ask 규칙은 `--force`가 붙은 호출(`lane rm --force`, `close --force`, `-C <dir>` 형태 포함)을 사용자에게 묻습니다. worker는 같은 파일을 읽지만 `harness ask`, `-C`, `lane`, `close`는 `--disallowedTools`로 막혀 있습니다(deny가 allow보다 우선합니다). `harness status`, `report`, `metrics`, `wiki-lint`는 worker도 실행할 수 있습니다. 기존 `allow`·`ask` 항목은 유지하고 빠진 규칙만 덧붙입니다. `permissions.allow`나 `permissions.ask`가 배열이 아니면 init이 실패합니다.
- 이 규칙은 안전벨트이지 샌드박스가 아닙니다(결정 0021). 다음 형태는 걸리지 않습니다: `git -C <dir>` 형태, `git checkout HEAD -- .`, `git restore --source=HEAD --worktree .`, `sh -c`, 묶은 짧은 flag(`git push -ud origin x`), `git`의 절대 경로(`/usr/bin/git push --force`). 파일 하나를 되돌리는 `git restore <file>`·`git checkout -- <file>`은 막지 않습니다. `Read(.env.*)`는 `.env.example` 편집도 막습니다. `&&`로 이은 명령은 한 부분만 걸려도 통째로 거부됩니다.
- `.harness/`(리포트, 로그, 진행 기록, 설정)는 git에 들어가지 않습니다. `harness init`이 git 제외 목록에 추가합니다.
- `AGENTS.md`에 작업 규칙 블록(`<!-- harness:rules begin -->` … `<!-- harness:rules end -->`)을 씁니다. 내용은 `claude/templates/agents-rules.md`입니다. 파일이 없으면 만들고 git 제외 목록에 넣으며, `--shared`면 제외하지 않습니다. 파일이 있으면 마커 밖의 글은 한 글자도 바꾸지 않고 블록만 덧붙이거나 갱신합니다. 마커가 깨져 있으면 init은 아무것도 바꾸지 않고 실패합니다. 작업 폴더(`harness lane`)에서는 git에 보이는 변경을 만들지 않습니다. `CLAUDE.md`, `.claude/CLAUDE.md`, `CLAUDE.local.md`가 있으면 Claude Code가 `AGENTS.md`를 읽지 않습니다. 그래서 그 파일에 `@AGENTS.md` 줄을 넣으라고 stderr로 안내할 뿐 고치지 않습니다. 되돌리려면 블록을 지웁니다(init이 만든 파일이면 파일과 제외 목록의 `AGENTS.md` 줄도 지웁니다).
- GitHub 저장소에 `follow-up`, `needs-user`, `wiki` 라벨이 없으면 `gh label create`로 만듭니다. 라벨이 없으면 `gh issue create --label`이 실패하기 때문입니다. 이미 있는 라벨은 색과 설명을 바꾸지 않습니다. 이 단계는 주 폴더에서만 돌고 `harness lane`의 작업 폴더에서는 돌지 않습니다. `gh`, git 저장소, remote 중 하나가 없으면 라벨을 만들지 않습니다. `gh` 호출이 실패하거나 10초 안에 답하지 않아도 만들지 않습니다. 이때는 이유를 한 줄 출력하고 init을 계속합니다.
- init하지 않은 저장소에서는 gate와 훅이 아무것도 하지 않고 `harness ask`는 거부됩니다.
- 되돌리기(저장소별): `.harness/asks/`를 지우고, `agent` 키를 지웁니다. deny 규칙 스물세 개와 allow·ask 규칙은 `.claude/settings.local.json`에 남으므로 직접 지웁니다. 이 규칙은 그 체크아웃에서 도는 모든 Claude Code 세션(conductor와 `--agent solo` 포함)에 적용됩니다. 세션 하나만 끄려면 `HARNESS_ROLE=worker claude --agent solo`로 시작합니다. 전역 설치(링크와 훅)를 지우는 방법은 아래 "제거"에 있습니다. 이 저장소별 되돌리기는 `--uninstall`이 하지 않으므로 직접 합니다. GitHub에 만든 라벨은 남습니다.

## 최신화

harness 체크아웃에서 한 번 실행합니다.

```bash
cd ~/workspace/my-claude-harness
git pull --ff-only
./install.sh
```

이 한 번의 갱신이 모든 저장소에 반영됩니다. agents, skills, bin, 훅은 이 체크아웃에서 심링크되고 기본값은 코드에 있기 때문입니다. `./install.sh`는 새로 추가된 파일과 settings 병합에 필요하며 반복 실행해도 안전합니다.

- 새 저장소는 `harness init`을 실행합니다(위 "레포에 적용" 참고).
- 기존 저장소는 `harness init`을 다시 실행하지 않아도 됩니다. 다시 실행해도 안전합니다. 기존 `.harness/config.json`, 진행 기록, 리포트, 로그는 건드리지 않습니다. `agent`가 이미 `conductor`이고 deny·allow·ask 규칙이 모두 있으면 settings에 아무것도 쓰지 않습니다.
- 다시 실행하면 도움이 되는 경우는 다음과 같으며 필수는 아닙니다.
  - 2026-11-13 이전에 init한 저장소: git 제외 목록에 `.harness/`만 있습니다. 다시 실행하면 빠진 항목(`.claude/settings.local.json`, `.claude/settings.local.json.bak`, `.claude/agent-memory/`, `docs/superpowers/`)이 추가됩니다. 없으면 `git status`에 나타날 수 있습니다.
  - settings 파일에 `"agent": "conductor"`가 없는 경우.
  - #165 이전에 init한 저장소: deny 규칙이 없습니다. 다시 실행하면 추가되고, 그 전에는 `harness ask`가 경고합니다. #413 이전에 init한 저장소도 같은 경고가 나옵니다. 새 deny 규칙 열네 개와 merge ask 규칙이 없기 때문입니다.
  - 설정 파일이 가리키는 훅 스크립트가 없으면 `harness ask`가 경고합니다. `conductor-gate`가 없으면 conductor가 gate 없이 돌게 되므로 시작을 거부합니다(#413). 체크아웃에서 `./install.sh`를 다시 실행하면 고쳐집니다.
  - #316 이전에 init한 체크아웃과 작업 폴더: `harness` allow·ask 규칙이 없습니다. 각 폴더에서 `harness init`을 한 번 더 실행해야 하고, 그 전에는 `harness ask`가 경고합니다.
  - #243 이전에 init한 저장소: `AGENTS.md`에 harness 규칙 블록이 없습니다. `harness init`을 다시 실행하면 만들거나 덧붙입니다.
  - #390 이전에 init한 저장소: `follow-up`, `needs-user`, `wiki` 라벨이 없을 수 있습니다. 주 폴더에서 `harness init`을 다시 실행하면 없는 라벨을 만듭니다.
- `harness lane`이 만든 작업 폴더는 주 폴더의 제외 목록을 공유합니다. 새로 만들 때 `harness init`이 함께 돕니다. `harness -C <lane> ask`는 그 폴더 자신의 `settings.local.json`을 확인합니다. 그래서 #165 이전에 만든 작업 폴더는 그 폴더에서 `harness init`을 실행할 때까지 경고합니다. 주 폴더에서 다시 실행해도 소용없습니다.
- 열려 있는 conductor 세션은 시작할 때의 프롬프트를 유지합니다. 갱신 후 `claude`를 다시 시작합니다. worker가 도는 동안에는 갱신하지 않습니다(`harness status`로 확인). 이유는 [실행 중 스크립트를 제자리에서 고치면 깨진다](docs/wiki/troubleshooting/in-place-edit-breaks-running-scripts.md)에 있습니다.

## 제거

```bash
cd ~/workspace/my-claude-harness
./install.sh --uninstall --dry-run   # 지울 것만 출력합니다. 아무것도 바꾸지 않습니다
./install.sh --uninstall             # 실제로 지웁니다
```

- 먼저 conductor 세션을 모두 종료합니다. 제거하면 그 세션의 gate 훅이 사라져서 세션이 깨집니다. 일반 터미널에서 실행합니다.
- `harness-run <role> <id> <root>` 프로세스가 살아 있으면 `--uninstall`이 거부합니다(`vim harness-run` 같은 프로세스는 막지 않습니다). worker가 `harness-verify`를 잃기 때문입니다. 끝나기를 기다립니다. 감수하려면 `--force`를 줍니다. `--dry-run`은 이 검사를 하지 않습니다.
- 지우는 것:
  - `~/.claude/agents`, `~/.claude/skills`, `~/.local/bin`에서 이 체크아웃으로 이어지는 링크(현재 14개)
  - `~/.claude/settings.json`의 훅 항목 세 개(gate, resume, notify)
  - 키 일곱 개: `promptCacheTtl`, `subagentPromptCacheTtl`, `env.BASH_DEFAULT_TIMEOUT_MS`, `env.BASH_MAX_TIMEOUT_MS`, `attribution.commit`, `attribution.pr`, `attribution.sessionUrl`
- 키는 값이 install이 쓴 값과 같을 때만 지웁니다. 값이 다르면 남기고 알립니다. 값이 같으면 install 전에 사용자가 직접 넣은 값이라도(예: 자기 `attribution.sessionUrl: false`) 지웁니다. 비게 된 `env`와 `attribution`도 지웁니다. `attribution`이 객체가 아니면(예: `false`) 건드리지 않고 남겼다고 알립니다. install도 `attribution`의 세 키가 이미 다른 값이면 그 값을 남기고 경고합니다. `attribution`이 객체가 아니면(예: `false`) install도 그대로 두고 경고합니다.
- 지우지 않는 것:
  - 다른 훅과 다른 키
  - 백업 파일(`settings.json.bak.*`, `agents/*.bak.*`, `skills.bak/*`). 목록만 출력합니다.
  - 다른 체크아웃에서 만든 링크와 훅. 그 체크아웃이 남아 있으면 경고만 합니다. 그쪽에서 `./install.sh --uninstall`을 실행해야 합니다.
  - `~/.claude/projects`
  - 저장소별 `harness init` 상태
- 링크가 이 체크아웃에서 왔는지는 가리키는 경로로 판단합니다. 일반 파일과 디렉터리는 건드리지 않습니다. 대상이 `$REPO/`로 시작하는 링크는 저장소에서 지워진 이름이어도 끊어졌다면 지웁니다. 대상이 다른 경로인 끊어진 링크는 이 체크아웃에 있는 이름이고 대상 경로 끝이 같을 때만 지웁니다.
- 이 체크아웃의 훅은 경로에 한글이나 공백이 있어도 지웁니다. 다만 옮기기 전 옛 경로에 공백이나 셸 특수문자가 있었다면 그 옛 훅은 남깁니다. 사용자가 만든 래퍼 명령과 구별할 수 없기 때문입니다. 그런 훅은 `settings.json`에서 직접 지웁니다.
- 실제로 지울 때는 `settings.json`을 먼저 `*.bak.<타임스탬프>`로 백업합니다.
- 저장소별 상태는 "레포에 적용"의 되돌리기 항목대로 직접 지웁니다.

### 체크아웃 옮기기·이름 바꾸기

열려 있는 conductor 세션을 종료하고 `harness-run`이 없는지 확인한 뒤 `mv`로 옮깁니다. 새 폴더에서 `./install.sh`를 실행하면 끊어진 링크와 오래된 훅이 정리되고 새 경로로 다시 연결됩니다. Claude Code의 세션·메모리·trust는 경로별로 저장되므로 `~/.claude/projects/` 이동 같은 추가 단계가 있습니다. 순서와 이유는 [docs/wiki/how-to/move-checkout.md](docs/wiki/how-to/move-checkout.md)에 있습니다.

## 작업 흐름

1. 사용자가 대화로 요청하면 conductor가 GitHub issue를 만들거나 연결합니다.
2. 큰 작업은 `/analyze`로 계획을 세워 issue에 올리고 사용자 승인을 기다립니다. 큰 작업은 동작·설계 변경, 보안·권한·훅 같은 위험 영역, 예상 비용 $5 이상입니다. agent 프롬프트·스킬 변경(`claude/agents/`, `claude/skills/`, `AGENTS.md`)도 큰 작업입니다. 작은 작업은 승인 없이 진행합니다.
3. `harness lane <issue#>`가 작업 폴더를 만듭니다. 저장소 옆 `../<repo>-<issue#>`의 git worktree이고 브랜치는 `feat|fix|docs/<issue#>-<slug>`입니다. 코드 변경은 항상 여기서 합니다. 기본 폴더에서 `harness ask implementer`는 거부됩니다.
4. `harness -C <폴더> ask implementer '...'`로 구현합니다. lint·test를 통과해야 리포트가 나옵니다.
5. PR은 크기와 관계없이 열기 전에 `/review`를 거칩니다. `docs/` 아래의 Markdown과 `README.md` 파일만 바꾸는 PR은 예외입니다. `README.md` 파일은 저장소의 어느 폴더에 있어도 해당합니다. Critical/Major가 있으면 FAIL입니다. FAIL을 고친 뒤에는 `/review`를 다시 합니다. 한 변경의 리뷰가 같은 종류의 결함으로 두 번 FAIL할 수 있습니다. 그러면 conductor는 같은 설계 안의 수정을 더 보내지 않습니다. 먼저 `/analyze`로 그 종류의 결함이 생기지 않는 설계를 찾습니다. 그 결과를 계획으로 보여 주고 승인을 기다립니다. FAIL 뒤에 conductor는 그 리뷰의 Minor와 Style 항목도 수정 요청에 함께 넣습니다. PASS 뒤에는 reviewer의 Minor와 Style 항목을 고칩니다. conductor가 두 항목을 implementer에게 한 번 함께 보냅니다. 이 수정은 같은 PR에 담습니다. 수정 커밋의 재리뷰에는 조건이 있습니다. 그 수정이 코드, 테스트, agent 프롬프트나 스킬(`claude/agents/`, `claude/skills/`, `AGENTS.md`)을 바꿀 때만 재리뷰합니다. 그 밖의 문서나 주석만 고친 수정은 재리뷰하지 않습니다. 이 round는 PR마다 한 번입니다. 남은 Minor는 `follow-up` issue 하나로 남깁니다. 남은 Minor는 두 가지입니다. 하나는 implementer가 범위 안에서 고치지 못한 것입니다. 다른 하나는 이 round 뒤에 통과한 리뷰에서 나온 것입니다. 그 통과한 리뷰의 Style 항목은 implementer에게 한 번 더 보냅니다. 이 수정은 다시 리뷰하지 않습니다. conductor gate는 `gh pr create --head <branch> ...` 형태만 받습니다. `--head <branch>`는 `create` 바로 뒤에 적어야 합니다. gate는 PR head 트리에 통과 기록이 없으면 거부합니다. 그 트리의 마지막 리뷰가 FAIL이어도 거부합니다. 거부된 PR은 사용자가 자기 터미널에서 엽니다.
6. conductor가 PR을 만듭니다(본문에 `Fixes #N`, issue를 닫지 않는 PR은 `Refs #N`). merge는 사용자가 하거나, 사용자가 시킨 대로 conductor가 `gh pr merge <n> --squash`로 합니다. 이때 ask 규칙이 매번 사용자에게 확인을 받고, gate는 `--admin`을 거부합니다.
7. merge 뒤 `harness lane rm <issue#>`가 폴더와 브랜치를 지웁니다. PR이 merge 또는 close되고 미푸시 커밋이 없을 때만 지워집니다. ignored 파일이 사라질 때도 거부합니다. PR이 merge됐으면 원격 브랜치도 지웁니다. `~/.claude/agents`, `~/.claude/skills`, `~/.local/bin`의 링크가 그 폴더를 가리켜도 거부합니다. 이때는 주 폴더에서 `./install.sh`를 실행한 뒤 다시 지웁니다. `--force`는 이 검사를 건너뜁니다. 진행 기록은 주 폴더의 `progress.jsonl`에 이미 있으므로 지워지지 않습니다.

`follow-up` 라벨은 harness가 찾았고 PR에 담을 수 없는 항목에 붙입니다. flake 기록, 범위 밖의 버그, reminder, 위 5번에서 남은 Minor가 해당합니다. 사용자를 기다리는 항목(미룬 결정, 필요한 사용자 조치)도 해당합니다. 사람이 읽거나 조치해야 하는 issue에는 `needs-user` 라벨을 붙입니다. 대상은 세 가지입니다. 첫째는 작업을 막는 버그입니다. 둘째는 필요한 사용자 조치입니다. 셋째는 지금은 작업을 막지 않고 날짜나 사건을 기다리는 결정입니다. harness가 찾은 항목이면 `follow-up`과 `needs-user`를 모두 붙입니다. 그래서 열린 task 목록에는 나오지 않습니다. task issue에도 사용자를 기다리는 동안 `needs-user`를 붙일 수 있습니다. 작업을 막는 결정은 issue로 남기지 않고 conductor가 바로 묻습니다. 사용자는 `gh issue list --label needs-user`로 확인합니다. 사용자가 답하거나 조치하면 conductor가 라벨을 뗍니다.

겹치지 않는 파일을 건드리는 작업은 폴더를 나눠 병렬로 돌립니다. 상태(`.harness/`)가 폴더마다 따로라 implementer 여럿이 동시에 돕니다. 자세한 규칙은 [docs/wiki/how-to/work-folders.md](docs/wiki/how-to/work-folders.md).

worker 한 번의 실행 상한은 `headless_max_minutes`(기본 60분, implementer 90분)입니다. 상한이 와도 실행을 죽이지 않고 exit 4로 돌려줍니다. 재시작·compaction 뒤에는 `harness wait <worker>`로 다시 붙습니다.

## 진행 보기

- worker 진행 표시(mod): 실행 중인 worker를 conductor 프롬프트 위 한 줄로 봅니다. 최근 실행은 `/workers` pane에서 봅니다(다음 절).
- `harness report <role>`: 끝난 실행의 리포트를 다시 봅니다. 원본 스트림은 `.harness/log/`에 있습니다.
- 데스크톱 알림: conductor가 사용자 입력을 기다리면 macOS 알림이 뜹니다(`osascript` 필요).
- `harness status`와 `.harness/progress.md`로 worker 상태와 최근 ask를 봅니다.

## 워커 진행 표시 (mod)

`mods/harness-workers`는 conductor 프롬프트 위에 worker 진행을 보여 주는 Claude Code mod입니다. `harness status --json --all`만 읽으므로 입력할 것이 없습니다.

- 실행 중인 worker가 있으면 프롬프트 위에 한 줄이 나옵니다. 예: `● 3 running · impl #341 4/9 · anl 1/4 · rev 1/4 · /workers`. 모든 작업 폴더가 대상이고, worker마다 역할, 폴더(`#<이슈 번호>`), 단계 진행도가 들어 있습니다. 실행 중인 worker가 없으면 최근 실행이 있어도 줄을 그리지 않습니다.
- 줄이 화면보다 길면 `/workers` 안내를 먼저 뺍니다. 그다음 뒤쪽 worker를 `+N`으로 접고, `● N running`만 남기고, 마지막으로 줄 끝을 `…`로 자릅니다.
- `/workers`를 입력하면 pane이 열리고 한 번 더 입력하면 닫힙니다. 목록에는 실행 중인 worker와 2시간 안에 끝난 최근 실행(최대 3개)이 번호와 함께 나옵니다. 숫자 키를 누르면 상세가 열립니다. 상세에는 지시와 단계 목록이 있고, 실행 중이면 현재 동작도 있습니다. 끝난 실행에는 끝 상태, 종료 코드, verify 결과, 마지막 단계 표시가 있습니다. `b`는 목록으로 돌아가고 `q`는 pane을 닫습니다.
- worker가 끝날 때마다 토스트가 뜹니다. 실패(rc가 0이 아님, dead, verify fail)일 때만 macOS 알림이 더 뜹니다.
- 설치(명령은 Claude Code 안에서 입력합니다). marketplace는 `./install.sh`를 실행한 **기본 체크아웃**에서 추가합니다. 작업 폴더(`harness lane`)에서 추가하면 안 됩니다. 폴더 marketplace는 그 폴더를 계속 읽는데, 작업 폴더는 `harness lane rm`이 지웁니다.
  ```
  /plugin marketplace add ~/workspace/my-claude-harness
  /plugin install harness-workers@my-claude-harness
  ```
- 제거: `/plugin uninstall harness-workers@my-claude-harness`, `/plugin marketplace remove my-claude-harness`. `install.sh`는 mod 설정을 건드리지 않습니다.
- Claude Code 2.1.332 이상이 필요합니다(이 버전의 API로 확인했습니다).
- mod가 꺼져 있으면 `harness status`가 역할별 상태 한 줄(현재 폴더만)을 출력합니다. 최근 실행과 단계는 `harness status --json --all --recent 3`으로 봅니다. 자세한 내용은 [`mods/harness-workers/README.md`](mods/harness-workers/README.md)에 있습니다.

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

- [AGENTS.md](AGENTS.md): 두 가지를 담습니다.
  - 모든 agent가 따르는 프로젝트 규칙(언어, 브랜치, 테스트, wiki 규칙)
  - Claude Code 전용 메모(역할, gate, 완료 판정)

  `CLAUDE.md`, `.claude/CLAUDE.md`, `CLAUDE.local.md`를 만들면 Claude Code가 `AGENTS.md`를 읽지 않으므로 만들지 않습니다(`tests/install.test.sh`가 검사합니다, [wiki](docs/wiki/troubleshooting/agents-md-ignored-when-claude-md-exists.md)).
- [claude/agents/conductor.md](claude/agents/conductor.md): conductor의 동작 지침.
- [docs/wiki/index.md](docs/wiki/index.md): 함정(troubleshooting), 절차(how-to), 결정(decisions). 리포트의 Notes는 `docs/wiki/index.md`가 있는 저장소에서만 `wiki inbox` issue의 댓글이 됩니다. 없으면 Notes는 리포트에 그대로 남습니다. 댓글이 된 Notes는 검토를 거친 PR로 wiki 페이지가 됩니다.
- `docs/research/`: 실험과 조사 기록.

## 테스트

```bash
./install.sh --test    # tests/*.test.sh를 병렬로 돌립니다(약 70초)
bash tests/<x>.test.sh # 스위트 하나만
```

가짜 `tests/fake-claude`를 쓰므로 Claude 없이 돕니다.
