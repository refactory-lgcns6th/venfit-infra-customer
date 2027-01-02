variable "project" {
  type    = string
  default = "venfit"
}

variable "customer" {
  description = "설치하는 고객사 이름 (자원 이름에 붙음)"
  type        = string
  default     = "customer-a"
}

variable "region" {
  type    = string
  default = "ap-northeast-2"
}

variable "aws_profile" {
  description = "로컬 apply용 AWS 프로필 이름. CI에서는 빈 값"
  type        = string
  default     = ""
}

# ---------- 네트워크 ----------
variable "vpc_cidr" {
  type    = string
  default = "10.30.0.0/16"
}

variable "phase" {
  description = "운영 주차(작업 지시 v9). 1 = 1주차(1/12~15 기능 시험): Aurora writer a·reader b, NAT a 1개, 노드 Spot 6대. 2 = 2주차(1/18~22 장애 시험·시연): + Aurora reader c, NAT 영역마다, 노드 온디맨드 6대. 1→2→1로 바꿔도 남는 인스턴스는 다시 만들어지지 않는다(phase.tf)"
  type        = number
  nullable    = false
  # 기본값 없음: 빠뜨리면 다른 주차 구성으로 apply되므로 plan 전에 멈춘다
  validation {
    condition     = contains([1, 2], var.phase)
    error_message = "phase는 1 또는 2."
  }
}

variable "azs" {
  description = "가용 영역 3곳(아키텍처 v2.4). 영역마다 퍼블릭·프라이빗·DB 서브넷 하나씩, 모두 9개. 어느 영역에서 t3.large를 못 띄우면 그 영역을 d로 바꾼다"
  type        = list(string)
  default     = ["ap-northeast-2a", "ap-northeast-2b", "ap-northeast-2c"]
}

# ---------- Site-to-Site VPN / 시연용 온프레미스 ----------
variable "enable_vpn" {
  description = "고객사 온프레미스(ERP·SSO)와 Site-to-Site VPN으로 연결"
  type        = bool
  default     = true
}

variable "enable_demo_onprem" {
  description = "같은 계정에 시연용 온프레미스 VPC와 EC2(strongSwan, ERP 2종, Keycloak, 메일 서버)를 만든다"
  type        = bool
  default     = true
}

variable "onprem_cidr" {
  description = "온프레미스(또는 시연용 VPC) 대역. 고객사 VPC(vpc_cidr)와 겹치면 안 된다"
  type        = string
  default     = "10.40.0.0/16"
}

variable "enable_vpn_tunnel_logs" {
  description = "VPN 터널 로그(IKE·IPsec 협상, 끊김 이유)를 CloudWatch Logs에 남긴다(보관 log_retention_days)"
  type        = bool
  default     = true
}

variable "enable_vpn_probe" {
  description = "사전 점검 전용: 고객사 VPC 프라이빗 서브넷에 VPN 시험용 작은 EC2(t3.micro, 8080 응답)를 만든다. EKS 없이 VPN 양쪽 방향을 시험한다(scripts/precheck/35_vpn_lab.sh)"
  type        = bool
  default     = false
}

variable "customer_gateway_ip" {
  description = "실제 고객사 VPN 장비의 공인 IP. 시연이면 비워 두고 시연 EC2의 EIP를 쓴다"
  type        = string
  default     = ""
}

variable "demo_instance_type" {
  description = "시연 EC2 크기. VPN 장비 + ERP 2종(도담·VDF) + Keycloak + 메일 서버를 함께 돌린다. 작업 지시 v9 비용 절감으로 t3.medium(2 vCPU·4 GiB)"
  type        = string
  default     = "t3.medium"
}

variable "demo_erp_images" {
  description = "가상 고객사 ERP 이미지(키: dodam, vdf). 비우면 venfit-mock-erp/mock_companies에서 그 회사 서비스를 빌드한다. 이미지는 demo_erp_ports의 포트로 API를 연다고 본다"
  type        = map(string)
  default     = { dodam = "", vdf = "" }

  validation {
    condition     = length(setsubtract(keys(var.demo_erp_images), ["dodam", "vdf"])) == 0
    error_message = "demo_erp_images 키는 dodam, vdf만 쓴다."
  }
}

