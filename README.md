# venfit-infra-customer

작업 규칙: [AGENTS.md](AGENTS.md)

**사내 설치형 벤핏** 인프라(Terraform). 벤핏은 SaaS가 아니라 고객사 AWS 계정에 설치하는 제품이다.
프로젝트에서는 교육용 AWS 계정을 **고객사 A**로 보고 설치한다(서울 리전, 가용 영역 a·b·c). 기준 문서는 **클라우드 아키텍처 v2.14, 사용 신청서 v21(227.58 USD), 작업 지시 v10(2026-12-22 결정: 그래프 DB는 Neptune 대신 Neo4j Community), 배포 계획서 v2.2**이다. AWS는 **1/12~1/22에만** 쓰고 1/23에 전부 지운다.

- 거래 내용은 고객사 밖으로 나가지 않는다. 중앙에는 관리자가 승인한 신호(사업자번호, 품목)만 올라간다.
- 벤핏 중앙 서버 인프라는 [venfit-infra-central](https://github.com/refactory-lgcns6th/venfit-infra-central)에 있고, 두 레포는 서로 참조하지 않는다. 연결은 항상 고객사가 먼저 중앙 배포 API(HTTPS)를 부르는 것뿐이다.
- 입구는 **내부 ALB 하나**다. 사용자는 사내망에서 VPN을 거쳐 들어온다. 고객사 ERP와 회사 SSO는 온프레미스에 있고 Site-to-Site VPN으로 잇는다.

## 만드는 것

| 파일 | 자원 | 비고 |
|---|---|---|
| `network.tf` | VPC: 가용 영역 a·b·c마다 퍼블릭(NAT, 영역마다 1개), 프라이빗(EKS 노드·내부 ALB), DB 서브넷, 모두 9개. S3 게이트웨이 엔드포인트, 가상 프라이빗 게이트웨이, VPC 흐름 로그 | 유료 인터페이스 엔드포인트 없음 |
| `security.tf` | CloudTrail(S3 + CloudWatch Logs), GuardDuty, AWS Backup(Aurora 클러스터, 보관소 잠금) | 항목별 `enable_*`(기본 true, `enable_guardduty`만 false) |
| `alerts.tf` | GuardDuty 탐지(심각도 7 이상)·Backup 실패·CloudTrail 보안 경보 4개 → EventBridge API 대상 → Slack 수신 웹훅 | `aws_alert_slack_webhook_url`(tfvars에만, 비우면 안 만듦) |
| `vpn.tf` | 고객 게이트웨이, Site-to-Site VPN(정적 경로), 터널 정보 비밀 값 | `enable_vpn`(기본 true) |
| `demo_onprem.tf` | 시연용 온프레미스: VPC, EIP, EC2 t3.medium(strongSwan + ERP 2종 + Keycloak + 메일 서버), 시연용 비밀 값. 팀원은 SSM 포트 포워딩으로 접속 | `enable_demo_onprem`(기본 true) |
| `web_tls.tf` | 벤핏 화면(내부 ALB) HTTPS 443용 시연 인증서(자체 서명, ACM) | ALB는 웹 앱 Ingress가 만든다 |
| `eks.tf` | EKS 1.35(VPC CNI 네트워크 정책 켬) + 관리형 노드 그룹(AL2023, 6대, 영역마다 2대. 1주차 Spot t3.large·t3a.large, 2주차 온디맨드 t3a.large, b 영역은 t3.large) | 주차는 `phase`(`phase.tf`): 1 = 1주차, 2 = 2주차 |
| `phase.tf` | 주차 변수 하나로 Aurora reader(b / b·c), NAT(a 1개 / 영역마다), 노드 대수(Spot 6 / 온디맨드 6)를 함께 바꾼다 | 1→2→1로 바꿔도 남는 인스턴스는 다시 만들어지지 않는다 |
| `eks_addons.tf` | ALB 컨트롤러, External Secrets, EBS CSI + gp3 StorageClass, Argo CD(`argocd`), Jenkins(`cicd`) | `install_k8s_addons = true`일 때 |
| `schedule.tf` | 평일 근무시간 스케줄: 노드 ASG 예약 조정, Aurora 클러스터·시연 EC2 시작·중지. 날짜별 늦은 중지, 사전 점검 일회성 시험 | `enable_work_hours_schedule`(기본 true), `work_hours_late_stops`, `work_hours_period`, `work_hours_test`(기본 null) |
| `irsa.tf` | 파드별 IAM 역할: 에이전트(Bedrock LLM과 임베딩), 백엔드(SQS·S3·감사 로그·Bedrock 임베딩만), 동기화(S3), Elasticsearch 스냅샷(S3), Grafana(CloudWatch 지표), 네임스페이스별 비밀 값 읽기, EBS CSI, Jenkins 푸시(ECR·SBOM) | 아래 "네임스페이스와 서비스 계정" |
| `aurora.tf` | Aurora PostgreSQL 16.16(pgvector), db.t4g.medium 3개: writer(a)·reader(b)·reader(c). 저장소는 3개 영역 자동 복제, writer가 죽으면 reader가 승격 | 비밀번호는 RDS가 Secrets Manager에 자동 생성. 주소는 비밀 값 `db-endpoints`(`host_writer`, `host_reader`) |
| `s3.tf` | `documents`(첨부 파일·메일 원문), `mirror`(중앙 묶음 임시), `audit`(앱 감사 로그), `es-snapshots`(Elasticsearch 스냅샷, 30일), `sbom` | documents·audit·sbom은 버전 보관 |
| `messaging.tf` | SQS(PR 등록 이벤트 + DLQ) | 로그인은 고객사 SSO(시연 Keycloak), 메일은 고객사 메일 시스템(시연 EC2 메일 서버). Cognito·SES 없음 |
| `platform.tf` | ECR(backend, frontend, agent, pdf-converter, mirror, erp-adapter, crawler), 비밀 값 자리(erp, central, web-search, slack, slack-deploy, github-deploy, phoenix-api-key), Grafana 관리자 비밀 값(`grafana-admin`, 무작위 비밀번호), 백엔드 세션 암호화 키(`backend-session`), 예산(270 USD, `enable_budget`), PriorityClass 2개 | `mirror` = 동기화 작업 |
| `bootstrap/` | state 버킷, GitHub OIDC, plan·apply 역할. 사전 점검만 권한 목록용 추적·Access Analyzer 역할(`create_precheck_trail`, `precheck_trail.tf`) | IAM 권한 없으면 버킷만 |

클러스터 안에서 도는 것(앱 매니페스트는 이 레포 밖, Argo CD로 배포): 웹·백엔드(React·Spring Boot), 에이전트(Python·LangGraph), ERP 어댑터(온프레미스와 통신하는 유일한 서비스), Valkey(Redis 대체, 파드 1개, 영구 저장 없음), Neo4j Community(부품 스펙 그래프, 읽기 전용 사본 3개, 영역마다 1개), 웹 탐색, 동기화 작업(`mirror`, `graph-sync`), Jenkins, Argo CD, 관측(Fluent Bit·Elasticsearch·Kibana·Grafana·Phoenix), 점검(Falco·Trivy Operator).
테이블은 여기서 만들지 않는다. 사내 DB 스키마는 BE 레포 마이그레이션이 만든다.

## 처음 시작하는 순서

날짜별 점검표는 [docs/runbook.md](docs/runbook.md), 사전 점검(12/22)은 [docs/precheck.md](docs/precheck.md), 신청서 v21과 맞춰 볼 사용량 표는 [docs/cost-check.md](docs/cost-check.md), 노드 패치 주기는 [docs/node-patching.md](docs/node-patching.md)에 있다.

**사전 점검(개인 계정)과 본 배포(교육용 계정)는 같은 코드·같은 스크립트로 한다.** 환경마다 설정 파일만 다르다(예시만 커밋).

| 환경 | tfvars | backend | 언제 |
|---|---|---|---|
| `precheck` | `envs/precheck.tfvars` | `backend.precheck.hcl` | 12/22 하루(만들고 같은 날 지움) |
| `edu` | `envs/edu.tfvars` | `backend.edu.hcl` | 1/12 ~ 1/23 |

```
cp envs/<환경>.tfvars.example envs/<환경>.tfvars   # TODO(사람) 칸을 채운다
export AWS_PROFILE=<프로필>
make precheck-preflight  ENV=<환경>   # 00 조회만: 자격 증명, 한도, 영역, Bedrock, CLI
make precheck-bootstrap  ENV=<환경>   # 10 (사전 점검) 추적·Access Analyzer 역할 먼저, state 버킷 + backend.<환경>.hcl
make precheck-apply      ENV=<환경>   # 20 1차(클러스터) -> 2차(애드온) -> 다시 plan(변경 0)
make precheck-demo-tls   ENV=<환경>   # 25 시연 Keycloak 인증서(사설 CA)를 비밀 값에 넣기
make precheck-verify     ENV=<환경>   # 30 노드·IRSA·네트워크·배포 경로·운영 확인
make precheck-neo4j      ENV=<환경>   # Neo4j 확인(verify 다음, root.yaml 적용 전)
make precheck-v11         ENV=<환경>   # 로그인·토큰 교환·에이전트 확인(작업 지시 v11)
make precheck-failover   ENV=edu      # 40 장애 전환(1/12~1/16 교육용 계정에서만)
make precheck-link       ENV=<환경>   # 50 중앙 배포 API 연결 시험(중앙 값은 실행할 때 입력, docs/precheck.md)
make precheck-permissions ENV=<환경>  # 80 실제로 쓴 권한 뽑기(destroy 전에)
make precheck-destroy    ENV=<환경>   # 90 로드 밸런서·볼륨 먼저, 그다음 terraform destroy
make precheck-leftovers  ENV=<환경>   # 99 사전 점검 추적·역할 지우기 + 남은 유료 자원 찾기
```

- 모든 스크립트는 시작할 때 프로필과 계정 ID를 보여 주고 "이 계정이 맞습니까?"를 묻는다. `DRY_RUN=1`을 붙이면 실행할 명령만 출력한다(AWS 접속 없음).
- **plan·apply는 `envs/<환경>.tfvars`가 있는 PC에서 `make precheck-apply`로만 한다.** GitHub Actions는 검사만 하고 AWS에 접속하지 않는다. GitHub에 등록할 Variable·Secret은 없다.
  - Actions로 하지 않는 이유: tfvars를 커밋하지 않아 값이 빠지고, API 주소를 팀 IP로 좁히면 GitHub 실행기가 클러스터에 접속하지 못한다. 공개 로그에 팀 IP와 IAM 이름도 남는다.
  - `phase`, `eks_public_endpoint_cidrs`, `install_k8s_addons`는 기본값이 없다. `budget_emails`도 `enable_budget = true`(기본)이면 꼭 넣는다. 빠지거나 비어 있으면 plan을 만들기 전에 멈춘다. 나머지는 빠져도 멈추지 않고 기본값이 된다.
  - 본 배포 동안 apply는 한 PC에서 같은 IAM 사용자로 한다. 다른 사용자로 apply하면 클러스터 관리자가 그 사용자로 바뀐다. PC를 바꿔야 하면 `envs/edu.tfvars`를 공개되지 않는 방법으로 그대로 옮긴다.
- IAM 역할을 만들 수 없는 계정이면 `enable_work_hours_schedule = false`로 둔다(아래 "운영 시간").
- apply 뒤에 사람이 할 일:
  - Billing 콘솔에서 비용 할당 태그 `Component`를 활성화한다(아래 "비용"). 교육용 계정에서는 할 수 없다.
  - 비밀 값 넣기(콘솔이나 CLI): `venfit-customer-a/erp`(시연이면 아래 "벤핏(BE) 연결 값"), `central`, `web-search`, `slack`
  - VPN 터널 확인: VPC 콘솔 → Site-to-Site VPN 연결에서 터널이 UP인지 본다(근무시간에만, 시연 EC2가 켜져 있을 때).
- 1/15(금) 16시에 `phase`를 2로 바꿔 apply한다(아래 "1/15 주차 전환"). 1/23에 전체 삭제한다.
- 모든 변수 설명은 `terraform.tfvars.example`과 `variables.tf`에 있다.

## 네임스페이스와 서비스 계정 (아키텍처 v2.0)

네임스페이스는 바깥으로 나가는 통신 규칙이 같은 것끼리 묶는다. 앱 배포 설정은 아래 이름을 그대로 쓴다(`terraform output namespaces`, `irsa_role_arns`, `secret_reader_role_arns`).

| 네임스페이스 | 워크로드 | 서비스 계정 → AWS 권한 | 비밀 값(secret-reader) |
|---|---|---|---|
| `venfit-app` | 웹·백엔드, 동기화 작업, 이벤트 처리기, 스케줄러 | `backend`·`event-handler`·`scheduler` → SQS, S3 documents, audit(쓰기만), Bedrock 임베딩(Titan V2만) / `mirror` → S3 mirror | `central`, DB 관리자 비밀 값, `db-endpoints`, `valkey`, `neo4j-auth`, `agent-db`(DB 안에 계정을 만들 때), `backend-oidc`(로그인 클라이언트), `backend-session`(세션 암호화 키) |
| `venfit-erp` | ERP 어댑터 | 없음 | `erp` |
| `venfit-agent` | 에이전트, Valkey | `agent` → Bedrock | `valkey`(Valkey 비밀번호), `agent-db`(체크포인트 전용 DB 계정), `phoenix-api-key`(추적을 보내는 키) |
| `venfit-crawl` | 웹 탐색 | 없음 | `web-search` |
| `observability` | Fluent Bit, Elasticsearch·Kibana(ECK), Grafana, Phoenix, Falco, Trivy Operator | `elasticsearch` → S3 es-snapshots / `grafana` → CloudWatch 지표 읽기 | `slack`, `grafana-admin`, `phoenix`(Phoenix DB 계정·로그인 비밀 값), `grafana-db`(읽기 전용 DB 계정) |
| `cicd` | Jenkins | `jenkins-push` → 앱 ECR 푸시, S3 sbom(쓰기만) | `github-deploy`(venfit-deploy PR을 올리는 GitHub 앱 키) |

- v2.0 그림의 "관측" 네임스페이스는 쿠버네티스 이름 규칙(영문 소문자) 때문에 `observability`로 쓴다.
- **비밀 값은 네임스페이스마다 자기 것만 읽는다.** External Secrets 컨트롤러에는 AWS 권한이 없다. 네임스페이스마다 서비스 계정 `secret-reader`(역할 주석 `eks.amazonaws.com/role-arn`)와 `SecretStore`를 만든다.
  ```yaml
  apiVersion: external-secrets.io/v1
  kind: SecretStore
  metadata:
    name: aws
    namespace: venfit-erp
  spec:
    provider:
      aws:
        service: SecretsManager
        region: ap-northeast-2
        auth:
          jwt:
            serviceAccountRef:
              name: secret-reader
  ```
  `ClusterSecretStore`는 쓰지 않는다.
- **네트워크 정책:** VPC CNI의 네트워크 정책 기능을 켰다. 정책(`NetworkPolicy`)은 앱 배포 설정에서 만든다. 기준: 네임스페이스마다 기본 거부, 온프레미스 대역(`onprem_cidr`)으로는 `venfit-erp`만, `venfit-crawl`은 VPC 내부·온프레미스·메타데이터 주소(169.254.169.254) 차단.
- 앱 로그는 CloudWatch가 아니라 클러스터 안 Elasticsearch(ECK 3노드, 영역마다 1, 30일)에 둔다. 스냅샷은 S3 `es-snapshots`(30일). ES는 업체 검색(BM25 + 벡터)도 맡고, 원본은 Aurora라 다시 만들 수 있는 사본이다. ECK 오퍼레이터는 이 레포(`eks_addons.tf`, `elastic-system`), Elasticsearch·Kibana는 venfit-deploy가 배포한다. CloudWatch에는 AWS 로그(VPC 흐름 로그, EKS 제어부, CloudTrail)만 쌓는다.
- Phoenix 추적 기록은 Aurora 안 별도 DB `phoenix`에 둔다. DB와 계정은 아래 "앱 팀에 전달할 것"의 SQL로 만들고, 표는 Phoenix가 뜰 때 만든다. 추적은 에이전트가 Phoenix로 바로 보낸다(OTel Collector 없음).

#### 에이전트가 읽을 수 있는 것 (작업 지시 v11)

에이전트에는 사용자 토큰을 주지 않는다. 백엔드는 `taskRunId`만 넘기고, 에이전트는 도구 API를 부를 때 자기 서비스 계정 토큰과 `X-Run-Id`를 보낸다(설정은 venfit-deploy).

| 역할 | 권한 | 사용자 토큰·백엔드 비밀 값 |
|---|---|---|
| `venfit-customer-a-agent` (에이전트 파드) | Bedrock 호출만 | 없음 |
| `venfit-customer-a-secret-reader-agent` (External Secrets) | `valkey`, `agent-db`, `phoenix-api-key` 읽기만 | 없음 |

- 서비스 계정 토큰은 kubelet이 만들고 바꾸므로 Secrets Manager에 자리를 두지 않는다. 신호를 보낼 때 쓰는 중앙 고객사 키는 `venfit-customer-a/central`에 이미 있고 `venfit-app`만 읽는다.
- **Valkey는 백엔드와 에이전트가 같은 비밀번호로 쓴다.** 백엔드가 사용자 토큰이나 로그인 세션을 Valkey에 넣으면 에이전트도 읽을 수 있다. 넣지 않는다. 꼭 넣어야 하면 먼저 Valkey 계정(ACL)을 나눈다.

## 배포 흐름과 클러스터 도구

- 앱: GitHub → Jenkins(EKS `cicd`) → ECR → Argo CD(EKS `argocd`, GitOps) → EKS
- Argo CD가 지켜보는 배포 레포는 [venfit-deploy](https://github.com/refactory-lgcns6th/venfit-deploy)(공개)다. 앱 배포 설정, 네임스페이스, 서비스 계정(IRSA 역할 주석), `SecretStore`를 거기에 둔다. Jenkins는 빌드 뒤 그 레포에 이미지 다이제스트를 바꾸는 PR을 올리고, 사람이 병합한다([docs/ci-build.md](docs/ci-build.md) "배포 기록").
- Jenkins 컨트롤러는 executor 0으로 두고, 빌드는 kubernetes 플러그인이 필요할 때 에이전트 파드로 띄운다. 에이전트 서비스 계정 `cicd:jenkins-push`는 벤핏 앱 ECR 저장소에만 푸시할 수 있다(장기 액세스 키 없음, IRSA).
  - **동시 빌드는 1개**(`agent.containerCap = 1`). 노드 메모리를 지키려는 것이다.
  - 컨트롤러·에이전트 모두 PriorityClass `venfit-platform`. 업무 파드(라벨 `venfit.io/tier: business`)가 있는 노드는 가능하면 피한다(podAntiAffinity).
  - 컨트롤러 데이터는 gp3 10Gi 볼륨. **EBS 볼륨은 처음 만든 영역에 묶이므로 컨트롤러는 그 영역 노드에만 뜬다.** 그 영역이 멈추면 Jenkins도 멈춘다(업무 서비스에는 영향 없음).
  - AWS를 쓰는 1/12부터 자동 CI가 돈다. 그 전에는 각자 노트북에서 빌드·E2E를 한다.
- Argo CD도 PriorityClass `venfit-platform`(`global.priorityClassName`).
- 이미지는 Jenkins 파드 틀 두 개로 만든다. `venfit-build`(AWS 권한 없음: Semgrep, Trivy, BuildKit rootless 빌드, 게이트)가 이미지 파일을 만들고, `venfit-push`(IRSA `jenkins-push`만)가 ECR에 올려 다이제스트를 남긴다. Jenkinsfile 예시와 결정 이유는 [docs/ci-build.md](docs/ci-build.md).
- Argo CD·Jenkins 화면은 ClusterIP라 밖에서 바로 열 수 없다. `kubectl port-forward`로 연다.
  ```
  kubectl -n argocd port-forward svc/argo-cd-argocd-server 8080:80
  kubectl -n cicd port-forward svc/jenkins 8081:8080
  ```
- Jenkinsfile, Argo CD 로그인·앱 등록은 이 레포 범위 밖이다.

### 관측 화면 보기 (Grafana·Kibana·Phoenix, 팀원)

클러스터를 만든 사람은 관리자다. 다른 팀원에게는 `observability` 네임스페이스의 port-forward만 연다. 비밀 값, 로그, `exec`, 다른 네임스페이스는 볼 수 없다.

인프라 담당이 할 일
1. 팀원의 IAM 사용자 ARN을 `eks_viewer_principal_arns`에, 공인 IP를 `eks_public_endpoint_cidrs`에 넣고, 그 tfvars가 있는 PC에서 `make precheck-apply`로 apply한다. ARN에는 계정 번호가 있으니 실제 tfvars에만 쓴다.
   - apply하는 사람 자신의 ARN은 넣지 않는다. 이미 관리자로 등록돼 있어 apply가 실패한다.
2. 팀원의 IAM 사용자에 `eks:DescribeCluster`를 준다. `update-kubeconfig`가 이 권한만 쓴다.
   ```json
   {"Version": "2012-10-17", "Statement": [{"Effect": "Allow", "Action": "eks:DescribeCluster",
     "Resource": "arn:aws:eks:ap-northeast-2:<계정 번호>:cluster/venfit-customer-a"}]}
   ```
3. 화면 계정을 알려 준다. 팀원은 비밀 값을 읽을 수 없다. 공용 관리자 비밀번호를 나누지 말고 화면마다 보기 전용 계정을 만든다. Grafana는 영구 저장이 없어, 화면에서 만든 계정이 파드가 다시 뜰 때(노드가 꺼지는 매일 저녁 포함) 사라진다. 오래 쓰려면 계정을 자동으로 만드는 방법을 따로 정해야 한다.

팀원이 할 일
1. 자기 IAM 사용자 ARN(`aws sts get-caller-identity`)과 공인 IP(https://checkip.amazonaws.com)를 인프라 담당에게 알린다. 공개 채널에는 올리지 않는다. IP가 바뀌면 다시 알린다.
2. 접속 설정을 받고 화면을 연다(평일 09~18시, 노드가 켜져 있을 때).
   ```
   aws eks update-kubeconfig --name venfit-customer-a --region ap-northeast-2
   kubectl -n observability port-forward svc/grafana 3000:80
   ```
   Kibana와 Phoenix 명령은 venfit-deploy README에 있다.

## LLM (Bedrock, 아키텍처 v2.0)

- **결정(2026-12-23): LLM은 Claude Haiku 5.5, 장애 때 대체 모델은 GPT-6 Luna, 임베딩은 Titan Text Embeddings V2(1024차원)를 쓴다.** 상위 모델(Sonnet 5.5)은 쓰지 않는다. 모델을 바꿀 때 코드는 고치지 않고 변수만 바꾼다.
- **임베딩:** Titan V2는 서울 리전 안에서만 부를 수 있고 global 프로필이 없다. 그래서 `bedrock_model_ids`에 넣지 않고 `bedrock_embedding_model_id`에 따로 둔다. 앱은 `terraform output bedrock_embedding_model` 값으로 `InvokeModel`을 부른다(`Converse`는 안 된다). 기본 차원이 바뀌어도 어긋나지 않게 요청에 `"dimensions": 1024`를 적는다.
- **중앙과 같은 모델·차원이어야 한다.** 중앙이 만든 정의 벡터와 비교하기 때문이다. 한쪽만 바꾸면 검색 결과가 틀어지고, 바꾸면 벡터를 모두 다시 만들어야 한다.
- LLM은 에이전트 역할만, 임베딩은 에이전트와 백엔드 역할이 부를 수 있다. 아래 변수에 넣은 모델만 IAM에서 허용한다(허용 안 한 모델은 거부).

| 변수 | 무엇 | 기본 |
|---|---|---|
| `bedrock_inference_mode` | `global`: Global 교차 리전 추론 프로필로 부른다. `regional`: 서울 리전 안에서만 처리한다(국내 처리, 기능명세서 SYS-12) | `"global"` |
| `bedrock_model_ids` | 부를 LLM | `["anthropic.claude-haiku-5-5"]` |
| `bedrock_embedding_model_id` | 임베딩 모델(서울 리전 안 호출) | `"amazon.titan-embed-text-v2:0"` |
| `bedrock_fallback_model_ids` | 장애 때 쓸 대체 모델(기능명세서 SYS-10). 미리 검증한 모델만 넣는다. 허용 목록에 합쳐진다 | `["openai.gpt-6-luna"]` |
| `enable_bedrock_app_profiles` | 모델마다 애플리케이션 추론 프로필(태그 `Component = bedrock`, `Model = <ID>`) | `true` |

- **`global`(기본):** 서울에서 Haiku 5.5는 Global 프로필(`global.anthropic.claude-haiku-5-5`)로만 부를 수 있어 요청이 해외 리전에서 처리될 수 있다(AWS 모델 카드: 서울 In-Region·Geo 미지원, Global 지원, 2026-12-17 확인). 호출은 고객사 계정 안에서 하고, Bedrock은 입력을 저장하거나 학습에 쓰지 않는다.
- **결정(2026-12-17): 이 프로젝트는 Haiku 5.5를 쓰므로 `global`로 간다.** `regional`은 국내 처리가 필요한 고객사를 위해 선택지로만 남긴다.
- **`regional`(국내 처리):** 서울 리전 안 기반 모델 ARN만 허용하고 다른 리전으로 나가는 프로필은 허용하지 않는다.
  - **Haiku 5.5는 서울 리전 안 호출이 안 된다.** `regional`로 바꾸면 `bedrock_model_ids`도 서울 리전 안 호출을 지원하는 모델로 바꿔야 한다.
  - AWS 모델별 리전 표에 서울 리전 안 지원으로 나오는 Claude 모델은 Sonnet 5·Opus 5뿐이다. 그런데 같은 모델 카드의 엔드포인트 표는 "N/A"라 쓰게 되면 **계정에서 실제 호출로 먼저 확인한다**(이번 사전 점검 범위 밖).
  - 예: `bedrock_inference_mode = "regional"`, `bedrock_model_ids = ["anthropic.claude-sonnet-5"]`
- **대체 모델 GPT-6 Luna:** 서울에서는 `global.openai.gpt-6-luna`로만 부를 수 있다([모델 카드](https://docs.aws.amazon.com/bedrock/latest/userguide/model-card-openai-gpt-6-luna.html)). OpenAI API가 아니라 Bedrock으로 부르므로 OpenAI 키는 쓰지 않는다. 앱은 Haiku와 같은 `Converse`로 부른다(애플리케이션 추론 프로필은 `Converse`·`InvokeModel`에서만 된다).
- 대체 모델은 같은 모드로 부를 수 있는 모델만 넣는다. `regional`로 바꾸면 Luna도 서울 리전 안 호출이 안 되므로 `bedrock_fallback_model_ids`도 함께 바꾼다.
- 애플리케이션 추론 프로필을 만드는 권한(`bedrock:CreateInferenceProfile`, `bedrock:TagResource`)은 인프라 apply 역할(bootstrap, AdministratorAccess)에 들어 있다. 교육용 계정에서 apply 하는 사람의 권한이 좁으면 `docs/required-permissions.md`에 적어 요청한다.
- **비용 구분:** 앱은 모델 ID 대신 `terraform output bedrock_app_profile_arns`의 ARN을 `modelId`로 넘긴다. 그래야 Cost Explorer에서 모델별 비용이 태그로 나뉜다.
- **확인 필요:** Global 프로필을 복사한 애플리케이션 추론 프로필을 부를 때 필요한 IAM 예시가 AWS 문서에 없다. 지금은 프로필 ARN과 기반 모델(프로필 조건)을 함께 허용했다. 계정 연결 뒤 실제 호출로 확인한다.
- 모델 실험은 로컬에서 하고, AWS에서는 통합 테스트·시연·비용 측정만 한다. Bedrock 콘솔에서 쓸 모델의 사용 신청(Model access)을 먼저 한다.

## 보안 · 복구 · 보존 (아키텍처 v2.2)

| 구성 | 하는 일 | 변수 |
|---|---|---|
| CloudTrail | 다중 리전 트레일, 관리 이벤트만. S3(`venfit-customer-a-cloudtrail-<계정>`, 1년)에 보관하고 CloudWatch Logs(`/venfit-customer-a/cloudtrail`, 30일)에도 보낸다. 로그 파일 무결성 검증 켬 | `enable_cloudtrail`, `cloudtrail_s3_retention_days` |
| GuardDuty | 위협 탐지. 보호 기능은 계정 기본값을 따른다 | `enable_guardduty` |
| AWS Backup | Aurora 클러스터를 평일 12:00(KST)에 백업, 7일 보관. 보관소 잠금(거버넌스 모드)으로 보관 기간 안에는 지울 수 없다 | `enable_backup`, `backup_retention_days` |
| VPC 흐름 로그 | 모든 트래픽, 10분 단위 → CloudWatch Logs(30일) | `enable_flow_logs` |
| EKS 제어부 로그 | audit·api·authenticator → CloudWatch Logs(30일) | `log_retention_days` |

- CloudTrail, 흐름 로그, Backup은 서비스용 IAM 역할을 만든다. 역할을 만들 수 없는 계정이면 해당 `enable_*`를 `false`로 둔다.
- 계정에 탐지기나 조직 트레일이 이미 있으면 GuardDuty는 끄고, CloudTrail은 중복 비용(두 번째 트레일의 관리 이벤트는 유료)을 확인한다.
- AWS 이벤트 알림: GuardDuty 탐지(`guardduty_alert_min_severity`, 기본 7 = 높음 이상)와 Backup 작업 실패·중단·만료를 EventBridge가 Slack 수신 웹훅으로 바로 보낸다(`alerts.tf`, Lambda·SNS 없음). 웹훅 주소는 `envs/<환경>.tfvars`의 `aws_alert_slack_webhook_url`에만 둔다.
- CloudTrail 보안 경보: CloudTrail 로그 그룹에서 아래 4가지를 5분 단위로 찾아 CloudWatch 경보를 울리고, 같은 웹훅으로 보낸다(`alerts.tf`). 기록이 로그 그룹에 들어온 뒤라 실제 일보다 몇 분 늦다. Slack에는 무슨 일인지만 가고, 누가 했는지는 로그 그룹에서 본다. 요금은 많아야 월 1.6 USD(지표 4개, 경보 4개)다.
  - `root` 루트 계정 사용, `iam` IAM 권한·사용자·키 변경, `audit` 감사 기록·탐지·백업 보호 해제 시도, `login` 콘솔 로그인 5분 안에 3번 이상 실패
  - Terraform apply·destroy는 IAM을 바꾸므로 `iam`이 울리는 것이 정상이다. 지울 때는 보관소 잠금도 풀어 `audit`도 울린다.
  - 이미 울린 상태에서 같은 일이 이어지면 새 메시지는 오지 않는다. 5분 동안 없다가 다시 생기면 온다.
- Falco 경보: 경고 등급 이상을 venfit-deploy의 Falcosidekick이 비밀 값 `slack`(JSON 키 `webhook-url`)의 주소로 보낸다.
- 배포 알림: Argo CD 알림 컨트롤러가 배포 완료·동기화 실패·Degraded를 Slack 채널 `argocd_slack_channel`로 보낸다. 봇 토큰(`chat:write`)은 비밀 값 `slack-deploy`의 JSON 키 `slack-token`, venfit-deploy가 `argocd` 네임스페이스로 가져온다.
- 앱 경보(오류율 등)는 아직 없다. Grafana 경보 규칙을 만들 때 비밀 값 `slack`을 같이 쓴다(venfit-deploy).
- 하지 않는 것: Network Firewall, WAF(입구가 내부 ALB), SIEM.

보존 기간 (요구사항 NFR-RET-001·ISO-001의 가정값):

| 무엇 | 기간 | 어디서 정하나 |
|---|---|---|
| 운영 로그: CloudWatch Logs(흐름 로그, EKS 제어부, CloudTrail 사본), 앱 로그(Elasticsearch) | 30일 | `log_retention_days`, ES 수명 주기(venfit-deploy), 스냅샷 `es_snapshot_retention_days` |
| 감사·보안 로그: CloudTrail S3, 앱 감사 로그 S3(`audit`) | 1년 | `cloudtrail_s3_retention_days`, `audit_retention_days` |
| Aurora 자동 백업(시점 복구) | 7일 | `aurora.tf`, AWS Backup은 `backup_retention_days` |

- 감사·보안 로그 버킷은 버킷 정책으로 **앱 역할(IRSA 역할 전부)의 삭제·수명 주기·버킷 정책 변경을 명시적으로 거부**한다. 지우는 것은 수명 주기(1년)뿐이다.
- 복구 목표: RTO 4시간, RPO 1시간. Aurora는 연속 백업으로 시점 복구가 되므로 RPO 1시간을 맞춘다. 영역 장애는 reader 승격(30초 안팎)으로 넘긴다. 데이터 손상 복구(새 클러스터로 시점 복구 → 앱 연결 주소 변경)는 사람이 한다.

나중 작업(이 레포에서 하지 않음): 쿠버네티스 NetworkPolicy. 외부로는 공공데이터포털(국세청 사업자 조회)만 열고, 온프레미스 대역(`onprem_cidr`)은 ERP 어댑터(`venfit-erp`)만 나가게 한다. VPC CNI의 NetworkPolicy 기능은 이미 켜 두었다.

## 온프레미스 연결 (Site-to-Site VPN)

- 고객사 ERP와 회사 SSO는 온프레미스에 있고, 가상 프라이빗 게이트웨이 + Site-to-Site VPN(정적 경로)으로 연결한다. 프라이빗 라우팅 테이블에 경로가 전파된다.
- 실제 고객사: `customer_gateway_ip`에 고객사 VPN 장비 공인 IP를 넣고 `enable_demo_onprem = false`.
- **VPN 사전 공유 키는 AWS가 만들고 Secrets Manager `venfit-customer-a/vpn`에 넣는다. 이 키는 Terraform state에도 평문으로 남는다.** state 버킷 접근 권한을 좁게 유지한다.

### 시연: 시연용 VPC의 EC2가 고객사 전산실 (아키텍처 v2.2)

같은 계정에 만든 시연용 VPC(`onprem_cidr`, 기본 10.40.0.0/16)가 온프레미스 역할을 한다. EC2 1대(`demo_instance_type`, 기본 t3.medium(작업 지시 v9), 2 vCPU·4 GiB, Ubuntu 24.04, 디스크 gp3 40GB)에 네 가지를 docker compose로 올린다.

- strongSwan: 회사 VPN 장비. EIP가 회사 VPN 장비의 고정 공인 IP 역할을 한다.
- 가상 고객사 ERP 2종: 도담(`dodam`), VDF(`vdf`). **벤핏 하나가 ERP 연동 설정만 바꿔 도담과 VDF를 차례로 시험한다**(벤핏을 두 번 설치하지 않는다).
  - `demo_erp_images`에 이미지를 넣은 회사는 그 이미지를 `demo_erp_ports` 포트로 띄운다.
  - 비워 둔 회사는 [venfit-mock-erp](https://github.com/refactory-lgcns6th/venfit-mock-erp) `mock_companies`(`demo_erp_git_ref` 커밋)에서 그 회사 서비스만 빌드해 띄운다(`demo_erp_seed_data = true`면 시연 데이터 포함).
- Keycloak: 회사 SSO (`keycloak_image`, 기본 26.8.2, `start-dev`). realm `venfit-demo`는 [sso](https://github.com/refactory-lgcns6th/sso) 레포의 `realm-venfit-demo.json`(`demo_realm_git_ref` 커밋)을 처음 뜰 때 가져온다.
- 메일 서버: 회사 메일 (`mail_server_image`, 기본 Mailpit v1.35.1). SMTP 1025, 조회 API·웹 화면 8025. 견적 메일은 ERP 어댑터가 VPN 너머 이 서버로 보낸다(SES 없음).

```
EKS(ERP 어댑터) → 가상 프라이빗 게이트웨이 → Site-to-Site VPN → 시연 EC2 (도담 ERP 8201, VDF ERP 8101, 메일 1025·8025)
EKS(백엔드) → 같은 VPN → 시연 EC2의 Keycloak 8443 (HTTPS, 로그인·토큰 교환)
팀원 노트북 → SSM 포트 포워딩 → 시연 EC2 → VPN → 내부 ALB · Keycloak
```

- 첫 부팅 때 Secrets Manager에서 터널 정보(`venfit-customer-a/vpn`)와 시연용 값(`venfit-customer-a/demo-onprem`)을 읽어 설정한다. ERP를 빌드하면 10분쯤 걸린다. 설치 로그: `/var/log/venfit-demo-onprem.log`
- `venfit-demo-onprem` 비밀 값: Keycloak 관리자 비밀번호(`keycloak_admin_password`). Terraform이 만들고 출력하지 않는다(state에는 남는다).
- ERP는 API 키 대신 **시연 Keycloak이 발급한 토큰**을 확인한다. 발급자는 `https://keycloak.demo.internal:8443/realms/venfit-demo`이고, 공개 키는 시연 EC2 안의 도커 네트워크(`venfit-demo`)에서 `http://keycloak:8080`으로 받는다. 그래서 ERP에는 사설 인증서를 넣지 않는다. Keycloak이 아직 안 떴으면 ERP 연동 API는 502로 답한다(직원용 화면은 된다).
- VDF ERP는 같은 네트워크의 메일 서버(`mail:1025`, `mail:8025`)로 메일을 보내고 받는다. ERP 컨테이너의 시간대는 `Asia/Seoul`이다. 이미지 방식 ERP에도 같은 값을 환경 변수로 넘긴다.
- 밤에 꺼졌다 켜지면 `venfit-demo.service`가 모두 다시 올린다. 메일 서버는 영구 저장을 두지 않아 껐다 켜면 받은 메일이 비워진다.
- 보안 그룹: 터널 주소 2개의 IPsec(UDP 500·4500, ESP), 벤핏 VPC 대역(`vpc_cidr`)에서 오는 도담·VDF ERP API와 메일(SMTP·API), **프라이빗 서브넷 3개**에서 오는 Keycloak 8443만 받는다. Keycloak의 HTTP 8080은 컨테이너 밖으로 열지 않는다. SSH 없음. 직원용 ERP 화면(8200·8100)은 열지 않고 SSM 포트 포워딩으로 본다.
- 인스턴스 역할: `AmazonSSMManagedInstanceCore`(SSM 포트 포워딩), 비밀 값 `vpn`·`demo-onprem`·`demo-keycloak-tls`·`backend-oidc` 읽기만.
- EC2에서 strongSwan을 내리면(`sudo systemctl stop strongswan-starter`) ERP·메일 호출이 바로 막힌다. "고객사가 VPN을 끊으면 차단" 장면에 쓴다.
- ERP 버전·이미지, Keycloak·메일 서버 이미지, realm 커밋을 바꾸면 시연 EC2가 새로 만들어진다(데이터도 처음부터). EIP는 그대로라 VPN 설정은 바뀌지 않는다.

#### 벤핏(BE) 연결 값

`terraform output demo_onprem_endpoints`에 주소가 모두 나온다(사설 IP라 중지했다 켜도 바뀌지 않는다).

- ERP 연동 설정(비밀 값 `venfit-customer-a/erp`): 도담 `http://<IP>:8201/erp` 또는 VDF `http://<IP>:8101/api` 중 시험할 쪽. API 키는 없다. 백엔드가 Keycloak에서 ERP용으로 교환한 토큰을 보낸다.
- 메일(SMTP): `<IP>:1025`. 받은 메일은 `http://<IP>:8025`(조회 API·웹 화면)에서 본다.
- Keycloak: `https://keycloak.demo.internal:8443/realms/venfit-demo`. 백엔드만 직접 부른다(로그인 코드 → 토큰, 공개 키, 토큰 교환). ERP와 메일은 지금처럼 ERP 어댑터만 부른다.
  - 이름은 CoreDNS가 `10.40.0.10`(고정)으로 풀어 준다. EKS 애드온 설정값(`eks.tf`의 `coredns_corefile`)에 있어 노드가 다시 뜨거나 애드온을 올려도 남는다. Route 53 사설 영역은 만들지 않는다.
  - 클라이언트 비밀 값: `venfit-customer-a/backend-oidc`(`client_secret`, `svc_erp_vdf_read_client_secret`, `svc_erp_dodam_read_client_secret`). `venfit-app`의 `secret-reader`만 읽는다. 시연이면 Terraform이 만들고, 실제 고객사는 회사 IdP가 준 값을 사람이 넣는다.
  - 세션 암호화 키: `venfit-customer-a/backend-session`의 `session_encryption_key`(Base64로 적은 32바이트). 백엔드 환경 변수 `SESSION_ENCRYPTION_KEY`에 넣는다. `venfit-app`의 `secret-reader`만 읽고, 실제 고객사도 Terraform이 만든다. 바꾸면 모두 다시 로그인한다. 바꿀 때는 `terraform apply -var-file=envs/edu.tfvars -replace=random_bytes.backend_session`을 돌리고, Secret이 새 값으로 바뀐 뒤(길면 1시간) 백엔드 파드를 다시 띄운다.

#### 시연 Keycloak 인증서 (사설 CA `venfit-demo-ca`)

apply 뒤 한 번 돌린다. CA와 서버 인증서(이름 `keycloak.demo.internal`, 90일)를 만들어 `venfit-customer-a/demo-keycloak-tls`에 넣는다.

```
AWS_PROFILE=<프로필> make precheck-demo-tls ENV=edu
```

- **CA 개인 키와 서버 개인 키는 이 비밀 값과 시연 EC2에만 있다.** state와 저장소에는 없다.
- 값이 들어오기 전에는 Keycloak이 뜨지 않는다. 시연 EC2의 `venfit-keycloak.service`가 30초마다 다시 확인한다(기록: `journalctl -u venfit-keycloak`).
- 공개 인증서 `precheck-results/<환경>/venfit-demo-ca.crt`를 venfit-deploy `apps/backend/venfit-demo-ca.crt`에 넣어 PR로 올린다. 백엔드가 이 CA를 믿는다.
- 다시 만들려면 `RENEW=1`을 앞에 붙이고, 시연 EC2에서 `sudo systemctl restart venfit-keycloak`을 한 뒤 공개 인증서도 바꾼다.

#### 벤핏 화면 HTTPS

웹 앱 Ingress(venfit-deploy)에 아래 주석을 넣으면 내부 ALB가 443으로만 열리고, 온프레미스 대역에서 온 요청만 받는다. ARN은 `terraform output -raw web_certificate_arn`이다.

```yaml
alb.ingress.kubernetes.io/scheme: internal
alb.ingress.kubernetes.io/target-type: ip
alb.ingress.kubernetes.io/listen-ports: '[{"HTTPS": 443}]'
alb.ingress.kubernetes.io/certificate-arn: <web_certificate_arn>
alb.ingress.kubernetes.io/inbound-cidrs: 10.40.0.0/16 # onprem_cidr
```

사전 점검용 테스트 앱(`precheck/`)은 그대로 HTTP 80을 쓴다.

#### 팀원 접속: SSM 포트 포워딩

준비: AWS CLI와 [Session Manager 플러그인](https://docs.aws.amazon.com/systems-manager/latest/userguide/session-manager-working-with-install-plugin.html)을 설치하고, IAM 사용자에게 `ssm:StartSession` 권한이 있어야 한다. 시연 EC2가 켜진 근무시간에만 된다.

노트북 준비(벤핏에 로그인하는 사람): 로그인 화면은 브라우저가 `keycloak.demo.internal`로 직접 연다. 그래서 hosts 파일(관리자 권한, `C:\Windows\System32\drivers\etc\hosts`)에 `127.0.0.1 keycloak.demo.internal`을 넣고 아래 8443 포워딩을 켜 둔다. 공개 인증서를 넣지 않은 브라우저에서는 경고가 나온다.

```
$ID = terraform output -raw demo_onprem_instance_id

# 벤핏 화면: 내부 ALB (ALB 이름은 앱 Ingress가 만든 뒤 EC2 콘솔 → 로드 밸런서에서 확인). https://localhost:8000, 자체 서명이라 브라우저 경고가 나온다
aws ssm start-session --target $ID --document-name AWS-StartPortForwardingSessionToRemoteHost --parameters "host=<내부 ALB DNS 이름>,portNumber=443,localPortNumber=8000"

# Keycloak 로그인·관리 화면 (시연 EC2 자신의 8443). 아래 "노트북 준비" 뒤 https://keycloak.demo.internal:8443 으로 연다
aws ssm start-session --target $ID --document-name AWS-StartPortForwardingSession --parameters "portNumber=8443,localPortNumber=8443"

# 시연 ERP 직원용 화면: 도담 8200, VDF 8100
aws ssm start-session --target $ID --document-name AWS-StartPortForwardingSession --parameters "portNumber=8200,localPortNumber=8200"

# 시연 메일함(받은 견적 메일): 8025
aws ssm start-session --target $ID --document-name AWS-StartPortForwardingSession --parameters "portNumber=8025,localPortNumber=8025"
```

브라우저에서 `http://localhost:<localPortNumber>`로 연다. 명령 창을 닫으면 연결이 끊긴다.
EC2 셸이 필요하면 `aws ssm start-session --target $ID`.

## 운영 시간

- AWS 사용 기간은 **1/12(화)~1/22(금)**이다. 1/23(토)에 전부 삭제한다. 그 전 개발과 E2E는 각자 노트북에서 docker compose로 한다.
- 노드, Aurora 클러스터, 시연 EC2는 **평일 09:00~18:00(Asia/Seoul)에만** 켠다. 밤·주말에는 노드 0대, Aurora 중지, 시연 EC2 중지.
  - 노드: 평일 08:50 desired 6, 18:00 desired 0 (ASG 예약 조정)
  - Aurora(클러스터 단위)·시연 EC2: 평일 08:40 시작, 18:00 중지 (EventBridge Scheduler)
- EKS 컨트롤 플레인, NAT(1주차 1개, 2주차 3개), ALB, VPN은 1/12~1/22 동안 계속 켜 둔다.
- **시연·리허설 날 늦게 끄기**: `envs/edu.tfvars`에 `work_hours_late_stops = { "2027-01-21" = "20:00" }`처럼 날짜와 중지 시각을 적고 **그 날 전에** apply한다. 그 날짜는 18:00 중지에서 빠지고(정기 중지가 `work_hours_period` 평일의 날짜 목록이 된다) 적은 시각에 노드·Aurora·시연 EC2가 멈춘다. 비우면 매일 18:00. 사용 신청서 v17의 99시간 = 평일 9일 × 9시간(81) + 시연 연장 18시간.
- 이 기간에는 평일 공휴일이 없다. 하루를 통째로 쉬면 아침에 사람이 끈다.
  ```
  aws autoscaling set-desired-capacity --auto-scaling-group-name <ASG 이름> --desired-capacity 0
  aws rds stop-db-cluster --db-cluster-identifier venfit-customer-a-db
  ```
- 중지한 Aurora 클러스터는 7일이 지나면 AWS가 자동으로 다시 켠다. 기간이 11일이라 평일 스케줄이 돌면 문제없다.

### 주차별 구성 (`phase`, 작업 지시 v9)

1주차(1/12~15)는 기능 시험이라 비용을 줄이고, 2주차(1/18~22)는 장애 시험·시연이라 3개 영역 모두 이중화한다. `envs/edu.tfvars`의 `phase` 하나로 함께 바뀐다(`phase.tf`).

| 자원 | `phase = 1` (1주차) | `phase = 2` (2주차) |
|---|---|---|
| 노드 | Spot 6대(t3.large·t3a.large), 영역마다 2대 | 온디맨드 6대(a·c t3a.large, b t3.large), 영역마다 2대 |
| NAT | a 1개. b·c 프라이빗 서브넷도 NAT a로 나간다 | 영역마다 1개(공인 IP도 3개), 각자 NAT로 |
| Aurora | writer(a) + reader(b) | + reader(c) |
| 검색·로그 | Elasticsearch 3노드(영역마다 1, 복제본 1개). venfit-deploy | 같음 |

- `terraform output ha_status`로 주차, NAT 개수, Aurora 인스턴스 영역, 노드 그룹별 대수(합계 6), 노드 서브넷을 확인한다.
- 노드 그룹은 처음부터 두 개다(`spot`, `on_demand`). 구매 방식은 그룹마다 고정이라 **노드 그룹이 다시 만들어지지 않는다.** 대수만 옮긴다. 안 쓰는 그룹도 08:50·18:00 예약을 0으로 남긴다.
- 1→2→1로 바꿔도 남는 인스턴스가 다시 만들어지지 않는다. reader는 영역 키(`b`, `c`)가 주소이고, NAT는 a가 언제나 `[0]`이다. 근거는 `phase.tf` 머리 주석에 있다.

미리 확인 (계정을 받으면, `scripts/precheck/00_preflight.sh`)
- 온디맨드 vCPU 한도 16 이상: 노드 6대 × 2 vCPU = 12 + 시연 EC2 2 = 14. Service Quotas의 "Running On-Demand Standard instances".
- Spot vCPU 한도 12 이상: 노드 6대 × 2. "All Standard Spot Instance Requests".
- EIP 한도(기본 5)가 NAT 3개 + 시연 EC2 1개를 담을 수 있는지(2주차).
- a·b·c마다 Spot과 온디맨드 노드 종류를 하나 이상 띄울 수 있는지. 서울 b 영역에는 t3a.large가 없어 t3.large로 뜬다. t3.large도 없는 영역이 있으면 `azs`에서 그 영역을 d로 바꾼다.

### 1/15 주차 전환 (1/15 금요일 16시, 사람이 apply)

Aurora는 **중지된 클러스터에 인스턴스를 더할 수 없다.** 그래서 켜져 있는 16시에 apply하고, 복제본이 다 뜬 뒤 18시 스케줄로 멈춘다.

1. (낮) apply하는 PC에서 최신 main을 받고 `envs/edu.tfvars`의 `phase`를 2로 바꾼다. tfvars는 커밋하지 않으므로 PR은 없다. `AWS_PROFILE=bootcamp make precheck-apply ENV=edu`를 돌려 plan을 보고, apply 질문에는 `no`를 넣어 멈춘다. 기대하는 plan은 아래와 같다.
   - PC의 공인 IP가 `eks_public_endpoint_cidrs`에 있어야 한다. 없으면 애드온을 읽지 못해 plan이 실패한다.
   - 더해짐: Aurora reader `c`, NAT·EIP·프라이빗 라우팅 테이블·NAT 경로 `[1]`·`[2]`, VPN 경로 전파·S3 엔드포인트 연결 `"b"`·`"c"`
   - 그 자리에서 바뀜: b·c 서브넷의 라우팅 테이블 연결, 라우팅 테이블 a의 이름표, ASG 예약 조정의 desired 값
   - **replace·destroy는 0이어야 한다.** 있으면 apply하지 않는다.
2. 16시에 같은 명령을 다시 돌려 plan을 한 번 더 보고 `yes`를 넣는다. 그다음 복제본이 `available`이 될 때까지 기다린다(보통 10~20분).
   ```
   aws rds describe-db-instances --query "DBInstances[?starts_with(DBInstanceIdentifier,'venfit-customer-a-')].[DBInstanceIdentifier,Engine,AvailabilityZone,DBInstanceStatus]" --output table
   ```
3. 확인 목록
   - Aurora 인스턴스 3개(a·b·c)가 모두 available인지 본다(위 명령).
   - NAT 3개가 있는지 본다: `aws ec2 describe-nat-gateways --filter Name=tag:Project,Values=venfit Name=state,Values=available --query "NatGateways[].[SubnetId,State]"`
   - b·c 서브넷이 각자 NAT로 나가는지 본다: `aws ec2 describe-route-tables --filter Name=tag:Project,Values=venfit --query "RouteTables[].[Tags[?Key=='Name']|[0].Value,Routes[?DestinationCidrBlock=='0.0.0.0/0'].NatGatewayId|[0]]"`. 프라이빗 라우팅 테이블 3개가 서로 다른 NAT를 가리켜야 한다.
   - 온디맨드 노드 6대를 확인한다. 모듈이 노드 그룹의 desired 변경을 무시하므로 apply만으로는 노드가 바뀌지 않는다. 그 자리에서 보려면 사람이 두 ASG 대수를 옮긴다(`terraform output node_asg_names`).
     ```
     aws autoscaling set-desired-capacity --auto-scaling-group-name <on_demand ASG> --desired-capacity 6
     aws autoscaling set-desired-capacity --auto-scaling-group-name <spot ASG> --desired-capacity 0
     ```
     옮기지 않으면 1/18(월) 08:50 예약이 온디맨드 6대·Spot 0대로 맞춘다. 확인은 `kubectl get nodes -L eks.amazonaws.com/capacityType,topology.kubernetes.io/zone`로 한다.
4. 18시 중지 확인: 노드 0대, Aurora 클러스터 `stopped`, 시연 EC2 `stopped`.
5. 문제가 생기면 `envs/edu.tfvars`를 `phase = 1`로 되돌리고 같은 명령으로 apply한다. 이때도 클러스터가 켜져 있어야 인스턴스를 뺄 수 있다(평일 09~18시 안에 한다). a의 인스턴스와 NAT는 그대로 남는다.

### 장애 전환 시험 (1/12~1/16 중, 사람이 실행)

1. 한 영역(예: a)의 노드 2대를 비운다: `kubectl drain <노드> --ignore-daemonsets --delete-emptydir-data`
2. Aurora writer를 reader로 넘긴다: `aws rds failover-db-cluster --db-cluster-identifier venfit-customer-a-db` (30초 안팎에 화면이 이어지는지 본다)
3. 남은 두 영역만으로 화면과 에이전트가 도는지 확인한 뒤 `kubectl uncordon <노드>`.
4. 걸린 시간(파드 재배치, DB 전환)을 적어 둔다. 복구 목표는 RTO 4시간, RPO 1시간이다.

### 앱 팀에 전달할 것

- **DB 주소 두 개(Aurora).** 비밀 값 `venfit-customer-a/db-endpoints`의 `host_writer`, `host_reader`(비밀번호는 RDS 관리 비밀 값).
  - 쓰기·트랜잭션은 writer 주소를 쓴다. 읽기 전용 조회(목록, 대시보드, 보고서)는 reader 주소를 쓴다. Spring은 `@Transactional(readOnly = true)`로 나눈다. 1단계(1/12)는 writer 주소만 써도 된다.
  - writer가 바뀔 때 몇 초 동안 연결이 끊긴다. 재연결·재시도를 넣고 JVM DNS 캐시 TTL을 짧게(예: 5초) 둔다.
- **에이전트 체크포인트 DB 계정.** 비밀 값 `venfit-customer-a/agent-db`(JSON `username`, `password`, `host`, `port`, `dbname`, `schema`). 에이전트는 DB 관리자 계정을 쓰지 않는다.
  - Terraform은 비밀 값만 만든다. DB 안의 계정과 스키마는 DB 관리자 계정으로 한 번 만든다(백엔드 마이그레이션에 넣을지 백엔드와 정한다). 비밀번호를 SQL 파일에 적어 커밋하지 않는다.
    ```sql
    CREATE ROLE venfit_agent LOGIN PASSWORD '<agent-db의 password>';
    CREATE SCHEMA agent_checkpoint;
    GRANT USAGE, CREATE ON SCHEMA agent_checkpoint TO venfit_agent;
    ALTER ROLE venfit_agent SET search_path = agent_checkpoint;
    ```
  - `PostgresSaver`는 테이블을 `search_path`의 스키마에 만든다. 처음 한 번 `setup()`을 부른다. 연결을 직접 만들면 `autocommit=True`, `row_factory=dict_row`가 필요하다([문서](https://github.com/langchain-ai/langgraph/blob/main/libs/checkpoint-postgres/README.md)). 접속에는 `sslmode=require`를 쓴다.
  - 네트워크 정책(에이전트 파드 → DB 서브넷 5432)과 ExternalSecret `agent-db`는 venfit-deploy에 있다.
- **Phoenix와 Grafana의 DB 계정.** 비밀 값 `phoenix`, `grafana-db`의 비밀번호로 한 번 만든다. 비밀번호를 SQL 파일에 적어 커밋하지 않는다.
  - Phoenix는 업무 DB와 나눈 DB `phoenix`를 쓴다. DB 관리자 계정으로 실행한다. `CREATE DATABASE`는 트랜잭션 밖에서 실행한다.
    ```sql
    CREATE ROLE venfit_phoenix LOGIN PASSWORD '<phoenix의 db_password>';
    GRANT venfit_phoenix TO venfit_admin;
    CREATE DATABASE phoenix OWNER venfit_phoenix;
    REVOKE CONNECT ON DATABASE phoenix FROM PUBLIC;
    ```
  - Grafana는 `venfit` DB에서 업무 DB를 설치한 뒤 만든다. `llm_usage` 전체에 SELECT를 주지 않는다. `output`, `input_ref`, `fields_used`, `input_hash`에는 모델이 만든 내용이나 원문 참조가 있을 수 있어 뺐다.
    ```sql
    CREATE ROLE venfit_grafana_ro LOGIN PASSWORD '<grafana-db의 password>';
    GRANT USAGE ON SCHEMA venfit TO venfit_grafana_ro;
    GRANT SELECT (
      llm_usage_id, tenant_id, task_run_id, purchase_request_id, purchase_request_line_id,
      judgment_name, agent, model_id, model_tier, region, failover_stage, is_fallback_model,
      prompt_version, status, retry_count, input_tokens, output_tokens,
      cache_read_tokens, cache_write_tokens, estimated_cost_usd, cost_usd,
      latency_ms, error_type, created_at, updated_at
    ) ON venfit.llm_usage TO venfit_grafana_ro;
    ```
  - `phoenix-api-key`는 자리만 있다. Phoenix를 처음 띄운 뒤 화면에서 만든 시스템 API 키를 `{"api_key": "..."}`로 넣는다. 순서는 venfit-deploy `apps/phoenix/README.md`에 있다.
- **업체 검색 인덱스(2단계, 1/12~1/16, 검색 담당).** Elasticsearch(`observability`)에 `ngram`(2~3) 분석기와 `nori`, BM25 필드, `dense_vector`(1024차원) kNN을 둔다. 동기화 작업이 Aurora 변경분을 ES에도 넣는다. 늦으면 검색은 기존 방식으로 둔다.
- 앱 배포 설정은 [venfit-deploy](https://github.com/refactory-lgcns6th/venfit-deploy)의 `apps/<앱>/`에 둔다. 이 레포의 이름(네임스페이스, IRSA 역할, 비밀 값, PriorityClass, gp3)을 그대로 쓴다.
- **모든 파드에 requests/limits와 `priorityClassName`을 단다.** PriorityClass는 `install_k8s_addons = true`일 때 이 레포가 만든다.
  - `venfit-business`: 웹·백엔드, 에이전트, ERP 어댑터, 동기화(`mirror`), Valkey
  - `venfit-platform`: Jenkins, Argo CD, 관측(Fluent Bit·Elasticsearch·Kibana·Grafana·Phoenix), 점검(Falco·Trivy Operator)
- 웹·백엔드·에이전트는 `topology.kubernetes.io/zone` 기준 `topologySpreadConstraints`로 영역에 나눈다(영역 하나가 멈춰도 남게).
- **업무 파드에는 라벨 `venfit.io/tier: business`를 단다.** Jenkins가 이 라벨로 업무 서비스와 다른 노드에 뜬다(podAntiAffinity, 이 레포가 설정).
- **Redis 대신 Valkey(작업 지시 v8).** BSD 라이선스라 고객사에 함께 설치하는 제품에 맞고, Redis와 명령·통신 방식이 같다.
  - 클러스터 안 파드 1개(`venfit-agent`), 영구 저장 없음. 대화 작업 메모리·캐시로만 쓰고 키마다 TTL을 둔다. 메모리가 차면 오래된 키부터 지운다(`allkeys-lru`).
  - 클라이언트 라이브러리(Spring Data Redis·Lettuce, redis-py)는 바꾸지 않는다. 주소는 venfit-deploy `apps/valkey/`의 서비스, 비밀번호는 비밀 값 `venfit-customer-a/valkey`의 `password`(에이전트·백엔드 네임스페이스에 ExternalSecret).
  - LangGraph 체크포인터는 `PostgresSaver`(Aurora)를 쓴다. `langgraph-checkpoint-redis`(RedisSaver)는 RedisJSON·RediSearch 모듈이 필요해 기본 Valkey에서 돌지 않는다. 꼭 Valkey에 두려면 `langgraph-checkpoint-aws`의 ValkeySaver를 검토한다.
  - 노트북 docker compose의 Redis 이미지도 `valkey/valkey`(8.1)로 맞춘다.
- **그래프 DB는 Neo4j Community 5(작업 지시 v10).** 원본은 중앙에 있고, 고객사에는 읽기 전용 사본 파드 3개(`venfit-app`, 영역마다 1개)만 둔다. 배포 설정은 venfit-deploy `apps/neo4j/`.
  - 주소는 `bolt://neo4j.venfit-app:7687`(`neo4j://`가 아니라 `bolt://`), 계정은 비밀 값 `venfit-customer-a/neo4j-auth`의 `username`·`password`. 비밀번호는 Terraform `random_password`가 만들어 **state에도 남는다**(Grafana·Valkey와 같다).
  - 그래프를 조회하는 백엔드 파드에는 라벨 `venfit.io/graph-query: "true"`를 단다. 이 라벨이 없으면 네트워크 정책이 7687을 막는다. AWS 권한은 필요 없다(역할 없음).
  - 그래프 파일은 mirror 버킷 `graph/`에 둔다. `graph-sync`(역할 `graph-sync`)만 쓰고, Neo4j 초기화 컨테이너(역할 `graph-loader`)는 읽기만 한다.
  - 그래프는 파드마다 gp3 볼륨(10Gi)에 남는다. 밤에 노드가 꺼져도 지워지지 않고, 켜질 때 새 변경분만 넣는다. **처음 설치할 때 그 시점의 중앙 그래프(기준 덤프)를 `graph/`에 한 번 올린다**(순서는 venfit-deploy `apps/neo4j/README.md`).
  - Parquet 묶음은 mirror 버킷의 **`staging/` 아래**에 둔다. 14일 뒤 삭제 규칙이 이 경로에만 걸려 있다(`graph/`는 지우지 않는다).
- **LLM 공급자는 설정 하나로 바꾼다**(예: `LLM_PROVIDER=anthropic|bedrock`).
  - 노트북 E2E: 팀의 Claude API 키(Anthropic API). 키는 노트북 `.env`에만 두고 커밋하지 않는다. Terraform·Secrets Manager·EKS에는 넣지 않는다.
  - AWS(EKS): Bedrock만 쓴다. 모델은 `terraform output bedrock_app_profile_arns`의 ARN으로 부른다. API 키를 쓰지 않는다.
  - 노트북 E2E에는 가상 고객사 데이터만 쓴다. 실제 고객사 데이터는 Bedrock(고객사 계정) 밖으로 나가지 않는다.

### 스케줄러 IAM 역할을 만들 수 없을 때

교육용 계정에서 IAM 역할 생성 권한이 없을 수 있다(12/20 확인 예정). 그때는 `enable_work_hours_schedule = false`로 두고 아래 중 하나로 대신한다.

- GitHub Actions 예약 워크플로(`schedule:` cron, UTC 기준)에서 위 aws CLI 명령을 실행한다. 이 경우에도 그 워크플로가 쓸 자격 증명이 필요하다.
- 사람이 아침·저녁에 위 명령을 직접 실행한다.

## GitHub 설정 (현재)

- **OIDC `sub` 형식**: 2026-07-15 이후에 만든 레포는 `repo:소유자@ID/레포@ID:...`를 쓴다([GitHub 문서](https://docs.github.com/en/actions/reference/security/oidc)). 지금은 GitHub용 AWS 역할을 만들지 않는다(bootstrap `create_github_roles` 기본 false). 나중에 만들면 `github_subject_prefix`가 이 값의 앞부분이어야 하고, 다르면 AWS가 거부한다. 레포를 새로 만들거나 옮기면 아래 명령으로 확인한 값으로 바꾼다.
  ```
  gh api repos/refactory-lgcns6th/venfit-infra-customer/actions/oidc/customization/sub --jq .sub_claim_prefix
  ```
- Actions에는 plan·apply 작업이 없다. apply는 PC에서만 한다(위 `make precheck-apply` 안내).
- **main은 PR로만 바뀐다.** 자동 검사 `check`, `pr-rules`, `self-review`와 리뷰 승인 1명이 필수이고, 리뷰 대화를 모두 해결해야 병합할 수 있다. Environment 승인자 지정은 아직 걸지 않았다.
- 배포 레포 venfit-deploy와 venfit-infra-central도 main에 자동 검사가 필수로 걸려 있다.

## 계정 연결 전에도 되는 것

PR마다 `terraform fmt`, `validate`, `tflint`와 보안 설정 검사(Trivy 0.77.0, HIGH·CRITICAL)가 돈다(AWS 접속 없음). 받아 들이기로 한 보안 항목은 `.trivyignore`에 이유와 함께 적는다.

## 비용

- 기준: **사용 신청서 v21, 227.58 USD**(1/12~1/22, 작업 지시 v10: Neptune 제거, 1주차 NAT 1개·Aurora 2개, 온디맨드 t3a.large, 시연 EC2 t3.medium). 예산 알림은 270 USD 그대로. 운영 시간 규칙을 지켜야 이 금액에 맞는다. 사용량 표는 [docs/cost-check.md](docs/cost-check.md).
  - 평일 09:00~18:00에만: 노드 6대, Aurora db.t4g.medium, 시연 EC2 t3.medium (`schedule.tf`가 자동으로 켜고 끈다)
  - 1/12~1/22 동안 계속: EKS 컨트롤 플레인(1.35, 표준 지원 0.10 USD/시간), NAT(1주차 1개, 2주차 3개), 내부 ALB, Site-to-Site VPN
  - 1주차(1/12~15) phase 1: Spot 노드, NAT 1개, Aurora 2개. 2주차(1/18~22) phase 2: 온디맨드 t3a.large, NAT 3개, Aurora 3개(1/15 16시 전환)
  - 1/23에 전체 삭제한다
- 사전 점검(12/22)은 팀원 개인 계정에서 하루만 만들고 같은 날 지운다(신청서와 별도, 12/19~12/21 실측 합계 8.24 USD). [docs/precheck.md](docs/precheck.md)
- 월 예산 경보: `budget_limit_usd`(기본 270 USD, 신청서 v21 227.58 USD). 실제 50·80·100%, 예측 100%를 넘으면 `budget_emails`로 메일이 간다.
  - **교육용 계정에서는 끈다(`enable_budget = false`).** 조직에 속한 계정이라 관리 계정만 Budgets, Cost Explorer, 비용 할당 태그를 쓸 수 있다(2026-12-29 확인). 켜면 apply가 실패한다. 경보 메일이 오지 않으므로 매일 저녁 노드·Aurora·시연 EC2가 꺼졌는지 확인하고, 비용은 켜 둔 시간 × 단가로 계산한다([docs/cost-check.md](docs/cost-check.md)).
- 보관: 운영 로그 30일(CloudWatch `log_retention_days`, Elasticsearch), 감사·보안 로그 1년(S3, 앱 역할 삭제 거부). 위 "보안 · 복구 · 보존" 참고.
- **서비스별 실제 비용 재기:** 주요 자원에 `Component` 태그를 붙였다.

  | 값 | 자원 |
  |---|---|
  | `eks` | EKS 클러스터, 관리형 애드온 |
  | `nodes` | 노드 그룹, 노드 EC2·EBS |
  | `nat` | NAT 게이트웨이 3개와 그 EIP |
  | `alb` | ALB 컨트롤러가 만드는 ALB·대상 그룹(`defaultTags`) |
  | `vpn` | 가상 프라이빗 게이트웨이, 고객 게이트웨이, VPN 연결 |
  | `rds` | Aurora 클러스터·인스턴스 3개, DB 보안 그룹, `db-endpoints`·`agent-db`·`phoenix`·`grafana-db` 비밀 값 |
  | `demo-onprem` | 시연용 VPC, EIP, EC2와 그 디스크 |
  | `storage` | S3 앱 버킷(documents, mirror, audit, es-snapshots), Secrets Manager, gp3 볼륨 |
  | `ci` | ECR(앱 이미지), S3 `sbom`, Jenkins 볼륨(StorageClass `gp3-ci`) |
  | `messaging` | SQS |
  | `bedrock` | 애플리케이션 추론 프로필(모델별 Bedrock 호출 비용. 태그 `Model`로 모델 구분) |
  | `security` | CloudTrail과 그 S3·로그 그룹, GuardDuty, AWS Backup, VPC 흐름 로그 |

  - 태그는 **Billing 콘솔 → 비용 할당 태그(Cost allocation tags)에서 `Component`를 직접 활성화해야** Cost Explorer에 나온다. 활성화한 뒤 반영까지 최대 24시간 걸리고, 활성화 이전 비용에는 붙지 않는다. 첫 apply 직후에 켠다.
  - Bedrock 호출 비용은 애플리케이션 추론 프로필로 불렀을 때만 `Component = bedrock`·`Model` 태그로 나뉜다. 모델 ID로 직접 부르면 서비스(Amazon Bedrock) 합계로만 보인다.
- **지우기(1/23, 사전 점검은 당일):** 먼저 아래 값으로 apply 한 뒤 `terraform destroy` 한다. 쿠버네티스가 만든 로드 밸런서·볼륨(Ingress·PVC)을 먼저 지워야 VPC가 지워진다(`scripts/precheck/90_destroy.sh`가 순서대로 한다).
  - `db_deletion_protection = false`, `force_destroy_data = true`(S3 객체·ECR 이미지·Backup 복구 지점까지 지움)
  - Backup 보관소 잠금은 **governance 모드가 기본**이다(`backup_vault_lock_mode = "governance"`). 보관 기간(7일) 안에는 복구 지점을 못 지우지만, 권한 있는 사람이 잠금을 풀 수 있어 1/23에 지울 수 있다. `scripts/precheck/90_destroy.sh`가 destroy 전에 잠금 설정만 먼저 지운다(확인 질문). 사전 점검은 처음부터 잠금을 끈다(`enable_backup_vault_lock = false`).
  - **compliance 모드로 바꾸지 않는다.** compliance는 유예 기간(`backup_vault_lock_changeable_days`, 최소 3일)이 지나면 누구도(AWS도) 잠금을 풀 수 없고, 복구 지점이 남은 보관소는 지울 수 없다. 1/12에 걸면 1/23에 보관소를 못 지우고, 복구 지점이 보관 기간 동안 남아 요금이 계속 나온다. 실제 고객사 운영처럼 지우지 않을 계정에서만 검토한다.
  - 비밀 값은 `secret_recovery_window_days`(기본 0)라 바로 지워진다. 같은 이름으로 다시 만들 수 있다.
  - bootstrap의 state 버킷은 `prevent_destroy`라 terraform으로 지워지지 않는다. 마지막에 사람이 비우고 지운다(`scripts/precheck/99_leftovers.sh`가 명령을 알려 준다).

## 지킬 것

- `*.tfvars`, `backend.hcl`·`backend.<환경>.hcl`, `*.tfstate`, `precheck-results/`는 커밋하지 않는다.
- 비밀 값(ERP 키, 중앙 배포 API 키, 웹 검색 키)은 Secrets Manager에만 넣는다.
- 에이전트는 ERP·메일·DB·웹을 직접 부르지 않는다. 권한은 백엔드 역할에만 준다.
- 온프레미스(ERP·메일)로 가는 통신은 ERP 어댑터(`venfit-erp`)만 한다. 견적 메일도 ERP 어댑터가 고객사 메일 서버(SMTP)로 보낸다.
