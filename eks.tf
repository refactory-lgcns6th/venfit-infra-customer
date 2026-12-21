# 사내 벤핏 EKS: 웹(React), 백엔드(Spring Boot), 에이전트 서비스(LangGraph),
# 이벤트 처리기, 스케줄러, 미러링 작업, 관측(OTel·Phoenix)
module "eks" {
  source  = "terraform-aws-modules/eks/aws"
  version = "20.37.2" # v20 마지막 버전. v21은 AWS provider 6.x가 필요하다

  cluster_name    = local.name
  tags            = { Component = "eks" }
  cluster_version = var.eks_version

  vpc_id     = module.vpc.vpc_id
  subnet_ids = module.vpc.private_subnets

  cluster_endpoint_public_access       = true
  cluster_endpoint_public_access_cidrs = var.eks_public_endpoint_cidrs
  cluster_endpoint_private_access      = true

  # 제어부 로그(audit, api, authenticator)는 모듈 기본값대로 켜고, 보관은 다른 로그와 같게(기본 7일)
  cloudwatch_log_group_retention_in_days = var.log_retention_days
  cloudwatch_log_group_tags              = { Component = "eks" }

  # apply한 사람(IAM 사용자·역할)에게 클러스터 관리자 권한
  enable_cluster_creator_admin_permissions = true
  enable_irsa                              = true

  cluster_addons = {
    coredns    = {}
    kube-proxy = {}
    # 네트워크 정책(NetworkPolicy) 적용: 기본 거부, 온프레미스 대역은 ERP 어댑터만 (정책 자체는 앱 배포 설정)
    vpc-cni = {
      configuration_values = jsonencode({ enableNetworkPolicy = "true" })
    }
    eks-pod-identity-agent = {}
  }

  # Spot·온디맨드 노드 그룹을 둘 다 처음부터 만든다. capacity_type은 그룹마다 고정이라 바뀌지 않고(교체 없음),
  # 대수만 node_spot_count·node_on_demand_count로 옮긴다(schedule.tf가 평일 08:50에 그 수로 올린다).
  eks_managed_node_groups = {
    for k, g in local.node_groups : k => {
      # 1.33부터 AL2 AMI가 없다. AL2023을 명시한다
      ami_type       = "AL2023_x86_64_STANDARD"
      instance_types = g.instance_types
      capacity_type  = g.capacity_type
      min_size       = var.node_min
      desired_size   = g.count # 만들 때만 쓰인다. 모듈 v20은 이후 desired_size 변경을 무시한다(ignore_changes)
      max_size       = var.node_max
      # 프라이빗 서브넷 3개(a·b·c) 전부. ASG가 영역마다 고르게 나눠 띄운다
      subnet_ids = module.vpc.private_subnets
      # 루트 디스크. 모듈이 만드는 시작 템플릿을 쓰면 disk_size는 무시되고 AMI 기본(20GiB)이 되므로 여기서 정한다
      block_device_mappings = {
        xvda = {
          device_name = "/dev/xvda" # AL2023 루트 장치
          ebs = {
            volume_size           = var.node_root_volume_gb
            volume_type           = "gp3"
            encrypted             = true
            delete_on_termination = true
          }
        }
      }
      tags = { Component = "nodes" } # 노드 EC2·EBS에도 붙는다
      # 노드 교체(AMI 패치, 설정 변경) 때 한 번에 내려가는 비율. 6대면 2대씩. 모듈 기본값과 같지만 명시한다.
      # 패치 주기와 방법은 docs/node-patching.md
      update_config = { max_unavailable_percentage = 33 }
    }
  }
}

locals {
  # 그룹 키는 바꾸지 않는다(바꾸면 그 노드 그룹이 새로 만들어진다)
  node_groups = {
    spot = {
      capacity_type  = "SPOT"
      instance_types = var.node_instance_types # Spot 확보를 위해 같은 크기 두 종류
      count          = var.node_spot_count
    }
    on_demand = {
      capacity_type  = "ON_DEMAND"
      instance_types = var.node_on_demand_instance_types
      count          = var.node_on_demand_count
    }
  }
}

# 노드: 근무시간 합계 6대(영역마다 2대). 영역 하나가 멈춰도 남은 두 영역의 4대가 전부를 받는다.
# 1/12~1/15 Spot 6대(node_spot_count = 6, node_on_demand_count = 0),
# 1/15(금) 18:00 노드가 0대가 된 뒤 대수를 옮겨(0 / 6) apply. 노드 그룹은 교체되지 않고 다음 평일 08:50 스케줄이 그 수로 올린다
# (README "Spot → 온디맨드 전환").
