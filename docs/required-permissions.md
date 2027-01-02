# 교육용 계정에 필요한 권한

개인 계정(관리자 권한)에서 apply·점검하며 실제로 쓴 권한을 IAM Access Analyzer로 뽑아 정리했다. 교육용 계정 권한 요청의 근거로 쓴다([precheck.md](precheck.md) "권한 목록 뽑기").

- 뽑은 날: 2026-12-20 (12/20 사전 점검, `make precheck-permissions`)
- 분석 기간: 2026-12-20 09:20 ~ 10:29 KST (VPN 시험 → 고객사 bootstrap·apply·verify). **지우기(destroy) 전이라 Delete 계열은 들어 있지 않다**
- 주체: 사전 점검용 IAM 사용자(계정 ID는 적지 않는다)
- 원본: `precheck-results/precheck/generated-policy.json`, `required-permissions.draft.md`(커밋하지 않음)
- Access Analyzer 결과는 `isComplete: false`였다. 동작 단위로 뽑지 못하는 서비스는 빠지므로 아래 "결과에 나오지 않아 손으로 더하는 권한"을 함께 요청한다.

## 서비스별 요약

| 서비스 | 필요한 동작(요약) | 이 레포의 어느 자원 | 교육용 계정에서 막힐 가능성 |
|---|---|---|---|
| IAM | 역할·정책 만들기, `iam:PassRole` | IRSA, 스케줄러, CloudTrail, Backup, 흐름 로그, 노드 역할 | 높음: 막히면 `enable_*` 끄기(README) |
| EC2·VPC | VPC, 서브넷, NAT, EIP, VPN, 보안 그룹, 인스턴스 | `network.tf`, `vpn.tf`, `demo_onprem.tf` | |
| EKS | 클러스터, 노드 그룹, 애드온, 액세스 항목 | `eks.tf`, `eks_addons.tf` | |
| RDS(Aurora) | 클러스터, 인스턴스 3개, 서브넷 그룹, 클러스터 시작·중지(스케줄) | `aurora.tf`, `schedule.tf` | |
| S3·ECR·SQS·Secrets Manager | 버킷·저장소·큐·비밀 값 | `s3.tf`, `platform.tf`, `messaging.tf` | |
| Bedrock | 애플리케이션 추론 프로필 만들기(`bedrock:CreateInferenceProfile`, `bedrock:TagResource`), 모델 사용 신청 | `bedrock.tf` | 확인 필요 |
| EventBridge Scheduler·Auto Scaling | 예약 작업 | `schedule.tf` | |
| EventBridge 규칙·API 대상·연결 | AWS 이벤트 → Slack(`aws_alert_slack_webhook_url`이 있을 때만) | `alerts.tf` | 연결이 Secrets Manager 비밀 값을 자동으로 만든다 |
| CloudTrail·CloudWatch Logs·GuardDuty·Backup | | `security.tf`, `platform.tf` | |
| Budgets | 월 예산과 경보 메일 | `platform.tf` | 막힘(2026-12-29 확인): IAM 권한이 있어도 조직의 관리 계정만 쓸 수 있다. `enable_budget = false` |

## 12/20 실제로 쓴 동작 (Access Analyzer)

