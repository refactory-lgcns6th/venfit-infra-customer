# ---------- AWS 이벤트 → Slack ----------
# GuardDuty 탐지, AWS Backup 실패, CloudTrail 기록으로 만든 보안 경보를 EventBridge가 Slack 수신 웹훅으로 바로 보낸다(API 대상).
# Lambda·SNS 없이 EventBridge만 쓴다: 코드가 없고, 요금은 호출 100만 건당 0.20 USD 수준이다.
# 웹훅 주소는 비밀이라 코드에 두지 않는다. envs/<환경>.tfvars(커밋 금지)의 aws_alert_slack_webhook_url로 넣고,
# 비우면 이 파일의 자원을 만들지 않는다. 주소는 state에 남는다(VPN 사전 공유 키와 같다. state 버킷은 비공개·암호화).
# 출처: https://docs.aws.amazon.com/eventbridge/latest/userguide/eb-api-destinations.html
#       https://docs.aws.amazon.com/guardduty/latest/ug/guardduty_findings_eventbridge.html
#       https://docs.aws.amazon.com/aws-backup/latest/devguide/eventbridge.html
#       https://docs.aws.amazon.com/AmazonCloudWatch/latest/monitoring/cloudwatch-and-eventbridge.html
locals {
  # 주소가 있는지만 본다(주소 자체는 민감 값으로 남는다)
  aws_alerts_enabled = nonsensitive(var.aws_alert_slack_webhook_url != "")

  aws_alert_rules = {
    guardduty = {
      description = "GuardDuty 탐지(심각도 ${var.guardduty_alert_min_severity} 이상)"
      pattern = {
        source        = ["aws.guardduty"]
        "detail-type" = ["GuardDuty Finding"]
        detail        = { severity = [{ numeric = [">=", var.guardduty_alert_min_severity] }] }
      }
      paths    = { severity = "$.detail.severity", type = "$.detail.type", title = "$.detail.title" }
      template = "{\"text\": \":rotating_light: [${local.name}] GuardDuty 심각도 <severity> <type>: <title>\"}"
    }
    backup = {
      description = "AWS Backup 작업 실패·중단·만료"
      pattern = {
        source        = ["aws.backup"]
        "detail-type" = ["Backup Job State Change"]
        detail        = { state = ["FAILED", "ABORTED", "EXPIRED"] }
      }
      paths    = { state = "$.detail.state", job = "$.detail.backupJobId" }
      template = "{\"text\": \":warning: [${local.name}] AWS Backup 작업 <state>: <job>\"}"
    }
    trail = {
      description = "CloudTrail 기록으로 만든 보안 경보"
      pattern = {
        source        = ["aws.cloudwatch"]
        "detail-type" = ["CloudWatch Alarm State Change"]
        detail = {
          alarmName = [{ prefix = local.trail_alarm_prefix }]
          state     = { value = ["ALARM"] }
        }
      }
      paths    = { description = "$.detail.configuration.description", time = "$.time" }
      template = "{\"text\": \":rotating_light: [${local.name}] <description> (<time>). 누가 했는지는 로그 그룹 /${local.name}/cloudtrail\"}"
    }
  }

  # CloudTrail 기록에서 찾을 것. EventBridge로 바로 받지 않는 이유: IAM 같은 전역 서비스의 기록은 다른 리전에 남아
  # 서울의 규칙에 걸리지 않을 수 있다. 다중 리전 트레일의 로그 그룹에는 모든 리전 기록이 모인다.
  # root, iam(정책 부분), login의 찾는 식은 AWS Security Hub CloudWatch.1·4·6을 따른다.
  # https://docs.aws.amazon.com/securityhub/latest/userguide/cloudwatch-controls.html
  trail_alarm_prefix = "${local.name}-trail-"
  trail_alarms = {
    root = {
      description = "루트 계정 사용"
      threshold   = 1
      pattern     = "{ $.userIdentity.type = \"Root\" && $.userIdentity.invokedBy NOT EXISTS && $.eventType != \"AwsServiceEvent\" }"
    }
    iam = {
      description = "IAM 권한·사용자·키 변경"
      threshold   = 1
      pattern = "{ ($.eventSource = iam.amazonaws.com) && (${join(" || ", [for e in [
        "PutUserPolicy", "PutRolePolicy", "PutGroupPolicy", "DeleteUserPolicy", "DeleteRolePolicy", "DeleteGroupPolicy",
        "AttachUserPolicy", "AttachRolePolicy", "AttachGroupPolicy", "DetachUserPolicy", "DetachRolePolicy", "DetachGroupPolicy",
        "CreatePolicy", "DeletePolicy", "CreatePolicyVersion", "DeletePolicyVersion", "SetDefaultPolicyVersion", "UpdateAssumeRolePolicy",
        "CreateUser", "CreateAccessKey", "UpdateAccessKey", "CreateLoginProfile", "UpdateLoginProfile", "AddUserToGroup", "DeactivateMFADevice",
      ] : "($.eventName = ${e})"])}) }"
    }
    audit = {
      description = "감사 기록·탐지·백업 보호 해제 시도"
      threshold   = 1
      pattern = "{ ${join(" || ", concat(
        [for e in [
          "StopLogging", "DeleteTrail", "UpdateTrail", "PutEventSelectors", "DeleteFlowLogs", "DeleteDetector", "UpdateDetector",
          "DeleteBackupVaultLockConfiguration", "DeleteAlarms", "DeleteMetricFilter",
        ] : "($.eventName = ${e})"],
        [for b in ["audit", "cloudtrail"] :
          "(($.eventName = *BucketPolicy || $.eventName = *BucketLifecycle*) && $.eventName != Get* && $.requestParameters.bucketName = \"${local.name}-${b}-*\")"
        ],
      ))} }"
    }
    login = {
      description = "콘솔 로그인 5분 안에 3번 이상 실패"
      threshold   = 3
      pattern     = "{ ($.eventName = ConsoleLogin) && ($.errorMessage = \"Failed authentication\") }"
    }
  }
}