variable "demo_erp_ports" {
  description = "벤핏 VPC에서 열 ERP API 포트 (venfit-mock-erp 기준: 도담 8201 /erp, VDF 8101 /api). 직원용 화면(8200, 8100)은 열지 않고 SSM 포트 포워딩으로 본다"
  type        = map(number)
  default     = { dodam = 8201, vdf = 8101 }
}

variable "demo_erp_repo_url" {
  description = "시연 ERP 코드 저장소 (venfit-mock-erp, 공개). EC2가 첫 부팅 때 받는다"
  type        = string
  default     = "https://github.com/refactory-lgcns6th/venfit-mock-erp.git"
}

variable "demo_erp_git_ref" {
  description = "시연 ERP 커밋(또는 태그). 바꾸면 시연 EC2를 새로 만든다. 기본은 2027-01-01 main 병합 커밋(PR #145까지)"
  type        = string
  default     = "00cc893a07bcb27aaaf63f61097dc026c8bf85b8"
}

variable "demo_erp_seed_data" {
  description = "시연 ERP를 시연 데이터(PR-1042 등)와 함께 시작한다 (MOCK_ERP_DEMO=1, 볼륨이 비어 있을 때만)"
  type        = bool
  default     = true
}

variable "keycloak_image" {
  description = "시연용 Keycloak 이미지 (quay.io에서 확인한 태그)"
  type        = string
  default     = "quay.io/keycloak/keycloak:26.8.2"
}

variable "demo_realm_repo_raw_url" {
  description = "시연 Keycloak realm 파일을 받는 곳(sso, 공개). 뒤에 /<커밋>/realm-venfit-demo.json 이 붙는다"
  type        = string
  default     = "https://raw.githubusercontent.com/refactory-lgcns6th/sso"
}

variable "demo_realm_git_ref" {
  description = "시연 Keycloak realm 파일의 sso 커밋. 바꾸면 시연 EC2를 새로 만든다"
  type        = string
  default     = "7faae24166dca0efdebe97f30dbe14b4501c3f53"
}

variable "mail_server_image" {
  description = "시연 메일 서버(회사 메일 역할) 이미지. Mailpit: SMTP와 조회 API(웹 화면과 같은 포트)"
  type        = string
  default     = "axllent/mailpit:v1.35.1"
}

variable "keycloak_port" {
  description = "시연 Keycloak HTTPS 포트. venfit-deploy 네트워크 정책(backend-to-keycloak)과 같은 값"
  type        = number
  default     = 8443
}

# ---------- EKS ----------
variable "eks_version" {
  description = "표준 지원 중인 버전만 쓴다. 확장 지원 버전은 클러스터 요금이 6배(시간당 0.60 USD). 1.35 표준 지원 종료 2027-03-27"
  type        = string
  default     = "1.35"
}

variable "eks_public_endpoint_cidrs" {
  description = "kubectl로 접속할 수 있는 IP 대역. 팀 IP만 넣는다"
  type        = list(string)
  nullable    = false
  # 기본값 없음: 빠뜨리면 plan 전에 멈춘다. 빈 목록과 모든 IP도 막는다
  validation {
    condition     = length(var.eks_public_endpoint_cidrs) > 0 && alltrue([for c in var.eks_public_endpoint_cidrs : can(cidrhost(c, 0)) && !endswith(c, "/0")])
    error_message = "팀 공인 IP를 하나 이상 CIDR로 넣는다(예: 203.0.113.10/32). 모든 IP(/0)는 쓸 수 없다."
  }
}

variable "eks_viewer_principal_arns" {
  description = "관측 화면(Grafana·Kibana·Phoenix)을 볼 팀원의 IAM 사용자·역할 ARN. 쿠버네티스 그룹 venfit-observability-viewers에만 넣는다(권한은 venfit-deploy). 계정 번호가 있으니 커밋하지 않는다"
  type        = list(string)
  default     = []

  validation {
    condition     = alltrue([for a in var.eks_viewer_principal_arns : can(regex("^arn:aws:iam::[0-9]{12}:(user|role)/.+$", a))]) && length(distinct(var.eks_viewer_principal_arns)) == length(var.eks_viewer_principal_arns)
    error_message = "IAM 사용자나 역할의 ARN만 쓸 수 있다(arn:aws:iam::<계정 번호>:user/<이름>). 같은 ARN을 두 번 넣지 않는다."
  }
}

