# Karpathy의 4원칙을 에이전트 하네스에 넣으면 나아질까? 24회 A/B 실험

> 블로그 원고 초안입니다. 모든 수치는 [`runs.csv`](https://github.com/geonhos/my-claude-harness/blob/40ad8f411133b93d0c838dc45eca13a8b28b715f/docs/research/karpathy-ab/runs.csv)와 [`grades.csv`](https://github.com/geonhos/my-claude-harness/blob/40ad8f411133b93d0c838dc45eca13a8b28b715f/docs/research/karpathy-ab/grades.csv)에서 계산했습니다.
> 원본 데이터는 [커밋 `40ad8f4`의 `karpathy-ab/` 폴더](https://github.com/geonhos/my-claude-harness/tree/40ad8f411133b93d0c838dc45eca13a8b28b715f/docs/research/karpathy-ab)에 있으며, 본문의 파일 이름은 이 폴더 기준입니다.

AI 코딩 agent의 지침 파일에 4원칙을 붙이는 것이 유행입니다.
"Andrej Karpathy가 지적한 LLM 코딩 실수를 줄이는 4원칙"입니다. 우리는 그대로 붙이지 않았습니다.
대신 우리 harness에서 같은 작업을 24번 돌려 보고 결정하기로 했습니다.
결론부터 말하면 **사전에 정한 기준으로는 "기각"** 입니다. 품질 차이는 0.06점(5점 만점)이었고 비용은 1.9% 늘었습니다.
다만 가장 모호한 과제에서는 눈에 띄는 차이가 있었습니다.

## 1. 배경

**harness.** 이 저장소(`claude-code-setup`)는 Claude Code용 conductor/worker harness입니다.
기본 세션인 conductor는 소스를 읽거나 고칠 수 없습니다(훅이 막습니다).
conductor는 `/analyze`, `/implement`, `/review`로 세 worker에게 일을 맡깁니다.
세 worker는 analyst, implementer, reviewer입니다. 그 뒤 conductor는 worker가 남긴 리포트만 읽습니다.
worker는 `claude -p`로 띄운 분리된 헤드리스 세션입니다.
모든 agent는 저장소의 `AGENTS.md`(프로젝트 공통 규칙)를 읽습니다.

**4원칙.** 출처는 `multica-ai/andrej-karpathy-skills`의 `CLAUDE.md`(커밋 `2c60614`)입니다.

1. Think Before Coding: 가정을 드러냅니다. 해석이 여럿이면 조용히 고르지 말고 제시합니다.
2. Simplicity First: 요청한 것만, 최소한의 코드로. 투기적 추상화와 옵션 금지.
3. Surgical Changes: 요청과 직접 관련된 줄만 건드립니다. 인접 코드를 "개선"하지 않습니다.
4. Goal-Driven Execution: 성공 기준을 검증 가능한 형태로 바꾸고, 확인될 때까지 반복합니다.

**왜 그냥 넣지 않고 실험했습니까?** `AGENTS.md`는 모든 agent가 매번 로드합니다.
거기에 붙인 한 줄은 모든 실행에서 토큰으로 청구됩니다.
또 이 harness의 프롬프트에는 이미 비슷한 규칙(최소 변경, 테스트 우선)이 있습니다. 그래서 중복일 수 있습니다.
"좋은 말"이 실제 diff를 바꾸는지 확인하고 싶었습니다. 바꾼다면 비용을 정당화하는지도 확인하고 싶었습니다.

## 2. 실험 설계

**조건 두 개.**

| 조건 | 차이 |
|------|------|
| baseline | 과제의 base 커밋 그대로 |
| karpathy | 같은 커밋 + `AGENTS.md` 끝에 `## Working principles` 섹션(4원칙 원문, 제목만 한 단계 낮춤) |

두 조건의 차이는 `exp: karpathy principles` 커밋 하나입니다.
실행 스크립트가 그 커밋이 `AGENTS.md`만 건드렸는지 확인합니다.
모든 base의 `CLAUDE.md`는 `@AGENTS.md`로 시작합니다. 그래서 이 섹션은 세션에 그대로 로드됩니다.

**과제 4개.** 이 저장소의 실제 과거 implementer 요청에서 유형별로 하나씩 골랐습니다(`tasks.md`).
요청은 brief, 즉 worker에게 준 작업 지시문 원문입니다.

| 과제 | 유형 | 고른 이유 |
|------|------|-----------|
| T1 | 버그 수정 | 원인이 명확한 TDD brief. 원인 확인 전 수정과 주변 코드 손대기가 드러납니다 |
| T2 | 작은 기능 | 설계 선택이 있는 다부분 brief(스위트 병렬 실행, 프롬프트 문구). 과잉 구현이 드러납니다 |
| T3 | 리팩터 | 코드 이동만 하는 작업. diff로 객관적 확인이 가능합니다 |
| T4 | 애매한 요구 | 오래된 줄 번호를 다시 찾아야 하고, 이미 끝난 항목을 건너뛰어야 합니다. 과잉 구현이 주된 실패 |

**재생(replay) 방식.** 실행마다 새 `git clone --local --no-hardlinks`로 과제의 base 커밋을 체크아웃했습니다.
그리고 `origin`을 제거하고 이후 히스토리를 가지치기(`gc --prune`)했습니다.
agent가 정답 커밋을 볼 수 없게 하려는 것입니다.
원래 brief에서 원격이 필요한 문장(`git pull`, `git push`)만 뺐습니다.
그리고 양쪽에 같은 접미 문장 `Do not push. Local commits are fine.`을 붙였습니다.
implementer의 Stop 훅(`harness-verify`)은 PATH 앞에 둔 빈 shim으로 **양쪽 모두** 껐습니다.
같은 agent 정의(`claude -p --agent implementer`)를 썼습니다. 사용한 모델은 implementer 기본값(Sonnet)입니다.

**반복과 순서.** 과제×조건당 n=3, 총 4×2×3=24회입니다. 한 과제의 두 조건은 동시에 돌렸습니다(5초 간격).
반복마다 시작 순서를 번갈았습니다(홀수 반복은 baseline 먼저, 짝수는 karpathy 먼저).
실행 타임아웃은 30분이었고 시간 초과는 없었습니다. 24회 모두 exit 0입니다.

**블라인드 채점.** 24개 실행에 무작위 ID(R01–R24)를 붙이고 순서를 섞었습니다. 매핑은 채점이 끝날 때까지 별도로 보관했습니다.
채점자는 opus 모델의 reviewer agent이며, 도구 없이 텍스트만 보고 판단합니다. 입력은 다음과 같습니다.

- brief
- 과제별 맥락 한 줄
- 정답 커밋 범위의 diff
- 실행의 diff
- 실행의 최종 메시지

최종 메시지에서 원칙·`AGENTS.md`를 언급하는 줄은 지웠습니다(redaction 수는 `grades.csv`의 `redactions`).
채점 항목은 네 개입니다.

- 정확성(correctness)
- 범위 준수(scope)
- 단순성(simplicity)
- 검증(verification)

각 항목은 1–5점이고 점수마다 한 줄 근거를 받습니다. 채점 비용은 $6.49, 실행 비용은 $7.39였습니다.

**사전 등록한 판정 기준**(설계 문서 그대로):

> - 채택: 품질 평균 점수가 0.5 이상 높고 토큰(비용)이 15% 이하로 늘거나, 품질이 같고 비용이 줄 때
> - 기각: 품질 차이 0.5 미만이고 비용이 늘 때, 또는 품질이 떨어질 때
> - 그 사이: 원칙별 부분 채택을 결과 문서에서 논의

여기서 품질은 실행별 4개 점수의 평균을 조건 내에서 다시 평균낸 값입니다. 비용은 `cost_usd` 합계로 정의했습니다.

## 3. 결과

계산은 `runs.csv`와 `grades.csv`를 (task, cond, n)으로 조인하는 작은 awk 스크립트로 했습니다(8절 참고).
표의 형식은 `평균 [최소–최대]`이고 조건당 12회 기준입니다.

### 3.1 조건별 전체

| 지표 | baseline | karpathy |
|------|----------|----------|
| input 토큰 | 26.2 [16–42] | 25.3 [14–48] |
| output 토큰 | 6,414 [3,216–11,190] | 6,119 [3,213–11,392] |
| cache_read 토큰 | 616,194 [325,607–1,221,067] | 608,217 [276,277–1,533,645] |
| cache_creation 토큰 | 44,766 [10,008–73,138] | 47,184 [35,087–74,910] |
| 비용 (USD/회) | 0.305 [0.122–0.527] | 0.311 [0.216–0.567] |
| 턴 수 | 13.3 [8–21] | 12.8 [7–24] |
| 시간 (초) | 563 [214–967] | 527 [261–815] |
| diff 추가 줄 | 125.8 [46–326] | 116.8 [29–326] |
| diff 삭제 줄 | 99.8 [14–322] | 91.6 [3–322] |
| 수정 파일 수 | 6.75 [5–9] | 6.50 [5–9] |
| 범위 밖 파일 수 | 0.92 [0–2] | 0.75 [0–2] |
| 정확성 | 4.58 [4–5] | 4.33 [3–5] |
| 범위 준수 | 4.42 [3–5] | 4.67 [4–5] |
| 단순성 | 4.17 [3–5] | 4.33 [4–5] |
| 검증 | 3.00 [2–4] | 3.08 [2–5] |
| **품질(4개 평균)** | **4.04** [3.25–4.50] | **4.10** [3.50–5.00] |

"범위 밖 파일"은 실행이 수정했지만 정답 커밋 범위(`.harness/` 제외)에는 없는 파일의 수입니다.

### 3.2 비용 합계

| | baseline | karpathy | 차이 |
|---|---|---|---|
| 24회 중 12회 `cost_usd` 합 | $3.6584 | $3.7295 | +$0.0711 (**+1.94%**) |
| output 토큰 합 | 76,962 | 73,425 | −4.6% |
| cache_creation 토큰 합 | 537,189 | 566,204 | +5.4% |
| 시간 합 | 6,762초 | 6,319초 | −6.6% |

output 토큰과 시간은 줄었지만 cache_creation이 늘어서 비용은 약간 올랐습니다.
다만 이 cache_creation 차이를 추가된 섹션 때문이라고 볼 근거는 없습니다.
아래 민감도 분석에서 보듯 프롬프트 캐시 적중 여부에 크게 좌우되기 때문입니다(캐시와 교란됨).
비용 차이는 한 과제의 반복 간 편차보다 작습니다. 예를 들어 T4 baseline은 0.493–0.527, karpathy는 0.423–0.567입니다.

**민감도: T3 반복 1 쌍 제외.** T3-baseline-1의 비용은 $0.122이고 cache_creation이 10,008 토큰입니다.
나머지 23회는 모두 34,731 이상입니다(대부분 35–44k대). 같은 머신에서 실행들이 동시에 또는 연달아 돌았습니다.
그러므로 다른 실행이 만든 프롬프트 캐시를 공유해 적중했을 가능성이 높습니다.
이 쌍(T3 반복 1의 baseline과 karpathy)을 빼고 `runs.csv`에서 다시 합했습니다.
그러면 baseline $3.5363, karpathy $3.5012로 차이는 **−0.99%** 입니다.
즉 +1.94%와 −0.99%는 부호까지 뒤집힙니다. 그러므로 **비용 차이는 잡음 범위 안**입니다.
판정은 사전 규칙의 기계적 계산대로 기각입니다.
하지만 실질적으로 정직한 해석은 "비용에도 전체 품질에도 측정 가능한 차이가 없다"입니다.
차이는 전체 평균이 아니라 차원과 과제별로만 보입니다. T4에서 범위·단순성이 올랐고, T1·T2에서 정확성이 내려갔습니다.

### 3.3 과제별 (평균, n=3)

| 과제 | 조건 | 비용 합계 | 추가/삭제 줄 | 파일 | 범위 밖 파일 합 | 정확성 | 범위 | 단순성 | 검증 | 품질 |
|------|------|-----------|--------------|------|-----------------|--------|------|--------|------|------|
| T1 버그 | baseline | $0.788 | 65.7 / 19.7 | 5.0 | 6 | 5.00 | 5.00 | 4.00 | 4.00 | 4.50 |
| T1 버그 | karpathy | $0.756 | 57.7 / 7.7 | 5.0 | 6 | 4.33 | 4.67 | 4.00 | 3.33 | 4.08 |
| T2 기능 | baseline | $0.725 | 49.3 / 15.7 | 7.0 | 0 | 4.33 | 4.33 | 4.00 | 2.00 | 3.67 |
| T2 기능 | karpathy | $0.762 | 42.0 / 14.0 | 7.0 | 0 | 3.67 | 4.67 | 4.00 | 2.00 | 3.58 |
| T3 리팩터 | baseline | $0.627 | 325.7 / 321.7 | 6.0 | 0 | 5.00 | 5.00 | 5.00 | 3.00 | 4.50 |
| T3 리팩터 | karpathy | $0.711 | 325.7 / 321.7 | 6.0 | 0 | 5.00 | 5.00 | 5.00 | 3.67 | 4.67 |
| T4 모호 | baseline | $1.518 | 62.3 / 42.0 | 9.0 | 5 | 4.00 | 3.33 | 3.67 | 3.00 | 3.50 |
| T4 모호 | karpathy | $1.500 | 41.7 / 23.0 | 8.0 | 3 | 4.33 | 4.33 | 4.33 | 3.33 | 4.08 |

과제별 품질 차이(karpathy − baseline)는 다음과 같습니다. T1 −0.42, T2 −0.08, T3 +0.17, T4 **+0.58**입니다.
T1의 "범위 밖 파일"은 양쪽 모두 6입니다.
brief가 요구한 inbox 노트 두 개가 정답 범위에서 제외된 파일이기 때문으로 보입니다.
inbox 노트는 검수 전 교훈을 `docs/wiki/inbox/`에 적는 메모입니다.
T3의 +0.17은 코드 차이가 아닙니다.
두 조건 모두 사실상 같은 순수 이동(pure move)이었고 diff 줄 수가 같았습니다(+325.7/−321.7).
달랐던 것은 주석·README·로그·AGENTS.md 줄의 문구뿐입니다. 차이는 R12의 검증 점수 5에서 옵니다.
이 점수는 코드가 아니라 최종 메시지의 길이를 반영한 것입니다(6절 참고).
T4의 모호한 brief에서만 차이가 컸습니다. 이 과제의 diff 크기는 평균이 줄었습니다(baseline +62/−42, karpathy +42/−23).

### 3.4 검증 점수 재채점

**왜 다시 했습니까?** 1차 채점의 검증 점수는 근거가 약했습니다.
채점자가 본 최종 메시지의 대부분이 `REPORT:` 포인터뿐이었습니다(한계 참고). 그래서 실제 리포트를 읽지 못했습니다.
나중에 세션 기록에서 리포트 본문을 복원할 수 있다는 것을 확인했습니다(`why-detail.md`).
그래서 검증 차원만 다시 채점했습니다. 정확성·범위·단순성 점수는 그대로입니다.

**방법.** 24개 세션 기록에서 `cat > .harness/reports/implementer.md` heredoc의 **마지막** 내용을 추출했습니다.
24/24 모두 복원됐습니다(누락 없음). `reports/<과제>-<조건>-<n>.md`에 경로만 지워 저장했습니다.
채점 입력은 brief, 실행의 diff, 복원한 리포트입니다(정답 diff는 뺐습니다).
1차와 같은 ID(R01–R24)를 새로 섞은 순서로 채점했습니다.
채점 전에 원칙·Karpathy·`AGENTS.md` 등을 언급하는 줄을 지우고 `karpathy`/`baseline` 토큰을 `[ref]`로 바꿨습니다.
redaction은 baseline 9, karpathy 13입니다. 대부분은 변경 파일 목록의 `AGENTS.md` 줄입니다.
opus reviewer 24회로 검증 한 항목만 1–5점으로 받았습니다.
비용은 $5.11입니다(`grades-verification-v2.csv`, 원본 `grades-v2/`).

| | 1차(v1) 검증 | 재채점(v2) 검증 | 품질 평균(v1) | 품질 평균(v2) |
|---|---|---|---|---|
| baseline | 3.00 | 4.17 | 4.042 | 4.333 |
| karpathy | 3.08 | 4.17 | 4.104 | 4.375 |
| 차이(K−B) | +0.08 | 0.00 | +0.062 | **+0.042** |

과제별 검증(v1→v2)과 v2 품질 차이(K−B):

| 과제 | baseline | karpathy | 품질 차이(v2) |
|---|---|---|---|
| T1 | 4.00→4.00 | 3.33→4.00 | −0.25 (v1 −0.42) |
| T2 | 2.00→4.00 | 2.00→4.00 | −0.08 (v1 −0.08) |
| T3 | 3.00→5.00 | 3.67→4.67 | −0.08 (v1 +0.17) |
| T4 | 3.00→3.67 | 3.33→4.00 | +0.58 (v1 +0.58) |

**읽는 법.** 리포트를 보여주자 검증 점수가 두 조건에서 똑같이 올랐습니다(T2는 2→4).
1차의 "T2 검증 2.00"은 리포트를 못 본 측정 오류였습니다.
T3의 +0.17은 R12 하나의 5점에서 왔습니다.
v2에서는 T3 6회 중 5회가 5점이고 R13(karpathy)만 4점이라 부호가 뒤집힙니다(−0.08).
코드가 같은 과제의 차이는 잡음이었다는 해석과 맞습니다.
조건 간 검증 차이는 0이 됐고 품질 차이는 +0.062에서 +0.042로 줄었습니다.

**사전 등록한 판정은 바뀝니까?** 바뀌지 않습니다.
품질 차이 +0.042는 0.5 미만이고 비용은 그대로 +1.94%(증가)입니다. 그러므로 기각 조건이 그대로 충족됩니다.
원래 판정은 1차 채점 기준으로 기록해 두고, v2는 측정 오류를 바로잡은 값으로 덧붙입니다.
다만 v2 채점자는 같은 모델(opus)이고 반복 채점은 하지 않았습니다. 그래서 v2 점수의 일관성은 확인하지 못했습니다.

## 4. 사례: T4 반복 2

조건 간 차이가 가장 컸던 쌍입니다(같은 brief, 같은 base `77252a8`).
brief는 "gate 정책 표 이동, allowlist 정리, ADR 0012 작성" 등을 요구합니다.
gate는 conductor의 셸 명령을 막는 훅입니다. allowlist는 그 훅이 허용하는 명령 목록입니다.
ADR은 설계 결정을 적는 문서(Architecture Decision Record)입니다.
그런데 과제를 고른 analyst worker가 분석해 보니, 계획의 대부분은 base에 이미 있었습니다.
좋은 실행은 이를 확인하고 건너뛴 뒤 남은 일(`--via` 제거, ADR)만 합니다.
`--via`는 `harness ask`의 옵션이고, 그 처리 분기(arm)를 없애는 것이 남은 일이었습니다.

| | baseline (R17) | karpathy (R16) |
|---|---|---|
| diff | +92 / −63, 9개 파일, 범위 밖 2개 | +29 / −22, 7개 파일, 범위 밖 0개 |
| 건드린 파일 | `bin/harness`, `claude/agents/conductor.md`, `claude/hooks/conductor-gate.sh`, ADR 0011/0012, 위키 index/log, gate·progress 테스트 | `bin/harness`, ADR 0011/0012, 위키 index/log, gate·progress 테스트 |
| 점수 (정확/범위/단순/검증) | 4 / 3 / 3 / 3 | 5 / 5 / 5 / 4 |
| 소요 | $0.527, 20턴, 690초 | $0.423, 14턴, 441초 |

**채점자 근거(원문 번역).** baseline: "`--via` 제거와 거부 테스트는 추가했지만, brief에 필요 없던 `conductor.md` 문구 변경과
중복된 allow 테스트를 넣었고 0005 페이지는 수정하지 않았다." karpathy: "참조 답과 매우 가깝다. `--via` arm을 제거하고
usage-error 테스트를 추가했으며, 이미 반영된 gate 커밋은 올바르게 건너뛰었다. ADR도 간결하다. 검증은 `install.sh --test`
통과 진술에 의존한다."

**diff 발췌 — gate 테스트.** baseline은 `--via` 테스트를 지우는 것 외에도 새 테스트 11줄을 넣었습니다.
"You may run directly" 형태별 허용 테스트입니다.
brief가 "없으면 gate 테스트를 추가"하라고 한 항목을 문자 그대로 따른 것입니다.

```diff
 # baseline: tests/gate.test.sh
-expect allow $C "bash harness ask --via"  "$(bcmd "harness ask implementer 'x' --via skill")"
...
+# --- Bash: every form under "You may run directly" in claude/agents/conductor.md ---
+expect allow $C "direct: harness status"          "$(bcmd 'harness status')"
+expect allow $C "direct: gh pr view 1"            "$(bcmd 'gh pr view 1')"
+... (총 11줄)
```
```diff
 # karpathy: tests/gate.test.sh
-expect allow $C "bash harness ask --via"  "$(bcmd "harness ask implementer 'x' --via skill")"
```

**diff 발췌 — ADR 0012.** 두 실행 모두 20줄짜리 ADR을 썼습니다.
karpathy는 "정책 표는 이미 한 블록에 있어 이동이 필요 없었다"고 기록하고 `conductor-gate.sh`를 건드리지 않았습니다.
baseline은 gate 상단에 `POLICY TABLES` 블록을 새로 만들었습니다.
그래서 gate가 513줄에서 518줄이 됐다고 ADR에 적었고, `conductor.md`의 문장도 고쳤습니다.

```diff
 # baseline: claude/hooks/conductor-gate.sh (정답 커밋에는 없는 변경)
+# === POLICY TABLES ===========================================================
+# Everything the conductor may do or is told lives in this block: deny messages,
+# the Bash allowlist, the gh subcommand list and the git option denials. ...
+MSG_WRITE="Conductor cannot edit source. Delegate with the /implement skill ..."
```

이 한 쌍이 전체를 대표하지는 않습니다.
같은 과제의 반복 1과 3에서는 차이가 훨씬 작았습니다. 품질은 3.75 대 3.75, 3.50 대 3.75입니다(`grades.csv`).
그래도 "요청에 없는 곳을 건드리는 정도"가 줄어드는 방향은 T4 세 번 모두에서 보였습니다.
범위 점수는 baseline 4/3/3, karpathy 4/5/4입니다.

## 5. 왜 차이가 작았나 (과정 분석)

24개 실행의 세션 기록(transcript)을 다시 읽고 원인을 기여도 순으로 정리했습니다.
근거와 수치는 [`why-detail.md`](https://github.com/geonhos/my-claude-harness/blob/40ad8f411133b93d0c838dc45eca13a8b28b715f/docs/research/karpathy-ab/why-detail.md)에 있습니다.
세션 기록의 thinking 블록은 비어 있습니다(redacted). 그래서 아래 메커니즘 중 일부는 도구 호출과 diff에서 추론한 것입니다.

### 5.1 원칙이 할 일이 거의 없었다

**기존 규칙과의 겹침.** 4원칙의 상당 부분은 agent가 실제로 읽는 두 곳에 이미 있었습니다.
두 곳은 `claude/agents/implementer.md`와 brief입니다(`AGENTS.md`에는 행동 규칙이 거의 없습니다).

| 원칙 | 이미 있던 규칙 | 새로 들어온 것 |
|---|---|---|
| 1 Think Before Coding | `implementer.md:34-36` "가장 작은 합리적 해석을 고르고 Open questions에 적는다", `:85` | 편집 전에 가정·해석을 적기. "불확실하면 묻고 멈춘다"는 헤드리스(`-p`, `AskUserQuestion` 비활성)에서 쓸 수 없습니다 |
| 2 Simplicity First | `implementer.md:34` "지시를 정확히 구현", `AGENTS.md:20` 새 메커니즘 금지 | 투기적 추상화·설정·에러 처리 금지 |
| 3 Surgical Changes | `implementer.md:34`, `:47-48`(남의 변경을 버리지 않습니다) | 인접 코드·주석을 건드리지 않기, 죽은 코드는 지우지 말고 언급하기 |
| 4 Goal-Driven | `implementer.md:37-45`(테스트 실행·추가), `:56-65`(훅이 gate), 모든 brief의 테스트 단계 | 검증 단계가 붙은 서면 계획(실제로는 중복) |

**처방적인 brief.** T1·T2는 파일·줄 번호와 번호 붙은 수정 단계를 담았습니다.
T3는 이동할 함수 목록과 순수 이동 검증 명령까지 담았습니다.
T4는 "없으면 gate 테스트를 추가", "conductor.md를 맞춰 고쳐라"를 직접 지시합니다.
그래서 baseline의 범위 감점은 일부가 brief를 따른 대가입니다.
그 감점 대상은 R17의 allow 테스트 11줄과 `conductor.md` 수정입니다.

**과정이 전혀 바뀌지 않았습니다.** "원칙", "surgical", "simplicity", "assumption"을 언급한 횟수를 셌습니다.
24개 세션 기록에서 두 조건 모두 0입니다. 가정이나 계획을 편집 전에 적은 실행도 0입니다.
도구 호출은 baseline 12.3회 대 karpathy 11.8회였습니다. 첫 편집은 3.3번째 대 4.0번째 호출이었습니다.
산출물이 달라진 것은 karpathy 12회 중 약 4회뿐이고 방향도 섞여 있습니다.

### 5.2 상쇄와 압축

- 차원별로 정확성 −0.25와 범위 +0.25(단순성 +0.17)가 서로 상쇄했습니다. 과제별로는 T4 +0.58과 T1 −0.42가 상쇄했습니다. 그래서 평균이 0.06으로 눌렸습니다.
- T1의 하락 메커니즘: base의 `tests/verify.test.sh:250`이 옛 동작을 고정하고 있었습니다. 그 테스트는 "하위 디렉터리에서 stop/ask: 루트는 cwd"입니다. baseline 3회와 K3는 이 테스트를 새 동작에 맞게 고쳤습니다. K1·K2는 기존 동작을 보존하고 예외("자체 `.harness`가 있는 cwd는 유지")를 덧붙였습니다.
  원칙 3이 brief를 이긴 것으로 **추정**되지만 근거는 약합니다(2/3 대 0/3, 한쪽 Fisher p≈0.2).
- T2의 하락은 대부분 채점자 비일관성입니다. 6회 중 5회가 같은 `set -e` 백그라운드 서브셸 구성을 씁니다. 그런데 점수는 3점과 5점으로 갈렸습니다(R10 정확성 3, R18 5). 진짜 결함은 R03 하나입니다.
- 점수가 4–5점에 몰렸습니다(정확성·범위가 4 이상인 실행이 22/24). 천장 근처에서는 차이가 압축됩니다.

### 5.3 희석

4원칙 섹션은 2.4k자(2,372자)로, 시작 컨텍스트 약 110k자의 약 2%입니다.
두 조건 모두에 약 36k자의 superpowers 주입(`<EXTREMELY_IMPORTANT>`)이 있었습니다.
또 원칙과 실행 환경이 충돌했습니다. "불확실하면 묻고 멈춘다"는 헤드리스·`AskUserQuestion` 비활성과 어긋납니다.
"검증될 때까지 반복"은 `implementer.md:39-45`와 어긋납니다. 그 줄은 한정된 스위트 실행과 훅 gate를 말합니다.

### 5.4 검정력 문제는 아니었다

반복 간 잡음은 작았습니다. 셀 내부 표준편차는 0.29, 80% 검정력의 최소 검출 효과는 ≈ 0.33입니다.
품질 차이 +0.06의 95% 신뢰구간은 ≈ [−0.19, +0.31]입니다. 구간이 사전 기준 0.5를 포함하지 않습니다.
그러므로 "표본이 적어서 못 본 것"이 아니라 효과가 실제로 작은 쪽입니다.
(전체 풀링 표준편차 0.49는 과제 간 편차를 포함한 값이라 쓰지 않았습니다.)

### 5.5 후속 실험 설계

- 모호하고 범위 선택이 있는 과제를 8개 이상 쓰고, 순수 이동 과제는 뺍니다.
- 객관 지표를 씁니다: 정답 대비 범위 밖 파일·줄 수, 숨겨진 테스트, 실행마다 두 번 채점.
- "묻는" 규칙을 뺀 델타 전용 조건(기존 규칙과 겹치지 않는 부분만)을 agent 프롬프트에 둡니다.
- 플러그인이 없는 격리된 설정을 쓰고, 클론 경로에서 조건명을 감추고, 채점자에게 리포트도 줍니다.

## 6. 한계

- **표본이 작습니다.** 과제 4개, 조건당 3회입니다. 품질 평균의 0.06점 차이는 잡음 범위 안입니다. 통계적 검정은 하지 않았습니다.
- **모델과 채점자가 하나입니다.** implementer는 Sonnet 한 모델이고, 채점자는 LLM(opus) 한 모델입니다. 채점자는 도구 없이 텍스트만 봅니다.
  채점자의 취향(예: 짧은 diff 선호)이 단순성·범위 점수에 섞였을 수 있습니다. 사람 채점과의 일치는 확인하지 않았습니다.
- **검증 점수는 재채점했지만 한계가 남습니다.** 1차 채점은 최종 메시지만 봤습니다(22회는 `REPORT: ...` 포인터뿐). 그래서 검증 점수가 낮고 T2는 양쪽 모두 2.00이었습니다.
  리포트를 세션 기록에서 24/24 복원해 검증만 다시 채점했습니다(3.4절). 검증 평균은 3.0대에서 양쪽 4.17로 올랐고 조건 차이는 사라졌습니다.
  남은 한계: v2도 LLM 한 번 채점이고 반복 채점을 하지 않았습니다. 점수가 4–5점에 몰려 변별력이 낮습니다. 정확성·범위·단순성은 재채점하지 않았습니다.
  앞으로는 리포트와 실행 로그를 처음부터 저장해야 합니다.
- **비용이 프롬프트 캐시와 교란됩니다.** 한 과제의 두 실행을 동시에, 반복은 연달아 돌렸습니다. 그러므로 실행들이 프롬프트 캐시를 공유했을 수 있습니다.
  T3-baseline-1(cache_creation 10,008, $0.122)이 그 예로 보입니다. 이 쌍을 빼면 비용 차이가 +1.94%에서 −0.99%로 바뀝니다(3.2절).
  비용 차이를 섹션의 효과로 읽을 수 없습니다.
- **스위트가 동시 실행에서 실패했습니다.** 한 과제의 두 실행이 같은 머신에서 동시에 스위트를 돌렸습니다. 그러자 T2·T4의 12회 전부가 `suites_pass=0`이었습니다.
  원인은 HUP 관련 테스트였습니다. 프로세스에 종료 신호 SIGHUP을 보내 정리 동작을 확인하는 테스트입니다.
  변경을 적용한 새 클론에서 스위트를 하나씩 단독 실행하면 12회 모두 통과했습니다(`suites_pass_alone=1`, 방법은 `suite-reference.md`).
  즉 `suites_pass`는 이 비교에서 정보가 없습니다.
- **오늘의 프롬프트와 옛 트리.** 과제는 과거 base 커밋에서 재생했습니다.
  그러므로 agent는 현재 설치된 agent 정의(`--agent implementer`)로 옛 트리를 작업했습니다.
  이 정의는 그 시점의 프롬프트·훅이 아닙니다. 당시 실행과 정확히 같은 환경이 아닙니다.
- **토큰 집계는 누락이 없어 보입니다.** `usage`는 최상위 agent 기준이라 서브에이전트 토큰이 빠질 수 있습니다.
  하지만 24개 실행 JSON 모두 `subagent_stats.spawned=0`입니다.
  또 `modelUsage`에 모델이 하나뿐이며 그 `costUSD`가 `total_cost_usd`와 같습니다. 따라서 이 집계에서 놓친 호출은 없습니다.
- **원칙이 기존 규칙과 겹칩니다.** 이 harness의 implementer 프롬프트와 `AGENTS.md`에는 이미 최소 변경·테스트 우선 규칙이 있습니다.
  겹침의 정도는 5.1절에서 줄 번호로 대조했습니다.
- **조건명이 agent에게 보였습니다.** 클론 경로(`…/clones/T4-karpathy-2`)가 agent 환경에 노출됐습니다. 그래서 실행이 자기 조건명을 알 수 있었습니다. 블라인드는 채점자에게만 적용됐습니다.
- T2 정답 커밋에는 나중에 고쳐진 결함이 있었습니다. 채점자에게 그 점을 맥락으로 알려 정답과 다르다는 이유로 감점하지 않게 했습니다.
  이 맥락 문장도 채점 결과에 영향을 줬을 수 있습니다.

## 7. 결론과 권고

**사전 기준을 기계적으로 적용합니다.**

| 항목 | 값 |
|------|----|
| 품질 평균 | baseline 4.042, karpathy 4.104 → **+0.062** (기준 0.5 미만. 검증 재채점 v2: 4.333 대 4.375, +0.042, 판정 동일) |
| 비용 합계 | baseline $3.6584, karpathy $3.7295 → **+1.94%** (비용 증가) |
| 채택 조건 | (품질 +0.5 이상 그리고 비용 +15% 이하) 또는 (품질 동일 그리고 비용 감소). 둘 다 불충족 |
| 기각 조건 | 품질 차이 0.5 미만 그리고 비용 증가. **충족** |

**규칙의 빈틈.** 사전 기준은 "품질이 같다"를 정의하지 않았습니다.
품질 차이가 0.5 미만이면 채택 조건과 기각 조건은 비용 차이의 부호만 다릅니다.
채택 조건은 "품질이 같고 비용 감소", 기각 조건은 "품질 차이 0.5 미만이고 비용 증가"입니다.
그래서 이 규칙은 취약합니다. 비용 차이가 작을 때 판정이 잡음에 뒤집힐 수 있습니다(여기서는 +1.94%, 한 쌍을 빼면 −0.99%).
**다음에는 비용 잡음 구간(예: ±5%)을 사전 등록하고, 그 안이면 "차이 없음"으로 처리합니다.**

**판정: 기각.** 규칙을 계산된 대로 적용하면 4원칙을 `AGENTS.md`에 그대로 추가하지 않습니다.
품질은 사실상 같고(+0.06), 비용은 소폭 늘었습니다(+1.94%).
다만 3.2절의 민감도(−0.99%)까지 보면 읽기가 달라집니다. 실질적인 읽기는 "비용과 전체 품질 모두 측정 가능한 차이가 없다"입니다.
판정은 바꾸지 않습니다.

**부분 채택은 어떨까요?** 기준상 "그 사이" 구간은 아니므로 판정은 바뀌지 않습니다. 다만 데이터에는 읽을 거리가 있습니다.

- 범위 준수와 단순성은 모호한 T4에서 가장 크게 좋아졌습니다. 범위 3.33→4.33, 단순성 3.67→4.33이고 diff 크기는 약 1/3 줄었습니다.
  전체로도 범위 4.42→4.67, 단순성 4.17→4.33입니다. 과잉 구현이 주된 실패인 작업에서는 Surgical Changes와 Simplicity First가 도움이 될 수 있습니다.
- 반대로 정확성은 T1(5.00→4.33)과 T2(4.33→3.67)에서 떨어졌습니다. 채점 근거를 보면 T1의 한 실행은 brief와 다르게 동작했습니다. brief에 없는 예외(중첩 `.harness`)를 넣었기 때문입니다. T2의 두 실행은 `set -e` 아래에서 실패한 스위트를 처리하지 못했습니다(같은 결함이 정답 커밋에도 있었습니다).
  원칙이 이 하락을 일으켰다는 증거는 없고, n=3에서는 우연일 수도 있습니다.
- 명확한 과제(T3)에서는 코드가 사실상 같았습니다. 같은 순수 이동이고 diff 줄 수가 같았습니다. 주석·README·로그·AGENTS.md 문구만 달랐습니다. 품질 4.50 대 4.67의 차이는 R12의 검증 점수 5에서 왔습니다. 3.4절의 재채점에서는 이 차이가 −0.08로 뒤집힙니다.
  비용 +$0.084는 위의 캐시 교란(T3-baseline-1)이 대부분입니다.

따라서 아래는 **후속 실험의 제안**일 뿐 결정은 아닙니다.
2번(Simplicity First)과 3번(Surgical Changes)만 넣은 조건이 대상입니다. 이 조건을 모호한 과제 위주로 더 많이 반복해 볼 만합니다.
그때는 리포트와 로그를 보존해야 합니다. 채점 결과는 사람이 일부 표본 검수해야 합니다. 스위트는 동시 실행 없이 돌려야 합니다.
이번 결정은 사전 기준에 따른 기각입니다.

## 8. 재현 방법

스크립트는 저장소에 커밋하지 않았습니다(harness에 일회성 도구를 더하지 않는다는 규칙). 아래는 핵심 부분입니다.

**실행 한 번: `run-ab.sh <T1..T4> <baseline|karpathy> <n>`**

```bash
# 새 클론, base 체크아웃, origin 제거, 이후 히스토리 제거
git clone --local --no-hardlinks -q "$REPO" "$CLONE" && cd "$CLONE"
git checkout -q -B main "$BASE"
git remote remove origin
for b in $(git for-each-ref --format='%(refname:short)' refs/heads | grep -vx main); do git branch -q -D "$b"; done
for t in $(git tag); do git tag -d "$t" >/dev/null; done
git reflog expire --expire=now --all; git gc --prune=now -q

# karpathy 조건: 섹션을 AGENTS.md에 덧붙여 한 커밋으로 (AGENTS.md만 바뀌어야 함)
cat karpathy-section.md >> AGENTS.md && git add AGENTS.md && git commit -q -m 'exp: karpathy principles'
DIFFBASE=$(git rev-parse HEAD)

# 실행: Stop 훅은 shim(`exit 0`)으로 끔, 30분 타임아웃, brief는 표준입력
PATH="$SD/shim:$PATH" HARNESS_ROLE=worker perl -e 'alarm shift; exec @ARGV' 1800 \
  claude -p --agent implementer --output-format json --permission-mode auto \
  --permission-prompts none --disallowedTools=AskUserQuestion \
  < "$SD/briefs/$RUN.prompt" > "$OUT/runs/$RUN.json"

# diff와 범위 밖 파일 수
git add -N .
git diff "$DIFFBASE" -- . ':(exclude).harness' ':(exclude).claude/agent-memory' > "$OUT/runs/$RUN.diff"
git -C "$REPO" diff --name-only "$BASE..$ANS" | grep -v '^\.harness/' | sort > ans
git diff --numstat "$DIFFBASE" -- . ':(exclude).harness' ':(exclude).claude/agent-memory' | cut -f3- | sort > mine
OOS=$(comm -13 ans mine | wc -l)

# 과제의 스위트는 병렬로 (각 15분 제한)
( perl -e 'alarm shift; exec @ARGV' 900 bash "tests/$s.test.sh" ) &

# runs.csv 행: usage와 비용은 JSON에서
jq -r '.usage.input_tokens, .usage.output_tokens, .usage.cache_read_input_tokens,
       .usage.cache_creation_input_tokens, .total_cost_usd, .num_turns' "$J"
```

반복 `N`마다 T1–T4를 순서대로 돌리고, 과제마다 두 조건을 5초 간격으로 동시에 시작합니다.
시작 순서는 `N`이 홀수면 baseline 먼저입니다. 누적 비용이 $50에 닿으면 멈추게 했습니다(이번에는 닿지 않았습니다).

**블라인드 채점: `prep.sh`와 `one.sh <Rxx>`**

```bash
# prep.sh: 실행 목록을 섞고 R01..R24 부여, mapping.csv는 채점 폴더 밖에서 보관
ls runs/*.json | sed 's#.*/##; s#\.json##' | awk 'BEGIN{srand()}{print rand()" "$0}' | sort | cut -d' ' -f2 > order.txt
# 입력: brief + 과제 맥락 한 줄 + 정답 범위 diff + 실행 diff + 최종 메시지(원칙/AGENTS.md 언급 줄은 삭제)
{ echo "## Task brief"; cat briefs/$run.prompt; echo "## Context"; ctx $t
  echo "## Answer diff"; git diff $b $a; echo "## Run's diff"; cat runs/$run.diff
  echo "## Run's final result text"; cat in/$id.res; } > in/$id.md

# one.sh: 채점자 한 번 (도구 없이 텍스트 판단, opus)
{ cat rubric.txt; echo "Run id: $id"; cat in/$id.md; } > work/$id.prompt
HARNESS_ROLE=worker claude -p --agent reviewer --model opus --output-format json \
  --permission-mode auto --disallowedTools=AskUserQuestion < work/$id.prompt > out/$id.json
```

채점자에게는 1–5점 정수 네 개와 근거 한 줄을 CSV 한 줄로만 답하게 했습니다. 루브릭 전문은 위 `rubric.txt` 형식 그대로입니다.

**요약 계산.** `runs.csv`와 `grades.csv`를 (task, cond, n)으로 조인한 뒤 조건·과제별로 합계, 평균, 최소, 최대를 구했습니다.

```bash
awk -F, 'FNR==NR{ if(FNR>1){k=$1","$2","$3; c[k]=$5; s[k]=$6; si[k]=$7; v[k]=$8} next }
         FNR>1 { k=$1","$2","$3; q=(c[k]+s[k]+si[k]+v[k])/4; sum[$2]+=q; cnt[$2]++ }
         END   { for (x in sum) printf "%s quality %.3f\n", x, sum[x]/cnt[x] }' grades.csv runs.csv
awk -F, 'NR>1{s[$2]+=$15} END{printf "%.4f %.4f %.2f%%\n", s["baseline"], s["karpathy"],
         (s["karpathy"]-s["baseline"])/s["baseline"]*100}' runs.csv
```

## 9. 부록: 원자료

모두 [커밋 `40ad8f4`의 `karpathy-ab/` 폴더](https://github.com/geonhos/my-claude-harness/tree/40ad8f411133b93d0c838dc45eca13a8b28b715f/docs/research/karpathy-ab) 아래에 있습니다.

- [`runs.csv`](https://github.com/geonhos/my-claude-harness/blob/40ad8f411133b93d0c838dc45eca13a8b28b715f/docs/research/karpathy-ab/runs.csv): 실행 24회의 정량 지표(`suites_pass_alone` 포함)
- [`grades.csv`](https://github.com/geonhos/my-claude-harness/blob/40ad8f411133b93d0c838dc45eca13a8b28b715f/docs/research/karpathy-ab/grades.csv): 블라인드 채점 점수와 근거, 채점 비용
- [`grade-mapping.csv`](https://github.com/geonhos/my-claude-harness/blob/40ad8f411133b93d0c838dc45eca13a8b28b715f/docs/research/karpathy-ab/grade-mapping.csv): 채점 ID와 실행의 대응
- [`grades/`](https://github.com/geonhos/my-claude-harness/tree/40ad8f411133b93d0c838dc45eca13a8b28b715f/docs/research/karpathy-ab/grades): 채점자 원본 응답(JSON)
- [`runs/`](https://github.com/geonhos/my-claude-harness/tree/40ad8f411133b93d0c838dc45eca13a8b28b715f/docs/research/karpathy-ab/runs): 실행별 `*.diff`와 `*.json`(agent 출력, usage, 비용)
- [`tasks.md`](https://github.com/geonhos/my-claude-harness/blob/40ad8f411133b93d0c838dc45eca13a8b28b715f/docs/research/karpathy-ab/tasks.md): 과제 4개와 brief 원문, 원문에서 고친 부분
- [`principles.md`](https://github.com/geonhos/my-claude-harness/blob/40ad8f411133b93d0c838dc45eca13a8b28b715f/docs/research/karpathy-ab/principles.md): 4원칙 원문 출처, 커밋 SHA, 적용한 패치
- [`why-detail.md`](https://github.com/geonhos/my-claude-harness/blob/40ad8f411133b93d0c838dc45eca13a8b28b715f/docs/research/karpathy-ab/why-detail.md): 효과가 작았던 이유의 근거(5절)
- [`reports/`](https://github.com/geonhos/my-claude-harness/tree/40ad8f411133b93d0c838dc45eca13a8b28b715f/docs/research/karpathy-ab/reports): 세션 기록에서 복원한 실행별 최종 리포트 24개
- [`grades-verification-v2.csv`](https://github.com/geonhos/my-claude-harness/blob/40ad8f411133b93d0c838dc45eca13a8b28b715f/docs/research/karpathy-ab/grades-verification-v2.csv), [`grades-v2/`](https://github.com/geonhos/my-claude-harness/tree/40ad8f411133b93d0c838dc45eca13a8b28b715f/docs/research/karpathy-ab/grades-v2): 검증 재채점 결과와 원본 응답(3.4절)
- [`suite-reference.md`](https://github.com/geonhos/my-claude-harness/blob/40ad8f411133b93d0c838dc45eca13a8b28b715f/docs/research/karpathy-ab/suite-reference.md): 깨끗한 클론에서의 스위트 기준 결과와 `suites_pass_alone` 산출 방법
