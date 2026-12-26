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
- ☐ (사람) Bedrock Haiku 5.5 사용 신청, 한도 증가 신청(온디맨드 16, Spot 12).
- ☐ (사람) 교육용 계정에서 Site-to-Site VPN을 만들 수 있는지 확인한다(VPC 콘솔 → Site-to-Site VPN 연결 화면이 열리는지, 계정 설정·SCP로 막혀 있지 않은지). 교육용 계정이 막혀 있으면 시연 구조를 다시 정해야 하므로 일찍 확인한다.

## 3. 1/12(화): 본 배포

- ☐ `cp envs/edu.tfvars.example envs/edu.tfvars`, TODO 칸 채우기. 이 파일은 apply하는 PC 한 대에만 두고 커밋하지 않는다.
- ☐ `AWS_PROFILE=bootcamp make precheck-bootstrap ENV=edu` (state 버킷만 만든다).
- ☐ `AWS_PROFILE=bootcamp make precheck-apply ENV=edu`. 본 배포 기간의 apply는 모두 이 PC에서 이 명령으로 한다(Actions에는 apply가 없다). 필수 값이 비어 있으면 plan 전에 멈춘다.
- ☐ `AWS_PROFILE=bootcamp make precheck-demo-tls ENV=edu` → 나온 공개 인증서를 venfit-deploy `apps/backend/venfit-demo-ca.crt`에 넣는 PR.
- ☐ `terraform output ha_status`: `phase` 1, NAT 1개, Aurora 인스턴스 영역 a·b, 노드 SPOT 6대, 노드 서브넷 3개.
- ☐ (사람) Billing 콘솔 → 비용 할당 태그에서 `Component` 활성화(첫 apply 직후).
- ☐ `AWS_PROFILE=bootcamp SKIP_SCHEDULE=1 make precheck-verify ENV=edu` (스케줄은 저녁에 실제로 돈다). VPN 터널, ERP 어댑터 → 시연 ERP, 시연 EC2 → 내부 ALB도 본다(12/22에 VPN을 못 켰다면 여기서 처음 확인한다). FAIL이면 [precheck.md](precheck.md) "FAIL이 나면"의 VPN 줄.
- ☐ 중앙 연결 시험(12/22에서 옮김, 아래 4의 `root.yaml` 적용 **전**): 중앙 운영 계정이 떠 있고 중앙 `make precheck-verify ENV=prod`가 `link.env`를 만든 뒤, `AWS_PROFILE=bootcamp LINK_ENV=<중앙 레포>/precheck-results/prod/link.env make precheck-link ENV=edu`. 계약(manifest 형식, 인증 헤더, 서명)에 문제가 있으면 1/22 전에 고칠 수 있게 첫날 한다.

## 4. 1/12: 비밀 값과 배포 레포 연결

- ☐ (사람) Secrets Manager에 값 넣기: `venfit-customer-a/erp`(README "벤핏(BE) 연결 값"), `central`, `web-search`, `slack`, `slack-deploy`(`{"slack-token": "xoxb-..."}`, Slack 앱 봇 토큰, 권한 `chat:write`, 알림 채널에 앱 초대).
- ☐ (사람) GitHub 앱을 만들어 venfit-deploy에만 설치하고 `github-deploy`에 키를 넣는다([ci-build.md](ci-build.md) "GitHub 앱 준비"). 앱 만들기는 1/12 전에 해 둘 수 있다. 없으면 이미지 PR은 사람이 올린다.
- ☐ (사람) 알림 채널이 정해지면 `envs/edu.tfvars`에 `argocd_slack_channel`과 `aws_alert_slack_webhook_url`(Slack 수신 웹훅)을 넣고 plan → apply.
- ☐ venfit-deploy `ACCOUNT_ID` 자리를 실제 계정 번호로 바꾸는 PR.
- ☐ (사람) `kubectl apply -n argocd -f argocd/root.yaml` (venfit-deploy, 처음 한 번만). 사전 점검 시험 앱(`precheck-app`)이 남아 있으면 `kubectl -n argocd delete application precheck-app`.
- ☐ (사람) 그래프 첫 묶음: 중앙에서 받은 기준 덤프(그 시점의 중앙 그래프)와 manifest를 mirror 버킷 `graph/`에 올린다(순서는 venfit-deploy `apps/neo4j/README.md` "처음 설치할 때"). 올릴 때까지 Neo4j 파드는 `Init`에서 기다린다.
- ☐ `kubectl get secretstore -A`가 모두 Ready인지 본다.

## 5. 운영 기간 (1/12 ~ 1/22)

- ☐ 매일 아침: 노드 6대·Aurora·시연 EC2가 켜졌는지. 저녁: 꺼졌는지(스케줄).
- ☐ 시연·리허설 날이 정해지면 **그 전날까지** `envs/edu.tfvars`의 `work_hours_late_stops`에 날짜와 중지 시각을 넣고 plan(바뀌는 것: 정기 중지 `nodes_down`·`db-stop`·`demo-onprem-stop`의 날짜 목록, 새 `nodes_once`·`*-late-stop-<날짜>`) → (사람) apply. 신청서의 연장은 합계 18시간이다. 그 날 밤 적은 시각 뒤에 꺼졌는지 본다.
- ☐ 주 2회: Cost Explorer에서 `Component`별 비용, 예산 경보 메일 확인.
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
- ☐ 다음 날 Cost Explorer에서 비용이 0에 가까운지 본다.