# API 대상은 연결(인증)을 꼭 요구한다. Slack 수신 웹훅은 주소 자체가 인증이라 헤더 값은 쓰이지 않는다.
resource "aws_cloudwatch_event_connection" "slack" {
  count              = local.aws_alerts_enabled ? 1 : 0
  name               = "${local.name}-slack"
  description        = "Slack 수신 웹훅(주소가 인증이라 이 헤더는 쓰이지 않는다)"
  authorization_type = "API_KEY"
  auth_parameters {
    api_key {
      key   = "X-Venfit-Alert"
      value = "slack-incoming-webhook"
    }
  }
}

resource "aws_cloudwatch_event_api_destination" "slack" {
  count                            = local.aws_alerts_enabled ? 1 : 0
  name                             = "${local.name}-slack"
  connection_arn                   = aws_cloudwatch_event_connection.slack[0].arn
  invocation_endpoint              = var.aws_alert_slack_webhook_url
  http_method                      = "POST"
  invocation_rate_limit_per_second = 1
}

data "aws_iam_policy_document" "events_slack_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["events.amazonaws.com"]
    }
  }
}

data "aws_iam_policy_document" "events_slack" {
  count = local.aws_alerts_enabled ? 1 : 0
  statement {
    actions   = ["events:InvokeApiDestination"]
    resources = [aws_cloudwatch_event_api_destination.slack[0].arn]
  }
}

resource "aws_iam_role" "events_slack" {
  count              = local.aws_alerts_enabled ? 1 : 0
  name               = "${local.name}-events-slack"
  assume_role_policy = data.aws_iam_policy_document.events_slack_assume.json
  tags               = { Component = "security" }
}

resource "aws_iam_role_policy" "events_slack" {
  count  = local.aws_alerts_enabled ? 1 : 0
  name   = "invoke-slack"
  role   = aws_iam_role.events_slack[0].id
  policy = data.aws_iam_policy_document.events_slack[0].json
}

resource "aws_cloudwatch_event_rule" "aws_alert" {
  for_each      = { for k, v in local.aws_alert_rules : k => v if local.aws_alerts_enabled }
  name          = "${local.name}-alert-${each.key}"
  description   = each.value.description
  event_pattern = jsonencode(each.value.pattern)
  tags          = { Component = "security" }
}

resource "aws_cloudwatch_event_target" "aws_alert" {
  for_each  = aws_cloudwatch_event_rule.aws_alert
  rule      = each.value.name
  target_id = "slack"
  arn       = aws_cloudwatch_event_api_destination.slack[0].arn
  role_arn  = aws_iam_role.events_slack[0].arn

  input_transformer {
    input_paths    = local.aws_alert_rules[each.key].paths
    input_template = local.aws_alert_rules[each.key].template
  }

  retry_policy {
    maximum_event_age_in_seconds = 3600
    maximum_retry_attempts       = 3
  }
}

# ---------- CloudTrail 로그 → 경보 ----------
# 경보에 동작을 달지 않는다. 상태가 바뀌면 CloudWatch가 EventBridge로 알려 위 규칙(trail)이 Slack으로 보낸다.
resource "aws_cloudwatch_log_metric_filter" "trail" {
  for_each       = { for k, v in local.trail_alarms : k => v if var.enable_cloudtrail && local.aws_alerts_enabled }
  name           = "${local.trail_alarm_prefix}${each.key}"
  log_group_name = aws_cloudwatch_log_group.cloudtrail[0].name
  pattern        = each.value.pattern

  metric_transformation {
    namespace = "${local.name}/security"
    name      = each.key
    value     = "1"
  }
}

resource "aws_cloudwatch_metric_alarm" "trail" {
  for_each            = aws_cloudwatch_log_metric_filter.trail
  alarm_name          = each.value.name
  alarm_description   = local.trail_alarms[each.key].description
  namespace           = "${local.name}/security"
  metric_name         = each.key
  statistic           = "Sum"
  period              = 300
  evaluation_periods  = 1
  comparison_operator = "GreaterThanOrEqualToThreshold"
  threshold           = local.trail_alarms[each.key].threshold
  treat_missing_data  = "notBreaching" # 걸린 기록이 없으면 지표도 없다
  tags                = { Component = "security" }
}
