# 비용 점검표: 코드 구성 ↔ 사용 신청서 v21

코드(main)가 실제로 켜 두는 시간과 수량을 적었다. 신청서 v21(227.58 USD)의 단가·시간과 한 줄씩 맞춰 보고, 다르면 "메모"에 적는다. 사전 점검에서 잰 단가와 예상 금액은 아래 "실측"에 있다.

기간: 2027-01-12(화) ~ 2027-01-23(토) 00:00, 최대 11일 = 264시간(1/12 아침에 apply하면 약 255시간). 1/23 전체 삭제.
평일: 9일(평일 공휴일 없음). 1주차 phase 1 4일(1/12~1/15), 2주차 phase 2 5일(1/18~1/22). 1/15 16시에 전환(복제본·NAT b·c가 그날 약 2시간 더 켜진다).
사전 점검(개인 계정)은 이 표와 별도다. 12/19~12/21 사흘 합계 8.24 USD(크레딧 적용 전, 12/22 조회). 절차는 [precheck.md](precheck.md).

| 구분 | 켜 있는 시간 (코드 기준) |
|---|---|
| 상시 | 최대 264시간 |
| 노드 (평일 08:50~18:00) | 하루 9시간 10분 |
| Aurora·시연 EC2 (평일 08:40~18:00) | 하루 9시간 20분 |

## 항목별 사용량

