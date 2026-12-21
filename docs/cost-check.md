# 비용 점검표: 코드 구성 ↔ 사용 신청서 v20

코드(main)가 실제로 켜 두는 시간과 수량을 적었다. **단가는 적지 않았다.** 신청서 v20(254.65 USD)의 단가·시간과 한 줄씩 맞춰 보고, 다르면 "메모"에 적는다.

기간: 2027-01-12(화) ~ 2027-01-23(토) 00:00, 최대 11일 = 264시간(1/12 아침에 apply하면 약 255시간). 1/23 전체 삭제.
평일: 9일(평일 공휴일 없음). 1주차 phase 1 4일(1/12~1/15), 2주차 phase 2 5일(1/18~1/22). 1/15 16시에 전환(복제본·NAT b·c가 그날 약 2시간 더 켜진다).
사전 점검(12/22, 개인 계정, 하루)은 이 표와 별도다(약 7~10 USD, [precheck.md](precheck.md)).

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
| nodes | 온디맨드 t3a.large (1/18~1/22) | 6대 × 9.17시간 × 5일 ≈ 275 인스턴스시간 | `eks.tf`, `phase.tf` | v9: t3.large → t3a.large |
| nodes | 노드 EBS (gp3 30GB, 노드마다, `node_root_volume_gb`) | 노드가 있을 때만 | `eks.tf` | |
| nat | NAT 게이트웨이: 1주차 a 1개, 2주차 a·b·c | 1 × 약 100시간(1/12~1/15 16시) + 3 × 약 164시간 + 처리 데이터(GB) | `network.tf`, `phase.tf` | 확인 필요: 처리 데이터 GB, 1주차 b·c → NAT a 영역 간 전송(0.01 USD/GB 양방향) |
| nat | 공인 IPv4 (NAT EIP) | NAT 개수와 같은 시간 | `network.tf` | |
| alb | 내부 ALB | 1 × 264시간 + LCU | 앱 Ingress(ALB 컨트롤러) | |
| vpn | Site-to-Site VPN 연결 | 1 × 264시간 | `vpn.tf` | |
| rds | Aurora PostgreSQL 16 db.t4g.medium: 1주차 2개(a·b), 2주차 3개(a·b·c) | 2 × 9.33 × 4 + 3 × 9.33 × 5 ≈ 215 인스턴스시간 | `aurora.tf`, `phase.tf`, `schedule.tf` | 확인 필요: t4g CPU 크레딧 초과 요금 |
| rds | Aurora 저장 공간(한 벌, 3개 영역 복제)·I/O·백업(7일) | 264시간 (중지 중에도 저장 과금) | `aurora.tf` | 서울 단가 확인 필요 |
| neptune | Neptune 1.5 db.t4g.medium(서울 0.1424 USD/시간): 1주차 primary(a), 2주차 + replica(b, c) | 1 × 9.33 × 4 + 3 × 9.33 × 5 ≈ 177 인스턴스시간(+ 1/15 전환 약 4시간) | `neptune.tf`, `schedule.tf` | 신청서 v20. 확인 필요: CPU 크레딧 초과(0.15 USD/vCPU시간) |
| neptune | Neptune 저장(0.12 USD/GB-월)·I/O(0.24 USD/백만)·감사 로그(CloudWatch Logs 수집·저장) | 264시간 (중지 중에도 저장 과금) | `neptune.tf` | 확인 필요: 감사 로그 양(쿼리마다 한 줄) |
| nodes | Elasticsearch 3노드 gp3 20Gi × 3, Kibana | 264시간 | venfit-deploy | 노드 메모리 2Gi × 3 + 1Gi |
| demo-onprem | 시연 EC2 t3.medium(v9) | 9.33시간 × 9일 ≈ 84시간 | `demo_onprem.tf`, `schedule.tf` | |
| demo-onprem | 시연 EC2 EBS gp3 40GB | 264시간 (중지 중에도 과금) | `demo_onprem.tf` | |
| demo-onprem | 공인 IPv4 (시연 EIP) | 1 × 264시간 (중지 중에도 과금) | `demo_onprem.tf` | |
| storage | S3(documents, mirror, audit, es-snapshots), Secrets Manager 비밀 값 수 | 사용량 | `s3.tf`, `platform.tf` | |
| ci | ECR(앱 이미지 6개 저장소), S3 sbom, Jenkins gp3-ci 10Gi | 사용량, 볼륨은 264시간 | `platform.tf`, `s3.tf`, `eks_addons.tf` | |
| messaging | SQS | 요청 수 | `messaging.tf` | |
| security | CloudTrail(관리 이벤트), CloudWatch Logs(흐름 로그·제어부 30일), GuardDuty, AWS Backup | 사용량 | `security.tf`, `network.tf` | |
| bedrock | Claude Haiku 5.5 (상위·대체 모델은 설정으로 추가) | 토큰 수 | `bedrock.tf` | |

## 노드 자원 (애드온이 쓰는 몫)

노드 t3.large는 2 vCPU, 8 GiB다. 업무 파드보다 먼저 아래 도구가 자리를 잡는다. 요청값(requests)은 차트 기본값 기준이고, 실제 값은 사전 점검 때 `kubectl describe nodes`로 잰다.

- 노드마다(DaemonSet): VPC CNI, kube-proxy, EBS CSI 노드, Fluent Bit, Falco, EKS Pod Identity 에이전트
- 클러스터에 하나씩: CoreDNS 2개, ALB 컨트롤러 2개, External Secrets, Argo CD(6개 남짓), Argo Rollouts, ECK 오퍼레이터, Elasticsearch 3개(2Gi씩), Kibana(1Gi), Jenkins 컨트롤러, Grafana, Trivy Operator, (빌드 중) Jenkins 에이전트 1개

영역 하나가 멈추면 남은 4대가 이 전부와 업무 파드를 받아야 한다. 모자라면 PriorityClass `venfit-platform` 파드가 먼저 밀려난다.

## 맞춰 볼 질문

- v17 264.44 USD에 NAT 3개의 처리 데이터(GB)를 얼마로 잡았는가? 이미지 내려받기(ECR은 S3 게이트웨이 엔드포인트로 일부만 빠진다)와 Bedrock 호출이 NAT를 지난다.
- 공인 IPv4 요금(NAT EIP 3개, 시연 EIP)이 v17에 따로 있는가?
- 중지 중에도 나가는 비용(Aurora 저장 공간, 시연 EC2 디스크·EIP)이 v17에 있는가?
- Jenkins·관측·점검 도구가 노드 자원을 생각보다 많이 쓰면 노드를 늘려야 하는가(사전 점검에서 잰다)?

실제 비용은 첫 apply 다음 날부터 Cost Explorer의 `Component` 태그로 본다(README "비용").