variable "node_instance_types" {
  description = "Spot 노드 그룹 인스턴스 종류. Spot 확보를 위해 같은 크기 두 종류를 둔다"
  type        = list(string)
  default     = ["t3.large", "t3a.large"]
}

variable "node_on_demand_instance_types" {
  # 앞에 둔 종류부터 쓴다. 서울 b 영역에는 t3a.large가 없어(2026-12-29 조회) t3.large를 뒤에 둔다. 없으면 2주차에 b에 노드가 뜨지 않는다
  description = "온디맨드 노드 그룹 인스턴스 종류. 비용 절감으로 t3a.large를 먼저, 없는 영역은 t3.large(같은 2 vCPU·8 GiB). 바꾸면 노드 그룹이 다시 만들어진다"
  type        = list(string)
  default     = ["t3a.large", "t3.large"]
}

variable "node_root_volume_gb" {
  description = "노드 루트 디스크(gp3) 크기 GiB. 사용 신청서 v17 기준 30"
  type        = number
  default     = 30
}

variable "node_min" {
  description = "밤·주말에 0대까지 내리므로 0"
  type        = number
  default     = 0
}

variable "node_max" {
  description = "노드 그룹마다 최대 수. 근무시간 노드 수(local.node_count = 6)보다 작으면 안 된다"
  type        = number
  default     = 6
}

variable "enable_work_hours_schedule" {
  description = "평일 근무시간에만 노드·Aurora·시연 EC2를 켠다(Asia/Seoul)"
  type        = bool
  default     = true
}

variable "work_hours_period" {
  description = "평일 스케줄 운영 기간(Asia/Seoul, YYYY-MM-DD, 같은 달 안). work_hours_late_stops가 있을 때만 쓴다: 18:00 정기 중지가 이 기간 평일의 날짜 목록이 되고 늦출 날이 빠진다"
  type = object({
    start = string
    end   = string
  })
  default = { start = "2027-01-12", end = "2027-01-22" }

  validation {
    condition = (
      can(regex("^\\d{4}-\\d{2}-\\d{2}$", var.work_hours_period.start)) && can(regex("^\\d{4}-\\d{2}-\\d{2}$", var.work_hours_period.end))
      && substr(var.work_hours_period.start, 0, 7) == substr(var.work_hours_period.end, 0, 7)
      && can(timecmp("${var.work_hours_period.start}T00:00:00Z", "${var.work_hours_period.end}T00:00:00Z"))
      && try(timecmp("${var.work_hours_period.start}T00:00:00Z", "${var.work_hours_period.end}T00:00:00Z") <= 0, false)
    )
    error_message = "start·end는 YYYY-MM-DD, 같은 달 안, start <= end여야 한다(정기 중지 식이 한 달의 날짜 목록이다)."
  }
}

variable "work_hours_late_stops" {
  description = "시연·리허설 날 늦게 끄기. 날짜(YYYY-MM-DD) => 중지 시각(HH:MM, Asia/Seoul, 18:01~23:59). 예: { \"2027-01-21\" = \"20:00\" }. 그 날은 18:00 중지가 빠지고 이 시각에 노드·Aurora·시연 EC2가 멈춘다. 운영 기간(work_hours_period) 안의 평일만. 그 날 전에 apply한다. 기본 {} = 매일 18:00"
  type        = map(string)
  default     = {}

  validation {
    condition = alltrue([
      for d, t in var.work_hours_late_stops :
      can(regex("^\\d{4}-\\d{2}-\\d{2}$", d))
      && can(regex("^(18:(0[1-9]|[1-5][0-9])|(19|2[0-3]):[0-5][0-9])$", t))
      && try(timecmp("${d}T00:00:00Z", "${var.work_hours_period.start}T00:00:00Z") >= 0, false)
      && try(timecmp("${d}T00:00:00Z", "${var.work_hours_period.end}T00:00:00Z") <= 0, false)
      && !contains(["Sat", "Sun"], try(formatdate("EEE", "${d}T00:00:00Z"), "Sat"))
    ])
    error_message = "날짜는 work_hours_period 안의 평일(YYYY-MM-DD), 시각은 18:01~23:59(HH:MM)여야 한다."
  }
}

