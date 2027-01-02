# 사내 DB: Aurora PostgreSQL(결정 2026-12-19, 작업 지시 v7 PR 10). RDS Multi-AZ를 대신한다.
#   writer(a) 하나 + reader(1주차 b, 2주차 b·c, phase.tf). 쓰기는 writer 주소, 읽기 전용 조회는 reader 주소로 나눈다.
#   writer가 죽으면 reader가 승격한다(보통 30초 안팎). 저장소는 3개 영역에 자동 복제되고 요금은 한 벌만 낸다.
# 테이블: 같은 14개 논리 테이블(중앙 미러, CENTRAL 행은 읽기 전용) + 거래 7개 표 + 업무 모듈 + 대화·메일·법령 벡터. Phoenix(LLM 추적)는 같은 클러스터의 다른 DB(phoenix)
# pgvector는 Aurora PostgreSQL 기본 제공. 앱 마이그레이션에서 CREATE EXTENSION vector; 로 켠다.
# 출처: https://docs.aws.amazon.com/AmazonRDS/latest/AuroraUserGuide/Concepts.AuroraHighAvailability.html
#       https://docs.aws.amazon.com/AmazonRDS/latest/AuroraPostgreSQLReleaseNotes/AuroraPostgreSQL.Extensions.html
resource "aws_security_group" "db" {
  tags        = { Component = "rds" }
  name        = "${local.name}-db"
  description = "Customer PostgreSQL: only from EKS nodes"
  vpc_id      = module.vpc.vpc_id

  ingress {
    description     = "PostgreSQL from EKS nodes"
    from_port       = 5432
    to_port         = 5432
    protocol        = "tcp"
    security_groups = [module.eks.node_security_group_id]
  }
}

resource "aws_rds_cluster" "this" {
  tags               = { Component = "rds" }
  cluster_identifier = "${local.name}-db"

  engine         = "aurora-postgresql"
  engine_mode    = "provisioned"
  engine_version = var.db_engine_version

  database_name               = "venfit"
  master_username             = "venfit_admin"
  manage_master_user_password = true # 비밀번호는 RDS가 Secrets Manager에 만든다(db_master_secret_arn)

  db_subnet_group_name   = module.vpc.database_subnet_group_name
  vpc_security_group_ids = [aws_security_group.db.id]
  storage_encrypted      = true

  backup_retention_period = 7
  preferred_backup_window = "16:00-17:00" # UTC = KST 01:00~02:00. 클러스터가 꺼져 있으면 자동 백업은 건너뛴다(AWS Backup은 평일 12:00, security.tf)
  copy_tags_to_snapshot   = true
  deletion_protection     = var.db_deletion_protection

  # 사전 점검은 마지막 스냅샷을 남기지 않는다(같은 날 다시 만들면 이름이 겹치고, 남으면 요금이 나간다)
  skip_final_snapshot       = var.db_skip_final_snapshot
  final_snapshot_identifier = "${local.name}-db-final"

  # 설정 변경을 다음 유지 관리 시간까지 미루지 않는다. 클러스터가 켜져 있을 때(근무시간) apply 한다
  apply_immediately = true
}

# writer: 첫 영역(a). 클러스터의 첫 인스턴스가 writer가 되므로 reader보다 먼저 만든다
resource "aws_rds_cluster_instance" "writer" {
  tags               = { Component = "rds" }
  identifier         = "${local.name}-db-1"
  cluster_identifier = aws_rds_cluster.this.id
  engine             = aws_rds_cluster.this.engine
  engine_version     = aws_rds_cluster.this.engine_version
  instance_class     = var.db_instance_class
  availability_zone  = var.azs[0]
  promotion_tier     = 0

  db_subnet_group_name         = module.vpc.database_subnet_group_name
  publicly_accessible          = false
  auto_minor_version_upgrade   = false # 버전은 db_engine_version으로만 바꾼다(state와 어긋나지 않게)
  performance_insights_enabled = false
  apply_immediately            = true
}

