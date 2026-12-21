# 평일 근무시간(09:00~18:00, Asia/Seoul)에만 켜는 자원
#   노드     : 08:50 그룹마다 desired = node_spot_count / node_on_demand_count(합계 6) / 18:00 desired 0
#              (ASG 예약 조정. EventBridge Scheduler·IAM 역할 없이 ASG가 직접 한다)
#   Aurora   : 08:40 시작 / 18:00 중지, 클러스터 단위(writer·reader 모두) (EventBridge Scheduler)
#   Neptune  : Aurora와 같다(primary·replica 모두). 중지된 동안에는 인스턴스를 더하거나 뺄 수 없다
#              중지된 클러스터는 7일 뒤 자동으로 켜진다. 이 기간(평일만 끔)에는 해당 없음
#   시연 EC2 : 08:40 시작 / 18:00 중지 (EventBridge Scheduler, enable_demo_onprem 일 때)
# EKS 컨트롤 플레인, NAT 3개, ALB, VPN은 1/12~1/22 동안 계속 켜 둔다(1/23 전체 삭제).
# 이 기간에는 평일 공휴일이 없다.
#
# 시연·리허설 날 늦게 끄기(work_hours_late_stops = { "2027-01-21" = "20:00" }):
#   그 날짜는 18:00 정기 중지에서 빠지고(정기 중지가 운영 기간 work_hours_period의 평일 날짜 목록이 된다)
#   적은 시각에 노드·Aurora·시연 EC2를 멈춘다. 비어 있으면 지금처럼 평일 18:00.
# 사전 점검 일회성 시험(work_hours_test = { stop = "2026-12-22T15:30", start = "2026-12-22T15:45" }):
#   enable_work_hours_schedule와 따로 한 번 멈추고 한 번 켠다. 기본 null(만들지 않음).
# 한 번만 도는 동작도 ASG는 "해마다 그 날짜" 반복 예약으로 만든다. 일회성 예약은 실행 뒤 AWS가 지워서
# 다음 apply가 지난 시각으로 다시 만들려다 실패하기 때문이다(1/23에 전부 지우므로 다음 해는 오지 않는다).
# EventBridge Scheduler의 at() 일정은 실행 뒤에도 남는다(action_after_completion 기본 NONE).

locals {
  schedule_tz = "Asia/Seoul"
  # 노드 그룹 하나에 ASG 하나가 생긴다(spot, on_demand)
  node_asg_names = {
    for k, _ in local.node_groups : k => module.eks.eks_managed_node_groups[k].node_group_autoscaling_group_names[0]
  }

  # ---- 18:00 정기 중지: 늦출 날이 없으면 평일 전부, 있으면 운영 기간의 평일에서 그 날을 뺀 날짜 목록 ----
  late_stops = var.enable_work_hours_schedule ? var.work_hours_late_stops : {}
  period_days = [
    for i in range(31) : formatdate("YYYY-MM-DD", timeadd("${var.work_hours_period.start}T00:00:00Z", "${i * 24}h"))
  ]
  regular_stop_days = [
    for d in local.period_days : tonumber(substr(d, 8, 2))
    if timecmp("${d}T00:00:00Z", "${var.work_hours_period.end}T00:00:00Z") <= 0
    && !contains(["Sat", "Sun"], formatdate("EEE", "${d}T00:00:00Z"))
    && !contains(keys(local.late_stops), d)
  ]
  period_month    = tonumber(substr(var.work_hours_period.start, 5, 2))
  period_year     = substr(var.work_hours_period.start, 0, 4)
  stop_dom        = join(",", local.regular_stop_days)
  stop_cron_asg   = length(local.late_stops) == 0 ? "0 18 * * 1-5" : "0 18 ${local.stop_dom} ${local.period_month} *"
  stop_cron_sched = length(local.late_stops) == 0 ? "cron(0 18 ? * MON-FRI *)" : "cron(0 18 ${local.stop_dom} ${local.period_month} ? ${local.period_year})"

  # ---- 날짜 하나에만 도는 중지·시작: 늦게 끄기 + 사전 점검 시험. at = "YYYY-MM-DDTHH:MM" (Asia/Seoul) ----
  once_actions = merge(
    { for d, t in local.late_stops : "late-stop-${d}" => { at = "${d}T${t}", stop = true } },
    var.work_hours_test == null ? {} : {
      "test-stop"  = { at = var.work_hours_test.stop, stop = true }
      "test-start" = { at = var.work_hours_test.start, stop = false }
    },
  )
  # ASG 반복식 "분 시 일 월 *" (해마다 그 날짜 그 시각)
  once_node_actions = merge([
    for a, v in local.once_actions : {
      for g, gv in local.node_groups : "${g}-${a}" => {
        group      = g
        name       = "${local.name}-nodes-${replace(g, "_", "-")}-${a}"
        recurrence = "${tonumber(substr(v.at, 14, 2))} ${tonumber(substr(v.at, 11, 2))} ${tonumber(substr(v.at, 8, 2))} ${tonumber(substr(v.at, 5, 2))} *"
        min        = v.stop ? 0 : var.node_min
        desired    = v.stop ? 0 : gv.count
      }
    }
  ]...)

  scheduler_enabled = var.enable_work_hours_schedule || var.work_hours_test != null
}

