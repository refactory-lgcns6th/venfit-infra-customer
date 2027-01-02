output "cluster_name" {
  value = module.eks.cluster_name
}

output "kubeconfig_command" {
  value = "aws eks update-kubeconfig --name ${module.eks.cluster_name} --region ${var.region}"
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

output "node_asg_names" {
  description = "노드 그룹별 ASG 이름(spot, on_demand)"
  value       = local.node_asg_names
}

output "node_asg_name" {
  description = "근무시간 노드가 있는 쪽 ASG 이름(스케줄 수동 시험). Spot 대수가 0이면 온디맨드 ASG"
  value       = local.node_spot_count > 0 ? local.node_asg_names["spot"] : local.node_asg_names["on_demand"]
}
