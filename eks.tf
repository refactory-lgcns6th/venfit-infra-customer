# 사내 벤핏 EKS: 웹(React), 백엔드(Spring Boot), 에이전트 서비스(LangGraph),
# 이벤트 처리기, 스케줄러, 미러링 작업, 관측(Fluent Bit·Elasticsearch·Kibana·Grafana·Phoenix)
locals {
  # EKS 기본 Corefile에 hosts 블록만 더한 것(ready 플러그인은 상태 확인에 꼭 있어야 한다).
  # EKS 버전을 올릴 때는 새 클러스터의 기본값과 견준다: kubectl -n kube-system get cm coredns -o jsonpath='{.data.Corefile}'
  coredns_corefile = <<-EOT
    .:53 {
        errors
        health {
            lameduck 5s
        }
        ready
        hosts {
            ${local.demo_onprem_ip} ${local.demo_keycloak_host}
            fallthrough
        }
        kubernetes cluster.local in-addr.arpa ip6.arpa {
            pods insecure
            fallthrough in-addr.arpa ip6.arpa
        }
        prometheus :9153
        forward . /etc/resolv.conf
        cache 30
        loop
        reload
        loadbalance
    }
  EOT
}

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

  # 관측 화면을 볼 팀원: 쿠버네티스 그룹에만 넣고 AWS 관리형 접근 정책은 붙이지 않는다.
  # 그룹의 권한은 venfit-deploy platform/overlays/customer-a/observability-viewers.yaml(observability의 port-forward만)
  access_entries = {
    for arn in var.eks_viewer_principal_arns : arn => {
      principal_arn     = arn
      kubernetes_groups = ["venfit-observability-viewers"]
    }
  }

  cluster_addons = {
    # 시연 Keycloak 이름을 시연 EC2 주소로 풀어 준다. 애드온 설정값(corefile)에 두어야 노드가 다시 뜨거나
    # 애드온을 올려도 남는다. coredns ConfigMap을 직접 고치면 다음 업데이트(OVERWRITE)에서 기본값으로 돌아간다.
    # https://docs.aws.amazon.com/eks/latest/userguide/managing-coredns.html
    coredns = var.enable_demo_onprem ? {
      configuration_values = jsonencode({ corefile = local.coredns_corefile })
    } : {}
    kube-proxy = {}
    # 네트워크 정책(NetworkPolicy) 적용: 기본 거부, 온프레미스 대역은 ERP 어댑터만 (정책 자체는 앱 배포 설정)
    vpc-cni = {
      configuration_values = jsonencode({ enableNetworkPolicy = "true" })
    }
    eks-pod-identity-agent = {}
  }

  # Spot·온디맨드 노드 그룹을 둘 다 처음부터 만든다. capacity_type은 그룹마다 고정이라 바뀌지 않고(교체 없음),
  # 대수만 phase로 옮긴다(phase.tf. schedule.tf가 평일 08:50에 그 수로 올린다).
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
      count          = local.node_spot_count
    }
    on_demand = {
      capacity_type  = "ON_DEMAND"
      instance_types = var.node_on_demand_instance_types
      count          = local.node_on_demand_count
    }
  }
}

# 노드: 근무시간 합계 6대(영역마다 2대). 영역 하나가 멈춰도 남은 두 영역의 4대가 전부를 받는다.
# 1주차(phase = 1) Spot 6대(t3.large·t3a.large), 2주차(phase = 2) 온디맨드 6대(t3a.large, 없는 b 영역은 t3.large). 대수는 phase.tf가 정한다.
# 1/15(금) 16시 phase를 2로 바꿔 apply. 노드 그룹은 교체되지 않는다(README "1/15 주차 전환").
