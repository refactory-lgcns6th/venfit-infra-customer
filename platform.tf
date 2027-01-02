# ---------- ECR: 앱 이미지 ----------
locals {
  # mirror = 동기화 작업(중앙 변경분 받기). 이름은 그대로 둔다
  # pdf-converter = 견적서 PDF 변환 서버. 코드는 venfit-agent에 있고 이미지는 에이전트와 따로 만든다(Docling, OCR 모델 포함)
  app_images = ["backend", "frontend", "agent", "pdf-converter", "mirror", "erp-adapter", "crawler"]
}

resource "aws_ecr_repository" "app" {
  for_each             = toset(local.app_images)
  tags                 = { Component = "ci" } # CI가 올리는 이미지 저장소
  name                 = "${local.name}/${each.key}"
  image_tag_mutability = "IMMUTABLE"
  # 이미지가 남아 있어도 destroy로 지운다(force_destroy_data, 사전 점검·1/23 삭제 때만 true)
  force_delete = var.force_destroy_data

  image_scanning_configuration {
    scan_on_push = true
  }
}

resource "aws_ecr_lifecycle_policy" "app" {
  for_each   = aws_ecr_repository.app
  repository = each.value.name
  policy = jsonencode({
    rules = [{
      rulePriority = 1
      description  = "최근 이미지 20개만 남김"
      selection    = { tagStatus = "any", countType = "imageCountMoreThan", countNumber = 20 }
      action       = { type = "expire" }
    }]
  })
}

# ---------- Secrets Manager: 자리만 (값은 코드에 넣지 않음) ----------
resource "aws_secretsmanager_secret" "erp" { # nosemgrep: aws-secretsmanager-secret-unencrypted
  tags                    = { Component = "storage" }
  name                    = "${local.name}/erp"
  recovery_window_in_days = var.secret_recovery_window_days
  description             = "ERP API 주소·키"
}

resource "aws_secretsmanager_secret" "central" { # nosemgrep: aws-secretsmanager-secret-unencrypted
  tags                    = { Component = "storage" }
  name                    = "${local.name}/central"
  recovery_window_in_days = var.secret_recovery_window_days
  description             = "중앙 배포 API 주소와 이 고객사의 키"
}

resource "aws_secretsmanager_secret" "slack" { # nosemgrep: aws-secretsmanager-secret-unencrypted
  tags                    = { Component = "storage" }
  name                    = "${local.name}/slack"
  recovery_window_in_days = var.secret_recovery_window_days
  description             = "Falco 경보용 Slack 수신 웹훅(JSON 키 webhook-url)"
}

# Argo CD 배포 알림용 Slack 봇 토큰. JSON {"slack-token": "xoxb-..."} (chat:write 권한 앱).
# venfit-deploy가 argocd 네임스페이스의 Secret argocd-notifications-secret으로 가져온다(secret-reader-argocd).
resource "aws_secretsmanager_secret" "slack_deploy" { # nosemgrep: aws-secretsmanager-secret-unencrypted
  tags                    = { Component = "storage" }
  name                    = "${local.name}/slack-deploy"
  recovery_window_in_days = var.secret_recovery_window_days
  description             = "Argo CD 배포 알림용 Slack 봇 토큰(JSON 키 slack-token)"
}

# Jenkins가 venfit-deploy에 이미지 변경 PR을 올릴 때 쓰는 GitHub 앱. JSON {"app_id": "...", "private_key": "..."}(키는 PKCS#8).
# venfit-deploy가 cicd 네임스페이스의 Secret github-deploy로 가져온다(secret-reader-cicd). 만드는 법은 docs/ci-build.md.
resource "aws_secretsmanager_secret" "github_deploy" { # nosemgrep: aws-secretsmanager-secret-unencrypted
  tags                    = { Component = "ci" }
  name                    = "${local.name}/github-deploy"
  recovery_window_in_days = var.secret_recovery_window_days
  description             = "Jenkins가 venfit-deploy PR을 올릴 때 쓰는 GitHub 앱(JSON 키 app_id, private_key)"
}

resource "aws_secretsmanager_secret" "web_search" { # nosemgrep: aws-secretsmanager-secret-unencrypted
  tags                    = { Component = "storage" }
  name                    = "${local.name}/web-search"
  recovery_window_in_days = var.secret_recovery_window_days
  description             = "메타데이터 탐색용 웹 검색 API 키"
}

