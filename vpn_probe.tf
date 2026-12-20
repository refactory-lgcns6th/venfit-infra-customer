# 사전 점검 전용 VPN 시험 EC2 (enable_vpn_probe = true 일 때만, 기본 false)
# EKS·Aurora 없이 VPC·VPN·시연 EC2와 함께 띄워 VPN 양쪽 방향을 시험한다(scripts/precheck/35_vpn_lab.sh).
#   시연 EC2 -> VPN -> 이 EC2 8080 (온프레미스에서 벤핏으로: 팀원 -> 내부 ALB 흉내)
#   이 EC2 -> VPN -> 시연 EC2 ERP 포트 (벤핏에서 온프레미스로: ERP 어댑터 흉내)
# 12/19 사전 점검에서 터널은 UP인데 양쪽 다 통신이 안 된 원인을 찾으려고 만들었다.
# 비용: t3.micro 시간당 약 0.013 USD(서울). 본 배포(edu)에서는 켜지 않는다.

data "aws_ssm_parameter" "al2023" {
  count = var.enable_vpn_probe ? 1 : 0
  name  = "/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-x86_64"
}

resource "aws_security_group" "vpn_probe" {
  count       = var.enable_vpn_probe ? 1 : 0
  tags        = { Component = "vpn" }
  name        = "${local.name}-vpn-probe"
  description = "VPN probe: 8080 and ping from on-prem CIDR only"
  vpc_id      = module.vpc.vpc_id

  ingress {
    description = "Probe HTTP from on-prem over VPN"
    protocol    = "tcp"
    from_port   = 8080
    to_port     = 8080
    cidr_blocks = [var.onprem_cidr]
  }

  ingress {
    description = "Ping from on-prem over VPN"
    protocol    = "icmp"
    from_port   = -1
    to_port     = -1
    cidr_blocks = [var.onprem_cidr]
  }

  egress {
    description = "VPN to on-prem, SSM via NAT"
    protocol    = "-1"
    from_port   = 0
    to_port     = 0
    cidr_blocks = ["0.0.0.0/0"]
  }
}

resource "aws_iam_role" "vpn_probe" {
  count              = var.enable_vpn_probe ? 1 : 0
  name               = "${local.name}-vpn-probe"
  assume_role_policy = data.aws_iam_policy_document.ec2_assume.json
}

resource "aws_iam_role_policy_attachment" "vpn_probe_ssm" {
  count      = var.enable_vpn_probe ? 1 : 0
  role       = aws_iam_role.vpn_probe[0].name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_instance_profile" "vpn_probe" {
  count = var.enable_vpn_probe ? 1 : 0
  name  = "${local.name}-vpn-probe"
  role  = aws_iam_role.vpn_probe[0].name
}

resource "aws_instance" "vpn_probe" {
  count                  = var.enable_vpn_probe ? 1 : 0
  ami                    = data.aws_ssm_parameter.al2023[0].value
  instance_type          = "t3.micro"
  subnet_id              = module.vpc.private_subnets[0]
  vpc_security_group_ids = [aws_security_group.vpn_probe[0].id]
  iam_instance_profile   = aws_iam_instance_profile.vpn_probe[0].name

  root_block_device {
    volume_type = "gp3"
    encrypted   = true
    tags        = { Component = "vpn" }
  }

  metadata_options {
    http_tokens = "required"
  }

  # 8080에서 "VPN_PROBE_OK"를 돌려주는 아주 작은 HTTP 서버(파이썬 표준 라이브러리)
  user_data = <<-EOT
    #!/bin/bash
    mkdir -p /opt/probe && echo VPN_PROBE_OK > /opt/probe/index.html
    cat > /etc/systemd/system/vpn-probe.service <<'UNIT'
    [Unit]
    Description=VPN probe HTTP 8080
    After=network-online.target
    [Service]
    WorkingDirectory=/opt/probe
    ExecStart=/usr/bin/python3 -m http.server 8080
    Restart=always
    [Install]
    WantedBy=multi-user.target
    UNIT
    systemctl daemon-reload
    systemctl enable --now vpn-probe.service
  EOT

  depends_on = [aws_iam_role_policy_attachment.vpn_probe_ssm]

  lifecycle {
    ignore_changes = [ami]
  }

  tags = { Name = "${local.name}-vpn-probe", Component = "vpn" }
}