| Component | 자원 | 수량 × 시간 | 코드 위치 | 메모 |
|---|---|---|---|---|
| eks | EKS 컨트롤 플레인 1.35 (표준 지원, 2027-03-27까지) | 1 × 264시간 | `eks.tf` | |
| nodes | Spot t3.large/t3a.large (1/12~1/15) | 6대 × 9.17시간 × 4일 ≈ 220 인스턴스시간 | `eks.tf`, `schedule.tf` | |
| nodes | 온디맨드 t3a.large 4대 + t3.large 2대(b 영역) (1/18~1/22) | 6대 × 9.17시간 × 5일 ≈ 275 인스턴스시간 | `eks.tf`, `phase.tf` | v9: t3.large → t3a.large. b 영역에는 t3a.large가 없어 t3.large(약 1 USD 증가) |
| nodes | 노드 EBS (gp3 30GB, 노드마다, `node_root_volume_gb`) | 노드가 있을 때만 | `eks.tf` | |
| nat | NAT 게이트웨이: 1주차 a 1개, 2주차 a·b·c | 1 × 약 100시간(1/12~1/15 16시) + 3 × 약 164시간 + 처리 데이터(GB) | `network.tf`, `phase.tf` | 처리 데이터는 아래 "실측". 1주차 b·c → NAT a 영역 간 전송은 0.01 USD/GB 양방향 |
| nat | 공인 IPv4 (NAT EIP) | NAT 개수와 같은 시간 | `network.tf` | |
| alb | 내부 ALB | 1 × 264시간 + LCU | 앱 Ingress(ALB 컨트롤러) | |
| vpn | Site-to-Site VPN 연결 | 1 × 264시간 | `vpn.tf` | |
| rds | Aurora PostgreSQL 16 db.t4g.medium: 1주차 2개(a·b), 2주차 3개(a·b·c) | 2 × 9.33 × 4 + 3 × 9.33 × 5 ≈ 215 인스턴스시간 | `aurora.tf`, `phase.tf`, `schedule.tf` | t4g CPU 크레딧 초과 요금은 사전 점검에서 나오지 않음(부하가 적었다. 1/12 주에 다시 본다) |
| rds | Aurora 저장 공간(한 벌, 3개 영역 복제)·I/O·백업(7일) | 264시간 (중지 중에도 저장 과금) | `aurora.tf` | 서울 단가 확인 필요 |
| nodes | Elasticsearch 3노드 gp3 20Gi × 3, Kibana | 264시간 | venfit-deploy | 노드 메모리 2Gi × 3 + 1Gi |
| storage | Neo4j 3개 gp3 10Gi × 3(StorageClass `gp3`) | 264시간(꺼져 있어도 과금). 30GB × 0.0912 × 11/31 ≈ 1.0 USD | venfit-deploy | 그래프가 밤에 지워지지 않게 남긴다 |
| demo-onprem | 시연 EC2 t3.medium(v9) | 9.33시간 × 9일 ≈ 84시간 | `demo_onprem.tf`, `schedule.tf` | |
| demo-onprem | 시연 EC2 EBS gp3 40GB | 264시간 (중지 중에도 과금) | `demo_onprem.tf` | |
| demo-onprem | 공인 IPv4 (시연 EIP) | 1 × 264시간 (중지 중에도 과금) | `demo_onprem.tf` | |
| storage | 비밀 값 `neo4j-auth` 1개, S3 `mirror/graph/`(기준 덤프·변경분) | 0.40 USD/월 × 11/31 ≈ 0.15 USD + 몇 GB 이하 | `platform.tf`, `s3.tf` | Neo4j 파드는 노드 안에서 돌아 따로 요금이 없다(볼륨은 위 줄) |
| rds | 비밀 값 `agent-db` 1개 | 0.40 USD/월 × 11/31 ≈ 0.15 USD | `aurora.tf` | 에이전트 체크포인트 전용 DB 계정 |
| rds | 비밀 값 `phoenix`, `grafana-db` 2개 | 2 × 0.40 USD/월 × 11/31 ≈ 0.28 USD | `aurora.tf` | Phoenix DB 계정·로그인 비밀 값, Grafana 읽기 전용 DB 계정 |
| storage | 비밀 값 `phoenix-api-key` 1개 | 0.40 USD/월 × 11/31 ≈ 0.14 USD | `platform.tf` | 에이전트가 Phoenix에 추적을 보내는 키 |
| storage | 비밀 값 `backend-session` 1개 | 0.40 USD/월 × 11/31 ≈ 0.14 USD | `platform.tf` | 백엔드 세션 암호화 키 |
| storage | S3(documents, mirror, audit, es-snapshots), Secrets Manager 비밀 값 수 | 사용량 | `s3.tf`, `platform.tf` | |
| ci | ECR(앱 이미지 7개 저장소), S3 sbom, Jenkins gp3-ci 10Gi | 사용량, 볼륨은 264시간 | `platform.tf`, `s3.tf`, `eks_addons.tf` | |
| messaging | SQS | 요청 수 | `messaging.tf` | |
| security | CloudTrail(관리 이벤트), CloudWatch Logs(흐름 로그·제어부 30일), GuardDuty, AWS Backup | 사용량 | `security.tf`, `network.tf` | |
| bedrock | Claude Haiku 5.5, Titan Text Embeddings V2, 대체 모델 GPT-6 Luna | 토큰 수 | `bedrock.tf` | |

## 노드 자원 (애드온이 쓰는 몫)

노드 t3.large는 2 vCPU, 8 GiB다. 업무 파드보다 먼저 아래 도구가 자리를 잡는다. 요청값(requests)은 차트 기본값 기준이고, 실제 값은 사전 점검 때 `kubectl describe nodes`로 잰다.

- 노드마다(DaemonSet): VPC CNI, kube-proxy, EBS CSI 노드, Fluent Bit, Falco, EKS Pod Identity 에이전트
- 클러스터에 하나씩: CoreDNS 2개, ALB 컨트롤러 2개, External Secrets, Argo CD(6개 남짓), Argo Rollouts, ECK 오퍼레이터, Elasticsearch 3개(2Gi씩), Kibana(1Gi), Jenkins 컨트롤러, Grafana, Trivy Operator, (빌드 중) Jenkins 에이전트 1개

### 메모리·CPU 요청 합계 (업무 앱까지, 12/26)

