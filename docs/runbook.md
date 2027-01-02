# 적용 순서 점검표 (12/17 ~ 1/23)

README "처음 시작하는 순서"를 날짜와 확인 항목으로 다시 묶은 표다. 명령과 설정의 자세한 설명은 README가 기준이다.
**apply·destroy·kubectl apply는 모두 사람이 한다.** Claude는 plan까지만 한다.

표시: ☐ 할 일, (사람) 콘솔·적용처럼 사람이 해야 하는 일

일정 (작업 지시 v6)
- 12/22(화): 팀원 개인 계정에서 사전 점검 하루. 오전 고객사 만들고 지우기, 오후 중앙 만들고 지우기(동시에 띄우지 않음). [precheck.md](precheck.md)
- 1/12(화): 교육용 계정에 본 배포. AWS 사용 기간 1/12~1/22
- 1/15(금) 16시: 주차 전환(phase 1 → 2, Aurora 복제본, NAT b·c, 온디맨드 노드)
- 매주 월요일 아침: 새 노드 AMI가 나왔는지 확인, 긴급 보안 수정이 있을 때만 교체([node-patching.md](node-patching.md))
- 1/23(토): 전부 삭제

그 전 개발과 E2E는 각자 노트북에서 docker compose로 한다(LLM은 팀 Claude API 키, 가상 고객사 데이터만).

## 0. 지금 ~ 12/21: 준비

- ☐ 이 레포, venfit-infra-central, venfit-deploy의 main 자동 검사가 통과 상태인지 본다.
- ☐ 노트북에 terraform(1.10 이상), kubectl, helm, AWS CLI v2, Session Manager 플러그인, python3, make를 설치한다.
- ☐ (사람) [precheck.md](precheck.md) "미리 할 일": 개인 계정 IAM 사용자·프로필, 한도 확인·증가 신청, Bedrock Haiku 5.5 사용 신청.
- ☐ `make precheck-dry-run`으로 명령 순서를 한 번 읽어 본다(AWS 접속 없음).

## 1. 12/22(화): 사전 점검 (개인 계정)

[precheck.md](precheck.md) "당일 순서"를 그대로 따른다. 09:00 고객사(preflight → bootstrap → apply → verify) → 10:40 고객사 권한 목록 → 10:50 고객사 destroy·leftovers → 11:45 중앙(venfit-infra-central, 같은 계정, 고객사를 다 지운 뒤) 만들기·확인·권한 목록·지우기 → 13:30 state 버킷 정리. 시각은 12/19·12/20 실측 기준. 연결 시험과 장애 전환은 이날 하지 않는다(1/12 주 교육용 계정).

- ☐ 끝나면 `precheck-results/precheck/*.md`의 결과와 걸린 시간을 팀에 공유한다(계정 ID는 지우고).
- ☐ 권한 목록 초안을 `docs/required-permissions.md`에 옮기는 PR.
- ☐ FAIL로 드러난 코드 문제는 1/12 전에 PR로 고친다.
- ☐ `99_leftovers.sh`가 "남은 유료 자원 없음"을 낼 때까지 정리한다. 다음 날 Cost Explorer를 본다.

## 2. 교육용 계정을 받으면 ~ 1/11

- ☐ (사람) 교육용 계정 IAM 사용자 액세스 키를 프로필(예: `bootcamp`)로 등록한다.
- ☐ `AWS_PROFILE=bootcamp make precheck-preflight ENV=edu`. [실패]가 있으면 적용하지 않는다.
  - `iam:CreateRole`이 거부면 `envs/edu.tfvars`에 `enable_work_hours_schedule = false` 등(README "스케줄러 IAM 역할을 만들 수 없을 때"), `docs/required-permissions.md`로 권한을 요청한다.