variable "work_hours_test" {
  description = "사전 점검용 일회성 스케줄 시험(Asia/Seoul, YYYY-MM-DDTHH:MM). 예: { stop = \"2026-12-22T15:30\", start = \"2026-12-22T15:45\" }. enable_work_hours_schedule와 따로 노드 0대·Aurora 중지·시연 EC2 중지 → 노드 원래 대수·시작을 한 번씩 한다. Aurora는 멈추는 데 몇 분 걸리므로 start는 stop보다 15분 이상 뒤로. 기본 null(만들지 않음)"
  type = object({
    stop  = string
    start = string
  })
  default = null

  validation {
    condition = var.work_hours_test == null || (
      can(regex("^\\d{4}-\\d{2}-\\d{2}T([01][0-9]|2[0-3]):[0-5][0-9]$", var.work_hours_test.stop))
      && can(regex("^\\d{4}-\\d{2}-\\d{2}T([01][0-9]|2[0-3]):[0-5][0-9]$", var.work_hours_test.start))
      && try(timecmp("${var.work_hours_test.start}:00+09:00", timeadd("${var.work_hours_test.stop}:00+09:00", "15m")) >= 0, false)
    )
    error_message = "stop·start는 YYYY-MM-DDTHH:MM, start는 stop보다 15분 이상 뒤여야 한다(Aurora가 stopped가 된 뒤 시작)."
  }
}

variable "install_k8s_addons" {
  description = "클러스터를 먼저 만들고, 두 번째 apply에서 true로 바꿔 ALB 컨트롤러·External Secrets를 설치. 20_apply.sh가 단계마다 정한다"
  type        = bool
  nullable    = false
  # 기본값 없음: 빠뜨리면 설치된 애드온을 지우게 되므로 plan 전에 멈춘다
}

# ---------- LLM ----------
variable "bedrock_inference_mode" {
  description = "global: Global 교차 리전 추론 프로필(global.<ID>)로 부른다(요청이 해외 리전에서 처리될 수 있음). regional: 서울 리전 안에서만 처리한다(국내 처리가 필요한 고객사, 기능명세서 SYS-12). regional이면 서울 리전 안 호출을 지원하는 모델만 넣는다(README)"
  type        = string
  default     = "global"

  validation {
    condition     = contains(["global", "regional"], var.bedrock_inference_mode)
    error_message = "global 또는 regional만 쓸 수 있다."
  }
}

variable "bedrock_model_ids" {
  description = "에이전트가 부를 LLM. Haiku 5.5만 쓴다(팀 결정 2026-12-23). 임베딩 모델은 bedrock_embedding_model_id에 따로 둔다"
  type        = list(string)
  default     = ["anthropic.claude-haiku-5-5"]
}

variable "bedrock_embedding_model_id" {
  description = "업체 검색에서 요청 용어를 벡터로 바꾸는 모델. 서울 리전 안에서 바로 부른다(추론 모드와 상관없음). 중앙(venfit-infra-central embedding_model_id)과 같은 모델·차원(1024)이어야 한다"
  type        = string
  default     = "amazon.titan-embed-text-v2:0"
}

variable "bedrock_fallback_model_ids" {
  description = "장애 때 쓸 대체 모델. 미리 검증한 모델만 넣는다(기능명세서 SYS-10). 허용 목록에 합쳐진다. GPT-6 Luna(팀 결정 2026-12-23)는 서울에서 global 프로필로만 부른다"
  type        = list(string)
  default     = ["openai.gpt-6-luna"]
}

variable "enable_bedrock_app_profiles" {
  description = "모델마다 애플리케이션 추론 프로필을 만들어 Component·Model 태그로 비용을 따로 본다"
  type        = bool
  default     = true
}

