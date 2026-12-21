# 부품 스펙 그래프: Amazon Neptune (결정 2026-12-21, 작업 지시 v9 PR 12)
#   LLM이 만든 openCypher로 부품 스펙의 숫자 조건을 검증한다. 12/09 결정(PostgreSQL 재귀 쿼리)을 대신한다.
#   Neptune은 Aurora에서 다시 만들 수 있는 사본이다. 원본은 Aurora다(백업 1일, 마지막 스냅샷 없음).
#   고객사 계정에만 둔다. 중앙 계정에는 없다.
#
# 인스턴스: primary(a) 하나 + replica(b, c). replica 개수와 영역은 주차 변수가 정한다(PR 13). 이 파일만으로는 primary 하나다.
# 접속: 8182 포트, EKS 노드 보안 그룹에서만. IAM DB 인증(SigV4)이라 비밀번호가 없다.
#   neptune-read  (venfit-app:graph-query) : 읽기 쿼리만. 백엔드 graph_query 도구
#   neptune-write (venfit-app:graph-sync)  : 읽기·쓰기·지우기 쿼리 + 일괄 적재. 중앙 묶음의 neptune/ CSV를 적재하는 동기화 작업
# 일괄 적재(Bulk Loader): 클러스터에 붙인 neptune-loader 역할로 mirror 버킷 neptune/ 경로만 읽는다.
#   S3 게이트웨이 엔드포인트가 필요하다. DB 서브넷은 VPC 모듈이 프라이빗 라우팅 테이블에 연결하므로
#   (create_database_subnet_route_table = false) network.tf의 엔드포인트(private_route_table_ids)가 그대로 적용된다.
#
# 출처(2026-12-21 확인):
#   엔진 버전 https://docs.aws.amazon.com/neptune/latest/userguide/engine-releases.html
#     1.5.0.1(2026-11-12)이 최신. 서울에서 db.t4g.medium을 a·b·c·d에 만들 수 있다(describe-orderable-db-instance-options)
#   데이터 IAM 작업 https://docs.aws.amazon.com/service-authorization/latest/reference/list_amazonneptune.html
#     neptune-db:connect는 1.2.0.0 이전 엔진의 "모든 데이터 작업" 권한이라 쓰지 않는다. 1.2.0.0부터는 작업별 권한이다
#   리소스 ARN arn:aws:neptune-db:<리전>:<계정>:<cluster-resource-id>/* (클러스터 이름이 아니라 리소스 ID)
#   파라미터 https://docs.aws.amazon.com/neptune/latest/userguide/parameters.html
#   일괄 적재 https://docs.aws.amazon.com/neptune/latest/userguide/bulk-load-data.html (게이트웨이 엔드포인트 필수, format = opencypher)
#   적재 역할 https://docs.aws.amazon.com/neptune/latest/userguide/bulk-load-tutorial-IAM-CreateRole.html (rds.amazonaws.com)
#   감사 로그 https://docs.aws.amazon.com/neptune/latest/userguide/cloudwatch-logs.html
#   중지·시작 https://docs.aws.amazon.com/neptune/latest/userguide/manage-console-stop-start.html
#     (중지된 클러스터에는 인스턴스를 더하거나 뺄 수 없다. 7일 뒤 자동으로 켜진다)

locals {
  neptune_cluster_id = "${local.name}-graph"
  # 영역 키. 키를 주소로 써서 영역이 늘거나 줄어도 a의 주소는 바뀌지 않는다
  az_by_key = { a = var.azs[0], b = var.azs[1], c = var.azs[2] }
  # replica를 둘 영역 키(PR 13에서 주차 변수로 정한다)
  neptune_replica_keys = []
  neptune_data_arn     = "arn:aws:neptune-db:${var.region}:${local.account_id}:${aws_neptune_cluster.this.cluster_resource_id}/*"
}

resource "aws_security_group" "neptune" {
  tags        = { Component = "neptune" }
  name        = "${local.name}-neptune"
  description = "Customer Neptune: only from EKS nodes"
  vpc_id      = module.vpc.vpc_id

  ingress {
    description     = "Neptune HTTPS from EKS nodes"
    from_port       = 8182
    to_port         = 8182
    protocol        = "tcp"
    security_groups = [module.eks.node_security_group_id]
  }

  # 일괄 적재: Neptune이 S3 게이트웨이 엔드포인트로 CSV를 읽는다. S3 접두사 목록으로만 나간다
  egress {
    description     = "S3 via gateway endpoint (bulk loader)"
    from_port       = 443
    to_port         = 443
    protocol        = "tcp"
    prefix_list_ids = [aws_vpc_endpoint.s3.prefix_list_id]
  }
}

