# 시연용 온프레미스 (enable_demo_onprem = true 일 때만), 클라우드 아키텍처 v2.2
# 같은 계정에 VPC를 따로 만들고, EC2 1대가 고객사 전산실 역할을 한다.
#   - strongSwan: 회사 VPN 장비 (EIP = 회사의 고정 공인 IP)
#   - 가상 고객사 도담·VDF의 ERP 2종 (docker compose). 벤핏 하나가 ERP 연동 설정만 바꿔 차례로 시험한다
#   - Keycloak: 회사 SSO
#   - 메일 서버(Mailpit): 회사 메일. 견적 메일은 ERP 어댑터가 VPN 너머 이 서버로 보낸다
#
#   EKS(ERP 어댑터) -> 가상 프라이빗 게이트웨이 -> Site-to-Site VPN -> 시연 EC2(ERP API, Keycloak, 메일)
#   EKS(백엔드) -> 같은 VPN -> 시연 EC2의 Keycloak(HTTPS 8443, 로그인·토큰 교환)
#   팀원 노트북 -> SSM 포트 포워딩 -> 시연 EC2 -> VPN -> 내부 ALB / Keycloak
#
# 고객사 VPC와는 VPN으로만 연결한다. VPC 피어링은 쓰지 않는다. SSH는 열지 않는다(SSM으로 접속).
# EC2에서 strongSwan을 내리면 ERP 호출이 바로 막힌다("고객사가 VPN을 끊으면 차단" 장면).

locals {
  # venfit-deploy 네트워크 정책이 이 주소 하나만 허용한다. EC2를 새로 만들어도 바뀌지 않게 고정한다
  demo_onprem_ip = cidrhost(cidrsubnet(var.onprem_cidr, 8, 0), 10)

  # 백엔드가 Keycloak을 부르는 이름. 인증서·KC_HOSTNAME·발급자(iss)·CoreDNS(eks.tf)가 같은 이름을 쓴다
  demo_keycloak_host = "keycloak.demo.internal"
}