- ☐ (사람) 한도 증가 신청(온디맨드 16, Spot 12).
- ☐ (사람) **Bedrock 모델 3개 준비. 계정을 받은 날 바로 한다**(막히면 AWS 답을 며칠 기다릴 수 있다). 모델 사용은 계정마다 따로 열린다. 다른 계정에서 됐다고 여기서도 되는 것은 아니다.
  1. Haiku 5.5는 콘솔에서 사용 목적 양식을 낸다.
  2. LLM 두 개의 할당량이 0이 아닌지 본다.
     ```
     aws service-quotas list-service-quotas --service-code bedrock --region ap-northeast-2 --profile bootcamp --query "Quotas[?contains(QuotaName,'Haiku 5.5') || contains(QuotaName,'GPT-6 Luna')].[QuotaName,Value]" --output table
     ```
  3. 모델마다 한 번씩 불러 본다. **할당량이 있어도 호출이 거절될 수 있어** 실제 호출까지 봐야 한다. 처음 부를 때 모델 사용 계약이 맺어진다(쓴 만큼만 낸다).
     ```
     aws bedrock-runtime converse --region ap-northeast-2 --profile bootcamp --model-id global.anthropic.claude-haiku-5-5 --messages '[{"role":"user","content":[{"text":"ping"}]}]' --inference-config maxTokens=16
     aws bedrock-runtime converse --region ap-northeast-2 --profile bootcamp --model-id global.openai.gpt-6-luna --messages '[{"role":"user","content":[{"text":"ping"}]}]' --inference-config maxTokens=16
     aws bedrock-runtime invoke-model --region ap-northeast-2 --profile bootcamp --model-id amazon.titan-embed-text-v2:0 --body '{"inputText":"ping","dimensions":1024}' --cli-binary-format raw-in-base64-out titan.json
     ```
     명령은 Git Bash에서 돌린다. PowerShell 5.1은 JSON의 큰따옴표를 지운다.
  4. 할당량이 0이거나 `not available for this account`가 나오면 AWS 지원 센터에 문의한다. Service Quotas 화면은 기본값보다 큰 값만 받아 0을 푸는 데 쓸 수 없다.
  5. 본 배포까지 안 열리면 쓸 모델을 팀이 정하고 `envs/edu.tfvars`의 `bedrock_model_ids`, `bedrock_fallback_model_ids`를 바꾼다(README "LLM").
- ☐ (사람) 교육용 계정에서 Site-to-Site VPN을 만들 수 있는지 확인한다(VPC 콘솔 → Site-to-Site VPN 연결 화면이 열리는지, 계정 설정·SCP로 막혀 있지 않은지). 교육용 계정이 막혀 있으면 시연 구조를 다시 정해야 하므로 일찍 확인한다.

## 3. 1/12(화): 본 배포

- ☐ `cp envs/edu.tfvars.example envs/edu.tfvars`, TODO 칸 채우기. 이 파일은 apply하는 PC 한 대에만 두고 커밋하지 않는다.
- ☐ `AWS_PROFILE=bootcamp make precheck-bootstrap ENV=edu` (state 버킷만 만든다).
- ☐ `AWS_PROFILE=bootcamp make precheck-apply ENV=edu`. 본 배포 기간의 apply는 모두 이 PC에서 이 명령으로 한다(Actions에는 apply가 없다). 필수 값이 비어 있으면 plan 전에 멈춘다.
- ☐ `AWS_PROFILE=bootcamp make precheck-demo-tls ENV=edu` → 나온 공개 인증서를 venfit-deploy `apps/backend/venfit-demo-ca.crt`에 넣는 PR.
- ☐ `terraform output ha_status`: `phase` 1, NAT 1개, Aurora 인스턴스 영역 a·b, 노드 SPOT 6대, 노드 서브넷 3개.
- ☐ `AWS_PROFILE=bootcamp SKIP_SCHEDULE=1 make precheck-verify ENV=edu` (스케줄은 저녁에 실제로 돈다). VPN 터널, ERP 어댑터 → 시연 ERP, 시연 EC2 → 내부 ALB도 본다(12/22에 VPN을 못 켰다면 여기서 처음 확인한다). FAIL이면 [precheck.md](precheck.md) "FAIL이 나면"의 VPN 줄.
- ☐ 중앙 연결 시험(12/22에서 옮김, 아래 4의 `root.yaml` 적용 **전**): 중앙 운영 계정이 떠 있고 중앙 `make precheck-verify ENV=prod`가 `link.env`를 만든 뒤, `AWS_PROFILE=bootcamp LINK_ENV=<중앙 레포>/precheck-results/prod/link.env make precheck-link ENV=edu`. 계약(manifest 형식, 인증 헤더, 서명)에 문제가 있으면 1/22 전에 고칠 수 있게 첫날 한다.