resource "aws_neptune_subnet_group" "this" {
  tags       = { Component = "neptune" }
  name       = "${local.name}-neptune"
  subnet_ids = module.vpc.database_subnets # a·b·c
}

# 감사 로그 켜기 + 쿼리 시간 제한. 둘 다 정적 파라미터라 인스턴스를 만들 때(또는 재부팅) 적용된다
resource "aws_neptune_cluster_parameter_group" "this" {
  tags        = { Component = "neptune" }
  name        = "${local.name}-neptune"
  family      = var.neptune_parameter_group_family
  description = "venfit graph: audit log on, query timeout"

  parameter {
    name         = "neptune_enable_audit_log"
    value        = "1"
    apply_method = "pending-reboot"
  }

  parameter {
    name         = "neptune_query_timeout"
    value        = tostring(var.neptune_query_timeout_ms)
    apply_method = "pending-reboot"
  }
}

# 감사 로그 그룹을 미리 만들어 보관 기간을 정한다(Neptune이 만들면 기간 없음 = 영구 보관)
resource "aws_cloudwatch_log_group" "neptune_audit" {
  tags              = { Component = "neptune" }
  name              = "/aws/neptune/${local.neptune_cluster_id}/audit"
  retention_in_days = var.audit_retention_days
}

resource "aws_neptune_cluster" "this" {
  tags               = { Component = "neptune" }
  cluster_identifier = local.neptune_cluster_id
  engine             = "neptune"
  engine_version     = var.neptune_engine_version
  port               = 8182

  neptune_subnet_group_name            = aws_neptune_subnet_group.this.name
  vpc_security_group_ids               = [aws_security_group.neptune.id]
  neptune_cluster_parameter_group_name = aws_neptune_cluster_parameter_group.this.name

  iam_database_authentication_enabled = true
  storage_encrypted                   = true # KMS(AWS 관리형 키 aws/rds). Aurora와 같다(.trivyignore)
  iam_roles                           = [aws_iam_role.neptune_loader.arn]

  # 원본은 Aurora라 복구용 백업은 최소로 둔다
  backup_retention_period        = 1
  preferred_backup_window        = "16:00-17:00" # UTC = KST 01:00~02:00(꺼져 있으면 건너뛴다)
  skip_final_snapshot            = true
  deletion_protection            = false
  copy_tags_to_snapshot          = true
  enable_cloudwatch_logs_exports = ["audit"]

  apply_immediately = true

  depends_on = [aws_cloudwatch_log_group.neptune_audit]
}

# primary: 첫 영역(a). 클러스터의 첫 인스턴스가 primary가 되므로 replica보다 먼저 만든다
resource "aws_neptune_cluster_instance" "primary" {
  tags               = { Component = "neptune" }
  identifier         = "${local.neptune_cluster_id}-a"
  cluster_identifier = aws_neptune_cluster.this.id
  engine             = "neptune"
  engine_version     = aws_neptune_cluster.this.engine_version
  instance_class     = var.neptune_instance_class
  availability_zone  = local.az_by_key["a"]
  promotion_tier     = 0

  neptune_subnet_group_name  = aws_neptune_subnet_group.this.name
  auto_minor_version_upgrade = false # 버전은 neptune_engine_version으로만 바꾼다
  apply_immediately          = true
}

# replica: 영역 키(b, c)로 만든다. 키가 주소라 1→2→1로 바꿔도 primary와 남는 replica는 다시 만들어지지 않는다
resource "aws_neptune_cluster_instance" "replica" {
  for_each           = toset(local.neptune_replica_keys)
  tags               = { Component = "neptune" }
  identifier         = "${local.neptune_cluster_id}-${each.key}"
  cluster_identifier = aws_neptune_cluster.this.id
  engine             = "neptune"
  engine_version     = aws_neptune_cluster.this.engine_version
  instance_class     = var.neptune_instance_class
  availability_zone  = local.az_by_key[each.key]
  promotion_tier     = each.key == "b" ? 1 : 2

  neptune_subnet_group_name  = aws_neptune_subnet_group.this.name
  auto_minor_version_upgrade = false
  apply_immediately          = true

  depends_on = [aws_neptune_cluster_instance.primary]
}

# ---------- 일괄 적재 역할(클러스터에 붙인다): mirror 버킷 neptune/ 경로만 읽기 ----------
data "aws_iam_policy_document" "neptune_loader_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["rds.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [local.account_id]
    }
  }
}