# ---------- DB ----------
variable "db_instance_class" {
  description = "Aurora 인스턴스 크기. db.t4g.medium은 Aurora PostgreSQL에서 가장 작은 크기"
  type        = string
  default     = "db.t4g.medium"
}

variable "db_engine_version" {
  description = "Aurora PostgreSQL 버전(부 버전까지). 2026-12-19 서울에서 db.t4g.medium으로 고를 수 있는 16의 최신"
  type        = string
  default     = "16.16"
}

variable "db_deletion_protection" {
  description = "Aurora 클러스터 삭제 보호. 지우기 전(사전 점검, 1/23)에 false로 apply 한다"
  type        = bool
  default     = true
}

variable "db_skip_final_snapshot" {
  description = "destroy 때 마지막 스냅샷을 남기지 않는다. 사전 점검만 true"
  type        = bool
  default     = false
}

# ---------- 어느 계정에서나 만들고 지우기 (사전 점검, 1/23 삭제) ----------
variable "secret_recovery_window_days" {
  description = "Secrets Manager 비밀 값 삭제 대기 기간(일). 0이면 바로 지워 같은 이름으로 다시 만들 수 있다(작업 지시 v6). 7~30으로 늘리면 실수로 지운 값을 되살릴 수 있다"
  type        = number
  default     = 0

  validation {
    condition     = var.secret_recovery_window_days == 0 || (var.secret_recovery_window_days >= 7 && var.secret_recovery_window_days <= 30)
    error_message = "0 또는 7~30만 쓸 수 있다."
  }
}

variable "force_destroy_data" {
  description = "destroy 때 S3 객체·ECR 이미지·Backup 복구 지점이 남아 있어도 지운다. 사전 점검과 1/23 삭제 직전에만 true"
  type        = bool
  default     = false
}

# ---------- 비용 ----------
variable "enable_budget" {
  description = "월 예산과 경보 메일(AWS Budgets)을 만든다. 조직의 관리 계정이 막아 둔 계정(교육용 계정)은 만들 수 없어 false"
  type        = bool
  default     = true
}

variable "budget_limit_usd" {
  description = "월 예산(USD). 환경마다 envs/<환경>.tfvars에서 정한다: 교육용 계정(edu) 270(사용 신청서 v21 227.58 USD, 1/12~1/22), 사전 점검(precheck) 20"
  type        = number
  default     = 270
}

variable "budget_alert_thresholds" {
  description = "실제 금액이 예산의 몇 %를 넘으면 메일을 보낼지. 예측 100% 알림은 따로 하나 더 있다(예산 하나에 알림 5개까지)"
  type        = list(number)
  default     = [50, 80, 100]

  validation {
    condition     = length(var.budget_alert_thresholds) <= 4 && alltrue([for t in var.budget_alert_thresholds : t > 0])
    error_message = "알림 비율은 4개 이하, 0보다 커야 한다(예측 100% 알림을 합쳐 5개 한도)."
  }
}

variable "budget_emails" {
  description = "예산 경보를 받을 메일(공개 로그에 나오지 않게 sensitive)"
  type        = list(string)
  default     = []
  nullable    = false
  sensitive   = true
  # enable_budget = true인데 비어 있으면 경보가 사라지므로 plan 전에 멈춘다
  validation {
    condition     = (!var.enable_budget || length(var.budget_emails) > 0) && alltrue([for m in var.budget_emails : can(regex("^[^@[:space:]]+@[^@[:space:]]+$", m))])
    error_message = "예산 경보를 받을 메일을 하나 이상 넣는다. 예산을 만들 수 없는 계정이면 enable_budget = false로 둔다."
  }
}

variable "audit_retention_days" {
  description = "감사 로그 S3 버킷 보관 기간(일). 요구사항 NFR-RET-001·ISO-001 가정값 1년"
  type        = number
  default     = 365
}

variable "es_snapshot_retention_days" {
  description = "Elasticsearch 스냅샷 버킷에서 객체를 지우는 기간(일). 스냅샷 정책(SLM) 보관 기간과 같게 둔다"
  type        = number
  default     = 30
}

