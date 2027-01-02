# 평일 근무시간(09:00~18:00, Asia/Seoul)에만 켜는 자원
#   노드     : 08:50 그룹마다 desired = node_spot_count / node_on_demand_count(합계 6) / 18:00 desired 0
#              (ASG 예약 조정. EventBridge Scheduler·IAM 역할 없이 ASG가 직접 한다)
#   Aurora   : 08:40 시작 / 18:00 중지, 클러스터 단위(writer·reader 모두) (EventBridge Scheduler)
#              중지된 동안에는 인스턴스를 더하거나 뺄 수 없다. 중지된 클러스터는 7일 뒤 자동으로 켜진다. 이 기간(평일만 끔)에는 해당 없음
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
  # 노드 그룹 하나에 ASG 하나가 생긴다(spot, on_demand)
  node_asg_names = {
    for k, _ in local.node_groups : k => module.eks.eks_managed_node_groups[k].node_group_autoscaling_group_names[0]
  }
}