# ---------- 노드: ASG 예약 조정 ----------
# EKS 모듈 v20은 노드 그룹의 desired_size 변경을 무시한다(ignore_changes).
# 그래서 apply를 다시 해도 스케줄이 바꾼 노드 수를 되돌리지 않는다.
# 대수를 옮기면(node_spot_count·node_on_demand_count) 이 예약 값만 바뀌고, 다음 08:50에 반영된다.
resource "aws_autoscaling_schedule" "nodes_up" {
  for_each               = var.enable_work_hours_schedule ? local.node_groups : {}
  scheduled_action_name  = "${local.name}-nodes-${replace(each.key, "_", "-")}-up"
  autoscaling_group_name = local.node_asg_names[each.key]
  recurrence             = "50 8 * * 1-5"
  time_zone              = local.schedule_tz
  min_size               = var.node_min
  max_size               = var.node_max
  desired_capacity       = each.value.count
}

resource "aws_autoscaling_schedule" "nodes_down" {
  for_each               = var.enable_work_hours_schedule ? local.node_groups : {}
  scheduled_action_name  = "${local.name}-nodes-${replace(each.key, "_", "-")}-down"
  autoscaling_group_name = local.node_asg_names[each.key]
  recurrence             = local.stop_cron_asg
  time_zone              = local.schedule_tz
  min_size               = 0
  max_size               = var.node_max
  desired_capacity       = 0

  lifecycle {
    precondition {
      condition     = length(local.regular_stop_days) > 0
      error_message = "work_hours_period 안에 18:00에 멈출 평일이 하나도 없다(전부 work_hours_late_stops에 들어 있다)."
    }
  }
}

# 늦게 끄기·사전 점검 시험: 그 날짜에만 도는 노드 예약 조정
resource "aws_autoscaling_schedule" "nodes_once" {
  for_each               = local.once_node_actions
  scheduled_action_name  = each.value.name
  autoscaling_group_name = local.node_asg_names[each.value.group]
  recurrence             = each.value.recurrence
  time_zone              = local.schedule_tz
  min_size               = each.value.min
  max_size               = var.node_max
  desired_capacity       = each.value.desired
}

# ---------- Aurora·시연 EC2: EventBridge Scheduler (universal target) ----------
data "aws_iam_policy_document" "work_hours_scheduler_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["scheduler.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [local.account_id]
    }
    # 이 계정 기본 스케줄 그룹의 스케줄만 역할을 쓸 수 있다. Scheduler가 넘기는 aws:SourceArn은 스케줄이 아니라 스케줄 그룹 ARN이다
    condition {
      test     = "ArnLike"
      variable = "aws:SourceArn"
      values   = ["arn:aws:scheduler:${var.region}:${local.account_id}:schedule-group/default"]
    }
  }
}

