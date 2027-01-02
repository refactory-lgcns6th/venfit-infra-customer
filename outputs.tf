output "cluster_name" {
  value = module.eks.cluster_name
}

output "kubeconfig_command" {
  value = "aws eks update-kubeconfig --name ${module.eks.cluster_name} --region ${var.region}"
}

output "db_endpoint" {
  description = "Aurora writer 주소(쓰기·트랜잭션). 승격되면 새 writer를 가리킨다"
  value       = aws_rds_cluster.this.endpoint
}

output "db_reader_endpoint" {
  description = "Aurora reader 주소(읽기 전용 조회). reader가 없으면 writer로 간다"
  value       = aws_rds_cluster.this.reader_endpoint
}

output "db_endpoints_secret_arn" {
  description = "writer·reader 주소 비밀 값(JSON host_writer, host_reader, port, dbname)"
  value       = aws_secretsmanager_secret.db_endpoints.arn
}

output "db_master_secret_arn" {
  value = aws_rds_cluster.this.master_user_secret[0].secret_arn
}

output "ecr_urls" {
  description = "앱 CI가 이미지를 올릴 곳"
  value       = { for k, r in aws_ecr_repository.app : k => r.repository_url }
}

output "namespaces" {
  description = "앱 네임스페이스 (아키텍처 v2.0)"
  value       = local.namespaces
}

output "pr_events_queue_url" {
  value = aws_sqs_queue.pr_events.url
}

output "onprem_cidr" {
  value = var.onprem_cidr
}

output "bedrock_app_profile_arns" {
  description = "모델별 애플리케이션 추론 프로필 ARN. 에이전트 앱이 modelId로 쓴다(비용이 모델별로 나뉜다)"
  value       = { for id, p in aws_bedrock_inference_profile.app : id => p.arn }
}

output "bedrock_embedding_model" {
  description = "임베딩 모델. 에이전트와 백엔드 앱이 InvokeModel의 modelId로 쓴다(프로필을 끄면 모델 ID). 차원은 앱이 1024로 보낸다"
  value       = coalesce(one(aws_bedrock_inference_profile.embedding[*].arn), var.bedrock_embedding_model_id)
}

output "ha_status" {
  description = "이중화 상태(phase.tf): 주차, NAT 개수(1주차 1·2주차 3), Aurora 인스턴스 영역, 노드 그룹별 근무시간 대수(합계 6), 노드 서브넷(영역마다 1개)"
  value = {
    phase                = var.phase
    nat_gateway_count    = length(module.vpc.natgw_ids)
    db_instance_azs      = concat([aws_rds_cluster_instance.writer.availability_zone], [for r in values(aws_rds_cluster_instance.reader) : r.availability_zone])
    node_spot_count      = local.node_spot_count
    node_on_demand_count = local.node_on_demand_count
    node_subnet_ids      = module.vpc.private_subnets
  }
}

output "node_asg_names" {
  description = "노드 그룹별 ASG 이름(spot, on_demand)"
  value       = local.node_asg_names
}

output "node_asg_name" {
  description = "근무시간 노드가 있는 쪽 ASG 이름(스케줄 수동 시험). Spot 대수가 0이면 온디맨드 ASG"
  value       = local.node_spot_count > 0 ? local.node_asg_names["spot"] : local.node_asg_names["on_demand"]
}

output "db_cluster_identifier" {
  description = "Aurora 클러스터 이름(스케줄 수동 시험, 장애 전환 시험)"
  value       = aws_rds_cluster.this.cluster_identifier
}