# reader: 영역 키(b, c)로 만든다. 1주차 b, 2주차 b·c(phase.tf). 키가 주소라 c를 더하거나 빼도 b는 그대로다.
# 승격 순서는 promotion_tier(작을수록 먼저): b가 1, c가 2. 식별자는 예전과 같다(b = db-2, c = db-3)
resource "aws_rds_cluster_instance" "reader" {
  for_each           = toset(local.aurora_reader_keys)
  tags               = { Component = "rds" }
  identifier         = "${local.name}-db-${each.key == "b" ? 2 : 3}"
  cluster_identifier = aws_rds_cluster.this.id
  engine             = aws_rds_cluster.this.engine
  engine_version     = aws_rds_cluster.this.engine_version
  instance_class     = var.db_instance_class
  availability_zone  = local.az_by_key[each.key]
  promotion_tier     = each.key == "b" ? 1 : 2

  db_subnet_group_name         = module.vpc.database_subnet_group_name
  publicly_accessible          = false
  auto_minor_version_upgrade   = false
  performance_insights_enabled = false
  apply_immediately            = true

  depends_on = [aws_rds_cluster_instance.writer]
}

# count(db_reader_count)에서 영역 키로 옮긴 주소. 이미 만든 state가 있어도 다시 만들지 않는다
moved {
  from = aws_rds_cluster_instance.reader[0]
  to   = aws_rds_cluster_instance.reader["b"]
}

moved {
  from = aws_rds_cluster_instance.reader[1]
  to   = aws_rds_cluster_instance.reader["c"]
}

# 앱이 읽는 DB 주소. 비밀번호는 RDS가 관리하는 비밀 값(db_master_secret_arn)에 따로 있다.
#   host_writer : 쓰기·트랜잭션 (클러스터 주소, 승격되면 새 writer를 가리킨다)
#   host_reader : 읽기 전용 조회 (reader 주소, reader 여러 개에 나눠 보낸다)
resource "aws_secretsmanager_secret" "db_endpoints" { # nosemgrep: aws-secretsmanager-secret-unencrypted
  tags                    = { Component = "rds" }
  name                    = "${local.name}/db-endpoints"
  recovery_window_in_days = var.secret_recovery_window_days
  description             = "Aurora writer·reader 주소(JSON: host_writer, host_reader, port, dbname)"
}

resource "aws_secretsmanager_secret_version" "db_endpoints" {
  secret_id = aws_secretsmanager_secret.db_endpoints.id
  secret_string = jsonencode({
    host_writer = aws_rds_cluster.this.endpoint
    host_reader = aws_rds_cluster.this.reader_endpoint
    port        = tostring(aws_rds_cluster.this.port)
    dbname      = aws_rds_cluster.this.database_name
  })
}

# 에이전트의 LangGraph 체크포인트(PostgresSaver) 전용 계정. DB 관리자 계정은 에이전트에 주지 않는다.
# 여기서는 비밀 값만 만든다. DB 안의 계정과 스키마는 README "앱 팀에 전달할 것"의 SQL로 만든다.
# 값은 state에도 남는다(Valkey·Neo4j와 같다). 출력하지 않는다.
resource "random_password" "agent_db" {
  length  = 32
  special = false # 접속 주소(postgresql://)에 그대로 넣을 수 있게
}

resource "aws_secretsmanager_secret" "agent_db" { # nosemgrep: aws-secretsmanager-secret-unencrypted
  tags                    = { Component = "rds" }
  name                    = "${local.name}/agent-db"
  recovery_window_in_days = var.secret_recovery_window_days
  description             = "에이전트 체크포인트 전용 DB 계정(JSON: username, password, host, port, dbname, schema)"
}