노드 한 대가 파드에 내줄 수 있는 메모리는 7,078 MiB, CPU는 1,930m이다(12/21 실측 `allocatable`, t3.large. t3a.large도 같은 8 GiB). 요청값은 설치하는 차트와 venfit-deploy의 설정을 렌더해 모았다(12/22, 업무 앱과 CPU는 12/26). kube-proxy와 CoreDNS는 EKS 애드온 기본값으로 알려진 값이라 1/12에 `kubectl describe nodes`로 확인한다.

| 파드 | 개수 | 메모리 합계(MiB) | CPU 합계(m) |
|---|---|---|---|
| DaemonSet: Falco 512·100m, EBS CSI 노드 120·30m, VPC CNI 50m, kube-proxy 100m | 6 | 3,792 | 1,680 |
| Elasticsearch 2,048·250m | 3 | 6,144 | 750 |
| Neo4j 2,048·250m(메모리 한도 3,072) | 3 | 6,144 | 750 |
| Kibana 1,024·100m | 1 | 1,024 | 100 |
| Valkey 512·50m | 1 | 512 | 50 |
| EBS CSI 컨트롤러 240·50m × 2, CoreDNS 70·100m × 2, Jenkins 256·50m, ECK 150·100m, Argo Rollouts 128·50m | | 1,154 | 500 |
| **업무 앱**: 백엔드 256·100m × 2, 에이전트 256·100m × 2, 프런트엔드 64·50m × 2, ERP 어댑터 256·100m | | 1,408 | 600 |
| **동기화 작업**(도는 동안만): 업체 256·100m, 그래프 256·50m | | 512 | 150 |
| **Phoenix** 512·100m | 1 | 512 | 100 |
| **합계** | | **21,202** | **4,680** |
| 담을 수 있는 양(6대) | | 42,468 | 11,580 |
| 남는 양 | | **21,266** | **6,900** |

- **업무 앱까지 넣어도 6대에 들어간다.** 메모리는 절반, CPU는 약 40%를 쓴다.
- **영역 하나가 멈춰도 4대에 들어간다.** 멈춘 영역의 Elasticsearch·Neo4j는 옮기지 않고 기다리므로(`DoNotSchedule`) 필요한 양은 15,842 MiB, 3,620m이다. 4대는 28,312 MiB, 7,720m을 담는다. 그래도 모자라면 PriorityClass `venfit-platform` 파드가 먼저 밀려난다.
- 노드 한 대에 Elasticsearch와 Neo4j가 함께 떠도 632 + 2,048 + 2,048 = 4,728 MiB로 2,350 MiB가 남는다. Neo4j가 한도(3 GiB)까지 써도 1,326 MiB가 남는다.
- 새 판을 배포하는 동안에는 더 쓴다. 백엔드·프런트엔드는 1개씩, 에이전트는 2개와 평가 작업 1개가 더 뜬다. 셋이 겹치면 1,088 MiB, 450m이 더해진다.
- 크롤러와 이벤트 처리·스케줄러는 배포 설정이 없어 넣지 않았다.
- **요청값이 0인 도구가 많다**: Argo CD, Grafana, Fluent Bit, Trivy Operator, External Secrets, ALB 컨트롤러. 실제로는 메모리를 쓰므로 위 여유가 그만큼 준다. 1/12 주에 `kubectl top nodes`로 잰다.

### 빌드 파드가 뜰 자리

빌드 파드(`venfit-build`)는 노드 **한 대**에 2,560 MiB, 1,000m이 비어 있어야 뜬다(buildkit 500m, Trivy 200m, Semgrep 200m, Jenkins 연결용 `jnlp` 100m·512 MiB). 동시에 1개만 돈다.