variable "log_retention_days" {
  description = "CloudWatch 로그 그룹 보관 기간(일): VPC 흐름 로그, EKS 제어부, CloudTrail 사본. 운영 로그 30일(NFR-RET-001 가정값)"
  type        = number
  default     = 30
}

# ---------- 보안 · 복구 (security.tf) ----------
# IAM 역할을 만들 수 없는 계정이면 해당 항목을 끈다(CloudTrail, 흐름 로그, Backup은 서비스 역할이 필요하다)
variable "enable_cloudtrail" {
  description = "다중 리전 CloudTrail(관리 이벤트) -> S3 + CloudWatch Logs. 계정에 조직 트레일이 이미 있으면 중복 비용을 확인한다"
  type        = bool
  default     = true
}

variable "cloudtrail_s3_retention_days" {
  description = "CloudTrail 로그를 S3에 남기는 기간(일)"
  type        = number
  default     = 365
}

variable "enable_guardduty" {
  description = "GuardDuty 탐지기. 기본은 끔(사용 신청서 비용 확인 전). 켜려면 envs/<환경>.tfvars에 true. 계정에 이미 있거나(조직 관리) 권한이 없으면 false로 둔다"
  type        = bool
  default     = false
}

variable "enable_backup" {
  description = "AWS Backup으로 RDS 스냅샷(평일 12:00 KST) + 보관소 잠금(거버넌스 모드)"
  type        = bool
  default     = true
}

variable "enable_backup_vault_lock" {
  description = "Backup 보관소 잠금. 모드는 backup_vault_lock_mode. 같은 날 지울 사전 점검 계정은 false"
  type        = bool
  default     = true
}

variable "backup_vault_lock_mode" {
  description = "보관소 잠금 모드. governance(기본, 권한 있는 사용자가 잠금을 풀 수 있음) | compliance(유예 기간 뒤 되돌릴 수 없음, 복구 지점이 있으면 보관소를 지울 수 없음)"
  type        = string
  default     = "governance"
  validation {
    condition     = contains(["governance", "compliance"], var.backup_vault_lock_mode)
    error_message = "backup_vault_lock_mode는 governance 또는 compliance."
  }
}

variable "backup_vault_lock_changeable_days" {
  description = "compliance 모드의 유예 기간(일, 3 이상). 이 기간 안에만 잠금을 바꾸거나 풀 수 있다. governance에서는 쓰지 않는다"
  type        = number
  default     = 3
  validation {
    condition     = var.backup_vault_lock_changeable_days >= 3
    error_message = "유예 기간은 3일 이상이어야 한다(AWS Backup 제한)."
  }
}

variable "backup_retention_days" {
  description = "AWS Backup 복구 지점 보관 기간(일). 보관소 잠금의 최소 보관 기간과 같다"
  type        = number
  default     = 7
}

variable "enable_flow_logs" {
  description = "VPC 흐름 로그 -> CloudWatch Logs (보관 log_retention_days)"
  type        = bool
  default     = true
}

# ---------- 알림 (alerts.tf, eks_addons.tf Argo CD) ----------
variable "aws_alert_slack_webhook_url" {
  description = "GuardDuty 탐지·백업 실패·CloudTrail 보안 경보를 보낼 Slack 수신 웹훅 주소(https://hooks.slack.com/...). envs/<환경>.tfvars에만 넣는다(커밋 금지). 비우면 AWS 이벤트 알림을 만들지 않는다"
  type        = string
  default     = ""
  sensitive   = true
  validation {
    condition     = var.aws_alert_slack_webhook_url == "" || startswith(var.aws_alert_slack_webhook_url, "https://")
    error_message = "https:// 로 시작하는 주소이거나 비워 둔다."
  }
}

variable "guardduty_alert_min_severity" {
  description = "Slack으로 보낼 GuardDuty 탐지의 최소 심각도(GuardDuty 기준 7.0~8.9 높음, 9.0~10.0 심각)"
  type        = number
  default     = 7
}

variable "argocd_slack_channel" {
  description = "Argo CD 배포 알림(배포 완료·동기화 실패·Degraded)을 보낼 Slack 채널 이름. 비우면 구독을 만들지 않는다. 봇 토큰은 비밀 값 <name>/slack-deploy"
  type        = string
  default     = ""
}