## 4. 1/12: 비밀 값과 배포 레포 연결

- ☐ (사람) Secrets Manager에 값 넣기: `venfit-customer-a/erp`(README "벤핏(BE) 연결 값"), `central`, `web-search`, `slack`(`{"webhook-url": "https://hooks.slack.com/services/..."}`, Falco 경보용 수신 웹훅), `slack-deploy`(`{"slack-token": "xoxb-..."}`, Slack 앱 봇 토큰, 권한 `chat:write`, 알림 채널에 앱 초대).
- ☐ (사람) GitHub 앱을 만들어 venfit-deploy에만 설치하고 `github-deploy`에 키를 넣는다([ci-build.md](ci-build.md) "GitHub 앱 준비"). 앱 만들기는 1/12 전에 해 둘 수 있다. 없으면 이미지 PR은 사람이 올린다.
- ☐ (사람) 알림 채널이 정해지면 `envs/edu.tfvars`에 `argocd_slack_channel`과 `aws_alert_slack_webhook_url`(Slack 수신 웹훅)을 넣고 plan → apply.
- ☐ (사람) 경보 시험. Slack에 온 시각을 적어 둔다.
  - AWS: `AWS_PROFILE=bootcamp aws cloudwatch set-alarm-state --region ap-northeast-2 --alarm-name venfit-customer-a-trail-root --state-value ALARM --state-reason test` → "루트 계정 사용"이 온다. 실제 상태로는 저절로 돌아간다.
  - Falco(아래 `root.yaml`을 적용해 Falco와 Grafana가 뜬 뒤): `kubectl -n observability exec -it deploy/grafana -- sh`로 셸을 열었다 닫는다 → "Terminal shell in container"가 온다.
- ☐ Terraform이 만든 비밀 값에 값이 들어 있는지 본다: `backend-oidc`, `backend-session`, `agent-db`, `phoenix`, `grafana-db`. 사람이 넣지 않는다.
- ☐ venfit-deploy의 자리값을 실제 값으로 바꾸는 PR. `apps/_template*`은 본보기라 그대로 둔다.

  | 자리값 | 있는 곳 | 바꿀 값 |
  |---|---|---|
  | `ACCOUNT_ID` | `platform/`, `observability/elastic/`, `apps/` | 고객사 계정 번호 |
  | `rds!cluster-TODO` | `apps/backend/`, `apps/mirror/`의 `external-secret.yaml` | `terraform output db_master_secret_arn`의 이름. 끝의 `-`와 여섯 글자는 뺀다 |
  | `WEB_CERTIFICATE_ID` | `apps/frontend/ingress.yaml` | `terraform output -raw web_certificate_arn` |
  | `CLUSTER_OIDC_ID` | `apps/agent/rollout.yaml` | `issuer` 주소에서 `/id/` 뒤의 값. Git Bash: `MSYS_NO_PATHCONV=1 kubectl get --raw /.well-known/openid-configuration` |
  | `LLM_PROFILE_ID` | `apps/agent/rollout.yaml` | `terraform output bedrock_app_profile_arns`의 `anthropic.claude-haiku-5-5` 값. ARN을 통째로 바꾼다 |
  | `MANIFEST_KEY_ID`, `public_key.pem` | `apps/graph-sync/config/`, `apps/mirror/config/` | 중앙 담당에게 직접 받은 서명 키 ARN(중앙 `terraform output bundle_signing_key_arn`)과 공개 키. 두 폴더가 같아야 한다 |

  남은 것 찾기(venfit-deploy에서): `git grep -nE 'ACCOUNT_ID|CLUSTER_OIDC_ID|LLM_PROFILE_ID|WEB_CERTIFICATE_ID|cluster-TODO|KEY_ID=TODO' -- apps platform observability ':!apps/_template*' ':!*.md'`