resource "aws_iam_role" "neptune_loader" {
  name               = "${local.name}-neptune-loader"
  assume_role_policy = data.aws_iam_policy_document.neptune_loader_assume.json
}

data "aws_iam_policy_document" "neptune_loader" {
  statement {
    sid       = "ReadNeptuneCsv"
    actions   = ["s3:GetObject"]
    resources = ["${aws_s3_bucket.this["mirror"].arn}/neptune/*"]
  }
  statement {
    sid       = "ListNeptunePrefix"
    actions   = ["s3:ListBucket"]
    resources = [aws_s3_bucket.this["mirror"].arn]
    condition {
      test     = "StringLike"
      variable = "s3:prefix"
      values   = ["neptune/*"]
    }
  }
}

resource "aws_iam_role_policy" "neptune_loader" {
  name   = "read-neptune-csv"
  role   = aws_iam_role.neptune_loader.id
  policy = data.aws_iam_policy_document.neptune_loader.json
}

# ---------- 파드 역할(IRSA) ----------
data "aws_iam_policy_document" "neptune_read" {
  statement {
    sid       = "ReadQuery"
    actions   = ["neptune-db:ReadDataViaQuery"]
    resources = [local.neptune_data_arn]
  }
}

resource "aws_iam_policy" "neptune_read" {
  name   = "${local.name}-neptune-read"
  policy = data.aws_iam_policy_document.neptune_read.json
}

module "irsa_neptune_read" {
  source  = "terraform-aws-modules/iam/aws//modules/iam-role-for-service-accounts-eks"
  version = "~> 5.48"

  role_name        = "${local.name}-neptune-read"
  role_policy_arns = { neptune = aws_iam_policy.neptune_read.arn }

  oidc_providers = {
    main = {
      provider_arn               = module.eks.oidc_provider_arn
      namespace_service_accounts = ["${local.namespaces.app}:graph-query"]
    }
  }
}

data "aws_iam_policy_document" "neptune_write" {
  statement {
    sid = "ReadWriteQueryAndLoad"
    actions = [
      "neptune-db:ReadDataViaQuery",
      "neptune-db:WriteDataViaQuery",
      "neptune-db:DeleteDataViaQuery",
      "neptune-db:StartLoaderJob",
      "neptune-db:GetLoaderJobStatus",
    ]
    resources = [local.neptune_data_arn]
  }
  # 중앙 묶음의 neptune/ CSV를 고객사 mirror 버킷에 복사한다(적재는 클러스터의 loader 역할이 읽는다)
  statement {
    sid       = "StageNeptuneCsv"
    actions   = ["s3:GetObject", "s3:PutObject"]
    resources = ["${aws_s3_bucket.this["mirror"].arn}/neptune/*"]
  }
}

resource "aws_iam_policy" "neptune_write" {
  name   = "${local.name}-neptune-write"
  policy = data.aws_iam_policy_document.neptune_write.json
}

module "irsa_neptune_write" {
  source  = "terraform-aws-modules/iam/aws//modules/iam-role-for-service-accounts-eks"
  version = "~> 5.48"

  role_name        = "${local.name}-neptune-write"
  role_policy_arns = { neptune = aws_iam_policy.neptune_write.arn }

  oidc_providers = {
    main = {
      provider_arn               = module.eks.oidc_provider_arn
      namespace_service_accounts = ["${local.namespaces.app}:graph-sync"]
    }
  }
}

# ---------- 앱이 읽는 주소(External Secrets → venfit-app) ----------
#   host_writer : 쓰기·적재 (클러스터 주소, 장애 전환 뒤 새 primary)
#   host_reader : 읽기 쿼리 (replica가 없으면 primary를 가리킨다)
resource "aws_secretsmanager_secret" "neptune_endpoints" {
  tags                    = { Component = "neptune" }
  name                    = "${local.name}/neptune-endpoints"
  recovery_window_in_days = var.secret_recovery_window_days
  description             = "Neptune 주소(JSON: host_writer, host_reader, port). 인증은 IAM(SigV4)이라 비밀번호 없음"
}

resource "aws_secretsmanager_secret_version" "neptune_endpoints" {
  secret_id = aws_secretsmanager_secret.neptune_endpoints.id
  secret_string = jsonencode({
    host_writer = aws_neptune_cluster.this.endpoint
    host_reader = aws_neptune_cluster.this.reader_endpoint
    port        = tostring(aws_neptune_cluster.this.port)
  })
}