# 에이전트가 Phoenix에 추적을 보낼 때 쓰는 시스템 API 키. JSON {"api_key": "..."}.
# 키는 Phoenix가 처음 뜬 뒤 화면에서 만들므로 여기서는 자리만 둔다. 값(version)을 두지 않아 사람이 넣은 값을 apply가 덮지 않는다.
resource "aws_secretsmanager_secret" "phoenix_api_key" { # nosemgrep: aws-secretsmanager-secret-unencrypted
  tags                    = { Component = "storage" }
  name                    = "${local.name}/phoenix-api-key"
  recovery_window_in_days = var.secret_recovery_window_days
  description             = "에이전트가 Phoenix에 추적을 보낼 때 쓰는 시스템 API 키(JSON 키 api_key)"
}

# Grafana 관리자 계정. 차트가 동기화마다 비밀번호를 새로 만들지 않도록 여기서 한 번 만든다.
# 값은 state에도 남는다. 출력하지 않는다. venfit-deploy의 ExternalSecret grafana-admin이 읽는다.
resource "random_password" "grafana_admin" {
  length  = 32
  special = false
}

resource "aws_secretsmanager_secret" "grafana_admin" { # nosemgrep: aws-secretsmanager-secret-unencrypted
  tags                    = { Component = "storage" }
  name                    = "${local.name}/grafana-admin"
  recovery_window_in_days = var.secret_recovery_window_days
  description             = "Grafana 관리자 계정(admin-user, admin-password)"
}

resource "aws_secretsmanager_secret_version" "grafana_admin" {
  secret_id = aws_secretsmanager_secret.grafana_admin.id
  secret_string = jsonencode({
    "admin-user"     = "admin"
    "admin-password" = random_password.grafana_admin.result
  })
}

# Valkey(Redis 대체, 작업 지시 v8) 비밀번호. venfit-deploy의 Valkey 파드(venfit-agent)와 클라이언트(에이전트, 백엔드)가
# ExternalSecret valkey로 읽는다. 값은 state에도 남는다. 출력하지 않는다.
resource "random_password" "valkey" {
  length  = 32
  special = false
}

resource "aws_secretsmanager_secret" "valkey" { # nosemgrep: aws-secretsmanager-secret-unencrypted
  tags                    = { Component = "storage" }
  name                    = "${local.name}/valkey"
  recovery_window_in_days = var.secret_recovery_window_days
  description             = "클러스터 안 Valkey 비밀번호(password)"
}

resource "aws_secretsmanager_secret_version" "valkey" {
  secret_id     = aws_secretsmanager_secret.valkey.id
  secret_string = jsonencode({ password = random_password.valkey.result })
}

# Neo4j(그래프 DB, 작업 지시 v10) 계정. venfit-deploy의 Neo4j 파드 3개와 백엔드(graph_query)가 ExternalSecret neo4j-auth로 읽는다.
# 고객사 Neo4j는 읽기 전용 사본이라 이 계정으로도 쓰지 못한다. 값은 state에도 남는다(Grafana·Valkey와 같다). 출력하지 않는다.
resource "random_password" "neo4j" {
  length  = 32
  special = false
}

resource "aws_secretsmanager_secret" "neo4j_auth" { # nosemgrep: aws-secretsmanager-secret-unencrypted
  tags                    = { Component = "storage" }
  name                    = "${local.name}/neo4j-auth"
  recovery_window_in_days = var.secret_recovery_window_days
  description             = "Neo4j 읽기 전용 사본 계정(JSON: username, password)"
}

resource "aws_secretsmanager_secret_version" "neo4j_auth" {
  secret_id = aws_secretsmanager_secret.neo4j_auth.id
  secret_string = jsonencode({
    username = "neo4j"
    password = random_password.neo4j.result
  })
}

# 백엔드 로그인(OIDC) 클라이언트 비밀 값(작업 지시 v11). venfit-deploy의 ExternalSecret backend-oidc가 읽는다(venfit-app만).
#   client_secret: venfit-backend(사람 로그인, 토큰 교환)
#   svc_erp_*_read_client_secret: 사람 없이 도는 조회 작업(client credentials)
# 시연이면 여기서 만들고 시연 Keycloak이 같은 값으로 realm을 채운다(값은 state에도 남는다. Valkey·Neo4j와 같다).
# 실제 고객사(enable_demo_onprem = false)는 회사 IdP가 준 값을 사람이 넣는다.
resource "random_password" "backend_oidc" {
  for_each = var.enable_demo_onprem ? toset(["client_secret", "svc_erp_vdf_read_client_secret", "svc_erp_dodam_read_client_secret"]) : toset([])
  length   = 40
  special  = false
}

resource "aws_secretsmanager_secret" "backend_oidc" { # nosemgrep: aws-secretsmanager-secret-unencrypted
  tags                    = { Component = "storage" }
  name                    = "${local.name}/backend-oidc"
  recovery_window_in_days = var.secret_recovery_window_days
  description             = "백엔드 OIDC 클라이언트 비밀 값(client_secret, svc_erp_vdf_read_client_secret, svc_erp_dodam_read_client_secret)"
}