| 서비스 | 동작 |
|---|---|
| autoscaling | DescribeAccountLimits, DescribeTags, SetDesiredCapacity |
| backup | CreateBackupPlan, CreateBackupSelection, CreateBackupVault, DescribeBackupVault, GetBackupPlan, GetBackupSelection, ListTags |
| billing | GetBillingViewData |
| budgets | ListTagsForResource, ModifyBudget, ViewBudget |
| cloudformation | DescribeAccountLimits |
| cloudtrail | AddTags, CreateTrail, DescribeTrails, GetTrailStatus, ListTags, LookupEvents, StartLogging |
| dynamodb | DescribeLimits |
| ec2 | AllocateAddress, AssociateAddress, AssociateRouteTable, AttachInternetGateway, AttachVpnGateway, AuthorizeSecurityGroupEgress, AuthorizeSecurityGroupIngress, CreateCustomerGateway, CreateFlowLogs, CreateInternetGateway, CreateLaunchTemplate, CreateNatGateway, CreateNetworkAclEntry, CreateRoute, CreateRouteTable, CreateSecurityGroup, CreateSubnet, CreateTags, CreateVpc, CreateVpcEndpoint, CreateVpnConnection, CreateVpnConnectionRoute, CreateVpnGateway, DeleteFlowLogs, DeleteNetworkAclEntry, DeleteSecurityGroup, DescribeAddresses, DescribeAddressesAttribute, DescribeAvailabilityZones, DescribeCustomerGateways, DescribeFlowLogs, DescribeImages, DescribeInstanceAttribute, DescribeInstanceCreditSpecifications, DescribeInstanceTypeOfferings, DescribeInstanceTypes, DescribeInstances, DescribeInternetGateways, DescribeLaunchTemplateVersions, DescribeLaunchTemplates, DescribeNatGateways, DescribeNetworkAcls, DescribeNetworkInterfaces, DescribePrefixLists, DescribeRouteTables, DescribeSecurityGroupRules, DescribeSecurityGroups, DescribeSubnets, DescribeTags, DescribeVolumes, DescribeVpcAttribute, DescribeVpcEndpoints, DescribeVpcs, DescribeVpnConnections, DescribeVpnGateways, DisassociateAddress, EnableVgwRoutePropagation, ModifyInstanceAttribute, ModifyVpcAttribute, RevokeSecurityGroupEgress, RevokeSecurityGroupIngress, RunInstances, StartInstances, StopInstances, TerminateInstances |
| ecr | CreateRepository, DescribeImages, DescribeRepositories, GetLifecyclePolicy, ListTagsForResource, PutLifecyclePolicy, TagResource |
| ecs | ListClusters, ListContainerInstances, ListServices, ListTaskDefinitions, ListTasks |
| eks | AssociateAccessPolicy, CreateAccessEntry, CreateAddon, CreateCluster, CreateNodegroup, DescribeAccessEntry, DescribeAddon, DescribeAddonVersions, DescribeCluster, DescribeNodegroup, ListAddons, ListAssociatedAccessPolicies, ListClusters |
| elasticloadbalancing | DescribeAccountLimits, DescribeLoadBalancers |
| iam | AddRoleToInstanceProfile, AttachRolePolicy, CreateInstanceProfile, CreateOpenIDConnectProvider, CreatePolicy, CreateRole, CreateServiceLinkedRole, DeleteInstanceProfile, DeleteRole, DetachRolePolicy, GetAccountSummary, GetInstanceProfile, GetOpenIDConnectProvider, GetPolicy, GetPolicyVersion, GetRole, GetRolePolicy, ListAttachedRolePolicies, ListInstanceProfilesForRole, ListRolePolicies, PutRolePolicy, RemoveRoleFromInstanceProfile, SimulatePrincipalPolicy |
| kinesis | DescribeLimits |
| kms | CreateAlias, CreateGrant, CreateKey, Decrypt, DescribeKey, EnableKeyRotation, GenerateDataKey, GenerateDataKeyWithoutPlaintext, GetKeyPolicy, GetKeyRotationStatus, ListAliases, ListResourceTags, PutKeyPolicy, TagResource |
| logs | CreateLogGroup, DescribeLogGroups, DescribeResourcePolicies, ListTagsForResource, PutResourcePolicy, PutRetentionPolicy |
| networkmanager | GetCoreNetwork |
| organizations | ListAWSServiceAccessForOrganization |
| rds | AddTagsToResource, CreateDBCluster, CreateDBInstance, CreateDBSubnetGroup, CreateTenantDatabase, DescribeAccountAttributes, DescribeDBClusters, DescribeDBInstances, DescribeDBSubnetGroups, DescribeGlobalClusters, DescribeOrderableDBInstanceOptions, ListTagsForResource, StartDBCluster, StopDBCluster |
| route53 | AssociateVPCWithHostedZone, GetAccountLimit |
| s3 | CreateBucket, GetAccelerateConfiguration, GetBucketAcl, GetBucketCORS, GetBucketLogging, GetBucketObjectLockConfiguration, GetBucketOwnershipControls, GetBucketPolicy, GetBucketPublicAccessBlock, GetBucketRequestPayment, GetBucketTagging, GetBucketVersioning, GetBucketWebsite, GetEncryptionConfiguration, GetLifecycleConfiguration, GetReplicationConfiguration, PutBucketOwnershipControls, PutBucketPolicy, PutBucketPublicAccessBlock, PutBucketTagging, PutBucketVersioning, PutEncryptionConfiguration, PutLifecycleConfiguration |
| secretsmanager | CreateSecret, DescribeSecret, GetResourcePolicy, GetSecretValue, PutResourcePolicy, PutSecretValue, TagResource |
| servicequotas | ListServiceQuotas |
| sqs | CreateQueue |
| ssm | DescribeInstanceInformation, GetCommandInvocation, GetParameter, GetParameters, SendCommand |
| sts | GetCallerIdentity |

