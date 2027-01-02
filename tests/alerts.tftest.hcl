# CloudTrail 보안 경보(alerts.tf)가 켜지는 조건. 가짜 provider라 AWS에 접속하지 않는다
mock_provider "aws" {
  mock_data "aws_iam_policy_document" {
    defaults = { json = "{}" }
  }
}
mock_provider "helm" {}
mock_provider "kubernetes" {}
mock_provider "random" {}
mock_provider "tls" {}

variables {
  phase                       = 1
  eks_public_endpoint_cidrs   = ["192.0.2.1/32"]
  install_k8s_addons          = false
  enable_budget               = false
  aws_alert_slack_webhook_url = "https://example.com/webhook"
}

run "webhook" {
  command = plan
  plan_options {
    target = [aws_cloudwatch_metric_alarm.trail]
  }
  assert {
    condition     = length(aws_cloudwatch_metric_alarm.trail) == 4
    error_message = "웹훅이 있으면 경보 4개를 만든다"
  }
  assert {
    condition     = alltrue([for f in aws_cloudwatch_log_metric_filter.trail : length(f.pattern) <= 1024])
    error_message = "찾는 식은 1024자까지다"
  }
}

run "no_webhook" {
  command = plan
  plan_options {
    target = [aws_cloudwatch_metric_alarm.trail]
  }
  variables {
    aws_alert_slack_webhook_url = ""
  }
  assert {
    condition     = length(aws_cloudwatch_metric_alarm.trail) == 0
    error_message = "웹훅이 비면 경보를 만들지 않는다"
  }
}

run "no_cloudtrail" {
  command = plan
  plan_options {
    target = [aws_cloudwatch_metric_alarm.trail]
  }
  variables {
    enable_cloudtrail = false
  }
  assert {
    condition     = length(aws_cloudwatch_metric_alarm.trail) == 0
    error_message = "CloudTrail을 끄면 경보를 만들지 않는다"
  }
}
