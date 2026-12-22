# 사내 벤핏 VPC (고객사 사내망 흉내)
# - 프라이빗 서브넷: EKS 노드, 내부 ALB
# - 퍼블릭 서브넷: NAT 게이트웨이만
# - DB 서브넷: RDS
# - NAT는 2주차 영역마다 1개(3개), 1주차 a에 1개(phase.tf) + S3 게이트웨이 엔드포인트(무료)
# - 유료 인터페이스 엔드포인트는 두지 않는다. Bedrock·SQS 등은 NAT를 거친다.
# - 온프레미스(ERP·SSO)는 가상 프라이빗 게이트웨이 + Site-to-Site VPN (vpn.tf)
module "vpc" {
  source  = "terraform-aws-modules/vpc/aws"
  version = "~> 5.16"

  name = local.name
  cidr = var.vpc_cidr
  azs  = var.azs

  public_subnets   = [for i, _ in var.azs : cidrsubnet(var.vpc_cidr, 8, i)]
  private_subnets  = [for i, _ in var.azs : cidrsubnet(var.vpc_cidr, 4, i + 1)]
  database_subnets = [for i, _ in var.azs : cidrsubnet(var.vpc_cidr, 8, i + 100)]

  create_database_subnet_group = true

  # NAT는 영역마다 1개. 각 영역의 프라이빗 서브넷은 자기 영역 NAT로 나간다(영역 하나가 멈춰도 바깥 통신 유지).
  # NAT와 그 공인 IP(EIP)가 3개씩 생긴다(계정의 EIP 한도 확인). phase = 1이면 a에 1개만(b·c도 NAT a로, phase.tf).
  enable_nat_gateway     = true
  single_nat_gateway     = !local.nat_per_az
  one_nat_gateway_per_az = local.nat_per_az

  enable_dns_hostnames = true
  enable_dns_support   = true

  # Site-to-Site VPN: 가상 프라이빗 게이트웨이만 붙인다. 프라이빗 라우팅 테이블 경로 전파는 아래 aws_vpn_gateway_route_propagation.private
  # (모듈의 전파는 count라 phase 1에서 3개가 모두 테이블 a에 걸리고, 1→2 때 [1]·[2]를 지우며 a의 전파를 꺼 버렸다. #124)
  enable_vpn_gateway                 = var.enable_vpn
  propagate_private_route_tables_vgw = false

  # VPC 흐름 로그 -> CloudWatch Logs (아키텍처 v2.0). 10분 단위로 모아 보내 양을 줄인다
  enable_flow_log                                 = var.enable_flow_logs
  create_flow_log_cloudwatch_log_group            = var.enable_flow_logs
  create_flow_log_cloudwatch_iam_role             = var.enable_flow_logs
  flow_log_traffic_type                           = "ALL"
  flow_log_max_aggregation_interval               = var.enable_vpn_probe ? 60 : 600 # VPN 시험 때는 1분 단위로 빨리 본다
  flow_log_cloudwatch_log_group_retention_in_days = var.log_retention_days
  vpc_flow_log_tags                               = { Component = "security" }

  # 비용 측정 태그 (VPC·서브넷 자체는 무료)
  nat_gateway_tags = { Component = "nat" }
  nat_eip_tags     = { Component = "nat" }
  vpn_gateway_tags = { Component = "vpn" }

  # ALB 컨트롤러가 서브넷을 찾는 표시
  private_subnet_tags = {
    "kubernetes.io/role/internal-elb" = 1
  }
  public_subnet_tags = {
    "kubernetes.io/role/elb" = 1
  }
}

# 프라이빗 라우팅 테이블을 영역 글자로 부른다. phase 1은 a 하나(b·c 서브넷도 테이블 a), phase 2는 a·b·c.
# 키가 영역 글자라 phase를 바꿔도 a는 그대로 있고 b·c만 생기거나 없어진다(count 순번이 아니어서 교체가 없다).
locals {
  private_route_tables = {
    for i, az in(local.nat_per_az ? var.azs : slice(var.azs, 0, 1)) :
    substr(az, length(az) - 1, 1) => module.vpc.private_route_table_ids[i]
  }
}

# VPN 경로 전파(온프레미스 ERP·메일·SSO 대역). 테이블마다 하나
resource "aws_vpn_gateway_route_propagation" "private" {
  for_each       = var.enable_vpn ? local.private_route_tables : {}
  vpn_gateway_id = module.vpc.vgw_id
  route_table_id = each.value
}

# S3 게이트웨이 엔드포인트. 라우팅 테이블 연결은 따로 둔다(#125):
# route_table_ids 목록으로 두면 2→1 때 테이블 b·c를 먼저 지운 뒤 엔드포인트에서 빼려다 "없는 테이블" 오류가 난다.
# 연결 자원은 테이블에 의존하므로 연결을 먼저 지우고 테이블을 지운다.
resource "aws_vpc_endpoint" "s3" {
  vpc_id            = module.vpc.vpc_id
  service_name      = "com.amazonaws.${var.region}.s3"
  vpc_endpoint_type = "Gateway"
}

resource "aws_vpc_endpoint_route_table_association" "s3_private" {
  for_each        = local.private_route_tables
  vpc_endpoint_id = aws_vpc_endpoint.s3.id
  route_table_id  = each.value
}