resource "aws_secretsmanager_secret_version" "backend_oidc" {
  count         = var.enable_demo_onprem ? 1 : 0
  secret_id     = aws_secretsmanager_secret.backend_oidc.id
  secret_string = jsonencode({ for k, v in random_password.backend_oidc : k => v.result })
}

# 백엔드 세션 암호화 키. 백엔드가 로그인 토큰을 AES-256-GCM으로 암호화해 Aurora(venfit_auth.login_session)에 둘 때 쓴다.
# 형식은 Base64로 적은 32바이트(백엔드 환경 변수 SESSION_ENCRYPTION_KEY). 모든 백엔드 파드가 같은 값을 쓴다.
# backend-oidc와 나눈 이유: backend-oidc는 시연 EC2도 읽고, 실제 고객사에서는 사람이 넣는다. 이 키는 venfit-app만 읽고 언제나 Terraform이 만든다.
# 바꾸면 모두 다시 로그인해야 한다. 값은 state에도 남는다. 출력하지 않는다.
resource "random_bytes" "backend_session" {
  length = 32
}

resource "aws_secretsmanager_secret" "backend_session" { # nosemgrep: aws-secretsmanager-secret-unencrypted
  tags                    = { Component = "storage" }
  name                    = "${local.name}/backend-session"
  recovery_window_in_days = var.secret_recovery_window_days
  description             = "백엔드 세션 암호화 키(JSON: session_encryption_key, Base64로 적은 32바이트)"
}

resource "aws_secretsmanager_secret_version" "backend_session" {
  secret_id     = aws_secretsmanager_secret.backend_session.id
  secret_string = jsonencode({ session_encryption_key = random_bytes.backend_session.base64 })
}

# ---------- 로그 ----------
# 앱 로그는 CloudWatch가 아니라 클러스터 안 Elasticsearch(ECK, 30일)에 둔다(아키텍처 v2.6, Loki 대신).
# 스냅샷은 S3 es-snapshots 버킷(30일). ES 자체(Elasticsearch·Kibana CR)는 venfit-deploy가 배포한다.
# CloudWatch에는 AWS가 만드는 로그(VPC 흐름 로그, EKS 제어부, CloudTrail)만 쌓는다.

# ---------- 예산 ----------
# 신청서 v21(227.58 USD)이 1/12~1/22 전체 사용 기간 금액이라 한 달 예산을 270으로 둔다.
# 조직에 속한 계정(교육용 계정)은 관리 계정만 예산을 다룰 수 있어 enable_budget = false로 끈다.
resource "aws_budgets_budget" "monthly" {
  count = var.enable_budget ? 1 : 0

  name         = "${local.name}-monthly"
  budget_type  = "COST"
  limit_amount = tostring(var.budget_limit_usd)
  limit_unit   = "USD"
  time_unit    = "MONTHLY"

  # 실제 금액 50·80·100%(budget_alert_thresholds) + 예측 100%. 예산 하나에 알림은 5개까지
  dynamic "notification" {
    for_each = nonsensitive(length(var.budget_emails)) > 0 ? concat(
      [for t in var.budget_alert_thresholds : { type = "ACTUAL", threshold = t }],
      [{ type = "FORECASTED", threshold = 100 }],
    ) : []
    content {
      comparison_operator        = "GREATER_THAN"
      threshold                  = notification.value.threshold
      threshold_type             = "PERCENTAGE"
      notification_type          = notification.value.type
      subscriber_email_addresses = var.budget_emails
    }
  }
}

# ---------- 파드 우선순위 (install_k8s_addons 일 때) ----------
# 영역 하나가 멈춰 노드가 모자라면 업무 파드를 먼저 살린다. 앱 매니페스트는 priorityClassName으로 고른다.
#   venfit-business : 웹·백엔드, 에이전트, ERP 어댑터, 동기화(mirror, graph-sync), Valkey, Neo4j
#   venfit-platform : Jenkins, Argo CD, 관측(Fluent Bit·Elasticsearch·Kibana·Grafana·Phoenix), 점검(Falco·Trivy Operator)
locals {
  priority_classes = {
    "venfit-business" = { value = 100000, description = "벤핏 업무 파드: 웹·백엔드, 에이전트, ERP 어댑터, 동기화, Valkey" }
    "venfit-platform" = { value = 10000, description = "운영 도구: Jenkins, Argo CD, 관측, 점검. 노드가 모자라면 업무 파드에 자리를 내준다" }
  }
}

resource "kubernetes_priority_class_v1" "this" {
  for_each = var.install_k8s_addons ? local.priority_classes : {}

  metadata {
    name = each.key
  }
  value          = each.value.value
  global_default = false
  description    = each.value.description

  depends_on = [module.eks]
}