resource "aws_secretsmanager_secret_version" "agent_db" {
  secret_id = aws_secretsmanager_secret.agent_db.id
  secret_string = jsonencode({
    username = "venfit_agent"
    password = random_password.agent_db.result
    host     = aws_rds_cluster.this.endpoint # writer. 체크포인트는 쓰기라 reader 주소는 쓰지 않는다
    port     = tostring(aws_rds_cluster.this.port)
    dbname   = aws_rds_cluster.this.database_name
    schema   = "agent_checkpoint"
  })
}

# Phoenix(LLM 추적) 전용 DB 계정과 로그인 비밀 값. 업무 DB(venfit)가 아니라 같은 클러스터의 다른 DB(phoenix)를 쓴다.
# 여기서는 비밀 값만 만든다. DB와 계정은 README "앱 팀에 전달할 것"의 SQL로 만든다.
# 값은 state에도 남는다(agent-db와 같다). 출력하지 않는다.
resource "random_password" "phoenix_db" {
  length  = 32
  special = false # 접속 주소(postgresql://)에 그대로 넣을 수 있게
}

# 로그인 토큰 서명 키. Phoenix 규칙: 32자 이상, 숫자와 소문자를 꼭 넣는다
resource "random_password" "phoenix_secret" {
  length      = 48
  special     = false
  min_lower   = 1
  min_numeric = 1
}

# 첫 관리자(admin@localhost) 비밀번호. Phoenix의 강한 비밀번호 규칙: 12자 이상, 대문자·소문자·숫자·특수문자를 꼭 넣는다
resource "random_password" "phoenix_admin" {
  length           = 24
  override_special = "-_.!"
  min_upper        = 1
  min_lower        = 1
  min_numeric      = 1
  min_special      = 1
}

resource "aws_secretsmanager_secret" "phoenix" { # nosemgrep: aws-secretsmanager-secret-unencrypted
  tags                    = { Component = "rds" }
  name                    = "${local.name}/phoenix"
  recovery_window_in_days = var.secret_recovery_window_days
  description             = "Phoenix DB 계정과 로그인 비밀 값(JSON: db_username, db_password, db_host, db_port, db_name, phoenix_secret, admin_initial_password)"
}

resource "aws_secretsmanager_secret_version" "phoenix" {
  secret_id = aws_secretsmanager_secret.phoenix.id
  secret_string = jsonencode({
    db_username            = "venfit_phoenix"
    db_password            = random_password.phoenix_db.result
    db_host                = aws_rds_cluster.this.endpoint # writer. 추적 기록을 쓴다
    db_port                = tostring(aws_rds_cluster.this.port)
    db_name                = "phoenix"
    phoenix_secret         = random_password.phoenix_secret.result
    admin_initial_password = random_password.phoenix_admin.result
  })
}

# Grafana "모델 비용" 화면용 읽기 전용 DB 계정. 업무 DB의 llm_usage에서 정해진 열만 읽는다(README SQL).
resource "random_password" "grafana_db" {
  length  = 32
  special = false # Grafana 설정 파일이 $로 시작하는 값을 변수로 읽으므로 특수문자를 쓰지 않는다
}

resource "aws_secretsmanager_secret" "grafana_db" { # nosemgrep: aws-secretsmanager-secret-unencrypted
  tags                    = { Component = "rds" }
  name                    = "${local.name}/grafana-db"
  recovery_window_in_days = var.secret_recovery_window_days
  description             = "Grafana 읽기 전용 DB 계정(JSON: username, password, host, port, dbname)"
}

resource "aws_secretsmanager_secret_version" "grafana_db" {
  secret_id = aws_secretsmanager_secret.grafana_db.id
  secret_string = jsonencode({
    username = "venfit_grafana_ro"
    password = random_password.grafana_db.result
    host     = aws_rds_cluster.this.reader_endpoint # reader. 화면 조회가 업무 쓰기를 방해하지 않게
    port     = tostring(aws_rds_cluster.this.port)
    dbname   = aws_rds_cluster.this.database_name
  })
}
