output "namespaces" {
  description = "앱 네임스페이스 (아키텍처 v2.0)"
  value       = local.namespaces
}

output "onprem_cidr" {
  value = var.onprem_cidr
}
