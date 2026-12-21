# 운영 주차(작업 지시 v9 PR 13). var.phase 하나로 아래를 함께 바꾼다.
#
# | 항목              | phase = 1 (1/12~15)          | phase = 2 (1/18~22)            |
# |-------------------|------------------------------|--------------------------------|
# | Aurora 인스턴스   | writer a, reader b           | + reader c                     |
# | Neptune 인스턴스  | primary a                    | + replica b, c                 |
# | NAT 게이트웨이    | a 1개(b·c도 NAT a로 나감)    | 영역마다 1개, 각자 NAT로       |
# | 노드 그룹 대수    | Spot 6 / 온디맨드 0          | Spot 0 / 온디맨드 6            |
# | 스케줄 노드 대상  | Spot 그룹 6대                | 온디맨드 그룹 6대              |
#
# 1→2→1로 바꿔도 남는 자원을 다시 만들지 않게 한 방법(replace 없음):
#   - Aurora reader·Neptune replica는 영역 키("b", "c")를 for_each 키로 쓴다. c를 더하거나 빼도 b의 주소는 그대로다.
#     writer·primary(a)는 따로 둔 리소스라 phase와 관계없다.
#   - NAT: VPC 모듈은 count로 NAT·EIP·프라이빗 라우팅 테이블을 만든다(single이면 1개, 영역마다면 3개).
#     a는 언제나 [0]이라 그대로 있고 [1]·[2]만 생기거나 없어진다. b·c 서브넷의 라우팅 테이블 연결은
#     route_table_id만 바뀐다(aws_route_table_association은 그 자리에서 바꾼다, 다시 만들지 않는다).
#     S3 엔드포인트 연결과 VPN 경로 전파는 network.tf에서 영역 글자 키("a", "b", "c")로 만든다. a는 그대로, b·c만 생기거나
#     없어진다. 모듈의 count 방식(전파)이나 목록 속성(엔드포인트)으로 두면 1→2 때 a의 전파가 꺼지고(#124),
#     2→1 때 엔드포인트 수정이 지운 테이블로 실패했다(#125, 12/21 사전 점검).
#   - 노드 그룹 두 개(spot, on_demand)는 처음부터 둘 다 있다. 대수만 바뀌고 그룹은 교체되지 않는다.
#     EKS 모듈 v20은 desired_size 변경을 무시하므로, 바뀌는 것은 ASG 예약 조정(schedule.tf)의 desired 값뿐이다.
#     안 쓰는 그룹도 08:50·18:00 예약을 0으로 남긴다(전환 날 켜져 있던 Spot 노드가 밤새 남지 않게).
#
# 주의: Aurora·Neptune은 중지된 클러스터에 인스턴스를 더할 수 없다. 1/15(금) 16시(켜져 있을 때) apply 한다(README "1/15 주차 전환").
locals {
  phase2 = var.phase == 2

  nat_per_az           = local.phase2
  aurora_reader_keys   = local.phase2 ? ["b", "c"] : ["b"]
  neptune_replica_keys = local.phase2 ? ["b", "c"] : []

  node_count           = 6 # 근무시간 노드 수(영역마다 2대)
  node_spot_count      = local.phase2 ? 0 : local.node_count
  node_on_demand_count = local.phase2 ? local.node_count : 0
}