- ☐ (사람) `kubectl apply -n argocd -f argocd/root.yaml` (venfit-deploy, 처음 한 번만). 사전 점검 시험 앱(`precheck-app`)이 남아 있으면 `kubectl -n argocd delete application precheck-app`.
- ☐ (사람) 그래프 첫 묶음: 중앙에서 받은 기준 덤프(그 시점의 중앙 그래프)와 manifest를 mirror 버킷 `graph/`에 올린다(순서는 venfit-deploy `apps/neo4j/README.md` "처음 설치할 때"). 올릴 때까지 Neo4j 파드는 `Init`에서 기다린다.
- ☐ `kubectl get secretstore -A`와 `kubectl get externalsecret -A`가 모두 Ready인지 본다.

### 앱 올리기

위 항목이 끝난 뒤 순서대로 한다. 앱은 이미지 다이제스트가 들어간 다음에 Argo CD에 등록한다. 등록은 venfit-deploy `argocd/apps/`에 `<앱>.yaml`을 더하는 PR이다.

- ☐ (사람) Jenkins 작업 7개를 만든다. Multibranch가 아니라 일반 Pipeline(`*/main`)이고, Script Path는 `pdf-converter`만 `Jenkinsfile.converter`, 나머지는 `Jenkinsfile`이다([ci-build.md](ci-build.md)).

  | 작업 이름 | 레포 |
  |---|---|
  | `backend`, `erp-adapter`, `mirror`, `crawler` | venfit-backend. 작업 이름이 만들 이미지를 정하므로 그대로 쓴다 |
  | `frontend` | venfit-frontend |
  | `agent` | venfit-agent |
  | `pdf-converter` | venfit-agent. Script Path는 `Jenkinsfile.converter` |

- ☐ 작업마다 한 번 돌리고, venfit-deploy에 올라온 이미지 PR을 사람이 병합한다. PR이 없으면 빌드 결과의 `digest.txt`로 직접 올린다.
- ☐ (사람) 업무 표 SQL을 Secret `backend-db-sql`로 넣는다(venfit-deploy `apps/backend/README.md` "업무 표 SQL 넣기"). 없으면 백엔드 파드가 `ContainerCreating`에서 멈춘다.
- ☐ `erp-adapter` → `backend` → `frontend` 순서로 등록한다. 앞 앱이 Healthy가 된 뒤 다음 앱을 등록한다.
- ☐ `kubectl -n venfit-app get ingress venfit-web`에 주소가 나오면 포트 포워딩으로 들어가 로그인까지 해 본다(README "팀원 접속").
- ☐ **두 번째 이미지를 배포하기 전에** 백엔드와 화면의 카나리 판정을 준비한다: Elasticsearch 읽기 계정 Secret `es-canary-reader`와 각 `rollout.yaml`의 오류율 질의(venfit-deploy `apps/README.md`). 첫 배포는 판정 없이 뜨지만, 다음 배포부터는 판정이 실패하면 새 판이 되돌아간다.
- ☐ (사람) DB 계정을 만든다: 에이전트 체크포인트, Phoenix, Grafana(README "앱 팀에 전달할 것"의 SQL). Grafana 계정은 업무 표가 있어야 하므로 백엔드가 뜬 뒤에 한다.
- ☐ `mirror`를 켠다(venfit-deploy `apps/mirror/README.md` "켜는 순서"). `app_config`의 `tenant` 값이 백엔드의 `TENANT_ID`와 같아야 한다.
- ☐ `crawler`를 켠다(venfit-deploy `apps/crawler/README.md` "켜는 순서"). 켜기 전에는 웹 페이지 읽기와 웹 검색만 503으로 답한다.
- ☐ Phoenix를 켜고 API 키를 `phoenix-api-key`에 넣는다(venfit-deploy `apps/phoenix/README.md` "처음 켜는 순서").
- ☐ 에이전트를 등록한다. 그 전에 `apps/agent/rollout.yaml`의 `LLM_MODEL_DEFAULT`가 실제 ARN인지 본다(위 자리값 표의 `LLM_PROFILE_ID`). 자리값이 남아도 파드는 정상으로 뜬다. 등록한 뒤 채팅을 한 번 보내 모델이 답하는지 본다. 작업 실행 API(R-02)가 되는 것을 확인하고 나서 백엔드의 `AGENT_RUNS_ENABLED`를 켠다. 자동 독촉(`VENFIT_MAIL_REMINDER_ENABLED`)은 에이전트가 `REMINDER_DRAFT`를 처리하게 된 뒤에 켠다(venfit-deploy `apps/backend/README.md`).

