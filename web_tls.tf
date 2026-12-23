# 벤핏 화면(내부 ALB) HTTPS 443용 시연 인증서. 자체 서명이라 브라우저 경고가 나온다.
# ALB는 웹 앱 Ingress(venfit-deploy)가 만들고, 이 인증서 ARN을 주석에 적어 쓴다(README "벤핏 화면 HTTPS").
# 실제 고객사는 회사 도메인의 인증서를 쓴다. 개인 키는 state에 남는다.
resource "tls_private_key" "web" {
  count     = var.enable_demo_onprem ? 1 : 0
  algorithm = "RSA"
  rsa_bits  = 2048
}

resource "tls_self_signed_cert" "web" {
  count                 = var.enable_demo_onprem ? 1 : 0
  private_key_pem       = tls_private_key.web[0].private_key_pem
  validity_period_hours = 24 * 90
  allowed_uses          = ["digital_signature", "key_encipherment", "server_auth"]
  dns_names             = ["venfit.demo.internal", "localhost"] # localhost는 SSM 포트 포워딩용

  subject {
    common_name = "venfit.demo.internal"
  }
}

resource "aws_acm_certificate" "web" {
  count            = var.enable_demo_onprem ? 1 : 0
  private_key      = tls_private_key.web[0].private_key_pem
  certificate_body = tls_self_signed_cert.web[0].cert_pem
  tags             = { Name = "${local.name}-web", Component = "demo-onprem" }

  lifecycle {
    create_before_destroy = true # ALB가 쓰는 인증서는 지울 수 없다. 새것을 먼저 만든다
  }
}