`billing`·`budgets`·`servicequotas`·`cloudformation`·`dynamodb`·`kinesis`·`networkmanager`·`organizations`·`ecs`·`route53` 줄의 조회 동작은 대부분 사전 확인(preflight)·verify에서 나왔다. apply만 하는 역할에는 빼도 된다.

## 결과에 나오지 않아 손으로 더하는 권한

- EventBridge Scheduler: `scheduler:CreateSchedule`, `GetSchedule`, `UpdateSchedule`, `DeleteSchedule`, `TagResource`(`schedule.tf`. 결과에 서비스가 아예 없다)
- Auto Scaling 예약: `autoscaling:PutScheduledUpdateGroupAction`, `DescribeScheduledActions`, `DeleteScheduledAction`(`schedule.tf`)
- GuardDuty: `guardduty:CreateDetector`, `GetDetector`, `UpdateDetector`, `DeleteDetector`, `TagResource`(`security.tf`)
- Bedrock: `bedrock:CreateInferenceProfile`, `GetInferenceProfile`, `DeleteInferenceProfile`, `TagResource`, `ListTagsForResource`(`bedrock.tf`)
- EventBridge 규칙·API 대상·연결(`alerts.tf`): 사전 점검은 Slack 웹훅을 비워 만들지 않았다. 켜면 `events:PutRule`, `PutTargets`, `CreateApiDestination`, `CreateConnection`과 짝이 되는 조회·지우기
- CloudTrail 보안 경보(`alerts.tf`, 웹훅이 있을 때만): `logs:PutMetricFilter`, `DescribeMetricFilters`, `DeleteMetricFilter`, `cloudwatch:PutMetricAlarm`, `DescribeAlarms`, `DeleteAlarms`, `ListTagsForResource`, `TagResource`
- ACM: `acm:ImportCertificate`, `DescribeCertificate`, `GetCertificate`, `ListTagsForCertificate`, `AddTagsToCertificate`, `DeleteCertificate`(`web_tls.tf`, 12/23에 추가되어 결과에 없다)
- SQS: `sqs:GetQueueAttributes`, `SetQueueAttributes`, `TagQueue`, `ListQueueTags`, `DeleteQueue`(결과에는 `CreateQueue`만 있다)
- EKS: `eks:TagResource`, `UpdateNodegroupConfig`(Spot→온디맨드는 노드 그룹 교체), `DeleteCluster`, `DeleteNodegroup`, `DeleteAddon`
- **지우기(1/23)용 Delete·Detach·Disassociate·Release 계열 전부**: 분석 기간이 destroy 전이라 결과에 없다. 서비스마다 Create에 짝이 되는 동작을 더한다(예: `ec2:DeleteVpc`, `DeleteNatGateway`, `ReleaseAddress`, `DeleteVpnConnection`, `rds:DeleteDBCluster`, `DeleteDBInstance`, `s3:DeleteBucket`, `iam:DeleteRolePolicy`, `kms:ScheduleKeyDeletion`, `cloudtrail:DeleteTrail`, `logs:DeleteLogGroup`, `secretsmanager:DeleteSecret`, `ecr:DeleteRepository`)

- `iam:PassRole`(Access Analyzer 생성 정책에 들어가지 않는다)
- `backup:DeleteBackupVaultLockConfiguration`(1/23 삭제 때 `90_destroy.sh`가 보관소 잠금을 푼다. 사전 점검은 잠금을 꺼서 기록에 나오지 않는다)
- S3 객체 단위 동작(트레일이 관리 이벤트만 기록한다)

## 확인 필요

- 교육용 계정에서 IAM 역할을 만들 수 있는가? 안 되면 스케줄(`enable_work_hours_schedule`), CloudTrail, Backup, 흐름 로그를 끄고 대안을 쓴다(README).