## 5. 운영 기간 (1/12 ~ 1/22)

- ☐ 매일 아침: 노드 6대·Aurora·시연 EC2가 켜졌는지. 저녁: 꺼졌는지(스케줄).
- ☐ 시연·리허설 날이 정해지면 **그 전날까지** `envs/edu.tfvars`의 `work_hours_late_stops`에 날짜와 중지 시각을 넣고 plan(바뀌는 것: 정기 중지 `nodes_down`·`db-stop`·`demo-onprem-stop`의 날짜 목록, 새 `nodes_once`·`*-late-stop-<날짜>`) → (사람) apply. 신청서의 연장은 합계 18시간이다. 그 날 밤 적은 시각 뒤에 꺼졌는지 본다.
- ☐ 주 2회: 켜 둔 시간과 사용량으로 비용을 추정한다([cost-check.md](cost-check.md)). 교육용 계정은 Cost Explorer와 예산 경보를 쓸 수 없다.
- ☐ (사람) 1/12~1/16 중 장애 전환 시험(README "장애 전환 시험", `make precheck-failover ENV=edu`).

## 6. 1/15(금) 16시: 주차 전환(phase 1 → 2)

README "1/15 주차 전환"을 따른다. 인스턴스를 더하려면 Aurora가 켜져 있어야 해서 16시에 한다.

- ☐ (낮) apply하는 PC에서 최신 main을 받고 PC의 공인 IP가 `eks_public_endpoint_cidrs`에 있는지 본다.
- ☐ (낮) `envs/edu.tfvars`를 `phase = 2`로 바꾸고 `AWS_PROFILE=bootcamp make precheck-apply ENV=edu`로 plan을 본 뒤 apply 질문에는 `no`를 넣는다. 더해짐: Aurora reader c, NAT·EIP·라우팅 b·c. replace·destroy가 0이어야 한다.
- ☐ (사람, 16시) 같은 명령을 다시 돌려 plan을 확인하고 `yes`로 apply한다.
- ☐ 복제본이 `available`이 될 때까지 기다린다(Aurora 3개).
- ☐ NAT 3개를 확인하고, b·c 프라이빗 라우팅 테이블이 각자 NAT를 가리키는지 본다.
- ☐ 온디맨드 노드 6대를 확인한다. 바로 보려면 사람이 ASG 대수를 옮기고, 아니면 1/18(월) 08:50에 본다.
- ☐ 18시: 노드 0대, Aurora·시연 EC2가 중지됐는지 본다.
- ☐ 문제가 있으면 `envs/edu.tfvars`를 `phase = 1`로 되돌리고 같은 명령으로 apply한다(평일 근무시간 안에, 클러스터가 켜져 있을 때).

## 7. 1/23(토): 정리

- ☐ `envs/edu.tfvars`에 `db_deletion_protection = false`, `force_destroy_data = true` → (사람) apply.
- ☐ Backup 보관소 잠금: `90_destroy.sh`가 맨 먼저 잠금을 확인하고, governance면 확인 질문 뒤 잠금 설정만 먼저 지운다(`terraform destroy -target`). compliance로 잠겼으면 멈춘다(README "지우기").
- ☐ (사람) `AWS_PROFILE=bootcamp make precheck-destroy ENV=edu` → `make precheck-leftovers ENV=edu`.
- ☐ (사람) 마지막에 bootstrap state 버킷을 비우고 지운다(`99_leftovers.sh`가 명령을 알려 준다).
- ☐ 다음 날 `make precheck-leftovers ENV=edu`를 한 번 더 돌려 남은 유료 자원이 없는지 본다(교육용 계정은 Cost Explorer를 볼 수 없다).