- DaemonSet이 280m을 쓰므로 그 노드의 다른 파드가 650m까지면 뜬다. Elasticsearch와 Neo4j가 서로 다른 노드에 떠도(250m씩) 400m이 남는다.
- `jnlp`의 차트 기본 요청은 512m이다. 그대로 두면 다른 파드가 238m까지만 있어야 해서 **6대 모두 자리가 모자랄 수 있었다.** 연결만 맡으므로 100m으로 낮췄다(`eks_addons.tf`).
- 푸시 파드(`venfit-push`)는 768 MiB, 250m이 필요하다.
- 빌드가 `Pending`이면 `kubectl -n cicd describe pod <파드>`의 이벤트에 `Insufficient cpu`가 있는지 본다.

## 실측 (12/19~12/21 사전 점검, 2026-12-22 Cost Explorer 조회)

날짜별(크레딧 적용 전): 12/19 2.17, 12/20 3.46(중앙 시험 포함), 12/21 2.61 USD. 12/22 시험은 조회 때 아직 집계되지 않았다. 집계 중인 값이라 조금 바뀔 수 있다.

**NAT 처리 데이터**: 하루 4.1 / 20.1 / 10.1 GB(12/20은 고객사를 두 번 띄움). 사흘 NAT 요금 3.38 USD 가운데 2.03 USD가 처리 데이터다. 가장 큰 항목이다.

| 자원 | 단가(USD) | 출처 |
|---|---|---|
| EKS 컨트롤 플레인 | 0.10 / 시간 | 실측 |
| Spot t3.large | 약 0.0363 / 시간 (때마다 다름) | 실측 |
| 온디맨드 t3a.large | 0.0936 / 시간 | AWS 가격표 |
| 온디맨드 t3.large | 0.104 / 시간 | AWS 가격표 |
| NAT 게이트웨이 | 0.059 / 시간 + 0.059 / GB | 실측 |
| Site-to-Site VPN | 0.05 / 시간 | 실측 |
| 내부 ALB | 0.0225 / 시간 + LCU | 실측 |
| Aurora db.t4g.medium | 0.113 / 시간 | 실측 |
| 시연 EC2 t3.medium | 0.052 / 시간 | 실측 |
| 공인 IPv4 | 0.005 / 시간 | 실측 |
| EBS gp3 | 0.0912 / GB-월 | 실측 |
| Secrets Manager | 0.40 / 비밀 값-월 | 실측 |

**교육용 계정(1/12~1/22) 예상: 약 178 USD** = 위 표의 사용량 × 단가 약 161 + 시연 연장 18시간 약 17(1시간에 약 1.0). Neptune이 있던 때의 약 210에서 Neptune 몫(약 181시간과 연장 18시간 × 3개, 시간당 0.1424)을 빼고, Neo4j 볼륨 약 1을 더했다. NAT 처리 데이터는 하루 10 GB × 9일, 비밀 값과 EBS는 어림으로 넣었다. **Bedrock 토큰, 로그 수집·저장, S3, ALB LCU, Aurora I/O, 세금은 들어 있지 않다.** 신청서 227.58 USD와의 차이(약 49 USD)에서 나간다.

## 맞춰 볼 질문

- 신청서 v21에 NAT 처리 데이터(GB)를 얼마로 잡았는가? 이미지 내려받기(ECR은 S3 게이트웨이 엔드포인트로 일부만 빠진다)와 Bedrock 호출이 NAT를 지난다.
- 공인 IPv4 요금(NAT EIP 3개, 시연 EIP)이 신청서 v21에 따로 있는가?
- 중지 중에도 나가는 비용(Aurora 저장 공간, 시연 EC2 디스크·EIP)이 신청서 v21에 있는가?
- Jenkins·관측·점검 도구가 노드 자원을 생각보다 많이 쓰면 노드를 늘려야 하는가(사전 점검에서 잰다)?

실제 비용은 첫 apply 다음 날부터 Cost Explorer의 `Component` 태그로 본다(README "비용"). 교육용 계정은 관리 계정이 Cost Explorer를 막아 두어, 켜 둔 시간과 사용량에 위 단가를 곱해 추정한다.
