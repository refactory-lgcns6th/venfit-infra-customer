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

variable "onprem_cidr" {
  description = "온프레미스(또는 시연용 VPC) 대역. 고객사 VPC(vpc_cidr)와 겹치면 안 된다"
  type        = string
  default     = "10.40.0.0/16"
}

variable "enable_vpn_probe" {
  description = "사전 점검 전용: 고객사 VPC 프라이빗 서브넷에 VPN 시험용 작은 EC2(t3.micro, 8080 응답)를 만든다. EKS 없이 VPN 양쪽 방향을 시험한다(scripts/precheck/35_vpn_lab.sh)"
  type        = bool
  default     = false
}

variable "log_retention_days" {
  description = "CloudWatch 로그 그룹 보관 기간(일): VPC 흐름 로그, EKS 제어부, CloudTrail 사본. 운영 로그 30일(NFR-RET-001 가정값)"
  type        = number
  default     = 30
}

variable "enable_flow_logs" {
  description = "VPC 흐름 로그 -> CloudWatch Logs (보관 log_retention_days)"
  type        = bool
  default     = true
}