resource "aws_iam_role" "work_hours_scheduler" {
  count              = local.scheduler_enabled ? 1 : 0
  name               = "${local.name}-work-hours-scheduler"
  assume_role_policy = data.aws_iam_policy_document.work_hours_scheduler_assume.json
}

# 해당 자원의 시작·중지 권한만 준다
data "aws_iam_policy_document" "work_hours_scheduler" {
  statement {
    sid       = "StartStopAurora"
    actions   = ["rds:StartDBCluster", "rds:StopDBCluster"]
    resources = [aws_rds_cluster.this.arn]
  }

  # Neptune 관리 API도 rds: 작업 이름을 쓴다(클러스터 ARN arn:aws:rds:...:cluster:<이름>)
  statement {
    sid       = "StartStopNeptune"
    actions   = ["rds:StartDBCluster", "rds:StopDBCluster"]
    resources = [aws_neptune_cluster.this.arn]
  }

  dynamic "statement" {
    for_each = var.enable_demo_onprem ? [1] : []
    content {
      sid       = "StartStopDemoOnprem"
      actions   = ["ec2:StartInstances", "ec2:StopInstances"]
      resources = [aws_instance.demo_onprem[0].arn]
    }
  }
}

resource "aws_iam_role_policy" "work_hours_scheduler" {
  count  = local.scheduler_enabled ? 1 : 0
  name   = "start-stop"
  role   = aws_iam_role.work_hours_scheduler[0].id
  policy = data.aws_iam_policy_document.work_hours_scheduler.json
}

locals {
  # 시작·중지할 대상. input은 미리 JSON 문자열로 만들어 모든 항목의 타입을 같게 둔다
  # (조건식 `? {...} : {}`은 tflint가 타입을 맞추지 못해 for 필터로 쓴다)
  sched_targets = merge(
    {
      db = {
        start = "arn:aws:scheduler:::aws-sdk:rds:startDBCluster"
        stop  = "arn:aws:scheduler:::aws-sdk:rds:stopDBCluster"
        input = jsonencode({ DbClusterIdentifier = aws_rds_cluster.this.cluster_identifier })
      }
      neptune = {
        start = "arn:aws:scheduler:::aws-sdk:neptune:startDBCluster"
        stop  = "arn:aws:scheduler:::aws-sdk:neptune:stopDBCluster"
        input = jsonencode({ DbClusterIdentifier = aws_neptune_cluster.this.cluster_identifier })
      }
    },
    {
      for k in ["demo-onprem"] : k => {
        start = "arn:aws:scheduler:::aws-sdk:ec2:startInstances"
        stop  = "arn:aws:scheduler:::aws-sdk:ec2:stopInstances"
        input = jsonencode({ InstanceIds = aws_instance.demo_onprem[*].id })
      } if var.enable_demo_onprem
    },
  )

  # 이름 = "${local.name}-<키>". 정기 일정 키(db-start 등)는 그대로 둔다
  work_hours_targets = merge(
    var.enable_work_hours_schedule ? merge([
      for t, v in local.sched_targets : {
        "${t}-start" = { expr = "cron(40 8 ? * MON-FRI *)", arn = v.start, input = v.input }
        "${t}-stop"  = { expr = local.stop_cron_sched, arn = v.stop, input = v.input }
      }
    ]...) : {},
    merge(flatten([
      for a, o in local.once_actions : [
        for t, v in local.sched_targets : {
          "${t}-${a}" = { expr = "at(${o.at}:00)", arn = o.stop ? v.stop : v.start, input = v.input }
        }
      ]
    ])...),
  )
}

resource "aws_scheduler_schedule" "work_hours" {
  for_each = local.work_hours_targets

  name                         = "${local.name}-${each.key}"
  schedule_expression          = each.value.expr
  schedule_expression_timezone = local.schedule_tz

  flexible_time_window {
    mode = "OFF"
  }

  target {
    arn      = each.value.arn
    role_arn = aws_iam_role.work_hours_scheduler[0].arn
    input    = each.value.input

    retry_policy {
      maximum_retry_attempts = 2
    }
  }
}
