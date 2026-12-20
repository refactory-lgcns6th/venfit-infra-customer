#!/usr/bin/env bash
# 35. VPN만 따로 띄워 시험한다(사전 점검 전용). EKS·Aurora·ES 없이 VPC·VPN·시연 EC2 + 시험 EC2만 만든다.
# 12/19 사전 점검에서 터널은 UP인데 양쪽 방향 모두 통신이 안 됐다. 그 원인을 싸게(시간당 약 0.3 USD) 찾으려고 만들었다.
#
# 사용: AWS_PROFILE=<프로필> scripts/precheck/35_vpn_lab.sh <up|test|down> [--env precheck] [--dry-run] [--yes]
#   up    plan → 사람 확인 → apply (-target으로 VPN 관련 자원만, enable_vpn_probe=true)
#   test  양쪽 방향 시험 + 진단을 precheck-results/<환경>/vpn-lab/ 에 남긴다(여러 번 돌려도 된다)
#   down  같은 대상만 지운다. state에 다른 자원(본체)이 있으면 멈춘다
# 준비: envs/<환경>.tfvars, backend.<환경>.hcl (10_bootstrap.sh)
ACTION="${1:-}"
case "$ACTION" in
  up|test|down) shift ;;
  -h|--help) sed -n '2,9p' "$0"; exit 0 ;;
  *) echo "첫 인자는 up, test, down 중 하나" >&2; exit 2 ;;
esac
# shellcheck source=scripts/precheck/lib.sh
source "$(dirname "$0")/lib.sh"
parse_args "$@"
[ "$ENV_NAME" = "precheck" ] || { echo "VPN 시험은 사전 점검(--env precheck)에서만 한다" >&2; exit 2; }
confirm_account

cd "$REPO_ROOT"
if [ "$DRY_RUN" -eq 0 ]; then
  [ -f "$VAR_FILE" ] || { echo "${VAR_FILE}이 없다" >&2; exit 1; }
  [ -f "$BACKEND_FILE" ] || { echo "${BACKEND_FILE}이 없다. 10_bootstrap.sh를 먼저 돌린다." >&2; exit 1; }
fi
LAB_DIR="${RESULTS_DIR}/vpn-lab"
if [ "$DRY_RUN" -eq 1 ]; then LAB_DIR=$(mktemp -d); else mkdir -p "$LAB_DIR"; fi

# VPN 시험에 필요한 자원만. 의존하는 자원(고객 게이트웨이, EIP, 보안 그룹, 역할 등)은 Terraform이 따라 만든다
TARGETS=(
  module.vpc
  aws_vpn_connection_route.onprem
  aws_secretsmanager_secret_version.vpn
  aws_internet_gateway.demo_onprem
  aws_route_table_association.demo_onprem
  aws_eip_association.demo_onprem
  aws_instance.vpn_probe
)
TARGET_ARGS=()
for t in "${TARGETS[@]}"; do TARGET_ARGS+=("-target=${t}"); done
LAB_VARS=(-var enable_vpn_probe=true -var install_k8s_addons=false)

run terraform init -input=false -reconfigure -backend-config="$BACKEND_FILE" >/dev/null

if [ "$ACTION" = "up" ]; then
  require_wipe_values
  purge_planned_secrets
  t0=$(date +%s)
  run terraform plan -input=false -var-file="$VAR_FILE" "${LAB_VARS[@]}" "${TARGET_ARGS[@]}" -out=vpn-lab.tfplan
  confirm "위 plan을 apply 한다(VPN 시험)."
  run terraform apply -input=false vpn-lab.tfplan
  run rm -f vpn-lab.tfplan
  log "VPN 시험 자원 만들기: $(( $(date +%s) - t0 ))초. 시연 EC2 첫 부팅(ERP 빌드)에 10~15분 걸린다. 그 뒤 test"
  exit 0
fi

if [ "$ACTION" = "down" ]; then
  if [ "$DRY_RUN" -eq 0 ] && grep -qE '^module\.eks\.|^aws_rds_cluster\.' <<< "$(terraform state list 2>/dev/null)"; then
    echo "state에 본체(EKS·Aurora)가 있다. 이 명령은 VPN 시험 자원만 지운다. 본체는 90_destroy.sh로 지운다." >&2
    exit 1
  fi
  confirm "VPN 시험 자원을 지운다."
  t0=$(date +%s)
  run terraform destroy -input=false -auto-approve -var-file="$VAR_FILE" "${LAB_VARS[@]}" "${TARGET_ARGS[@]}"
  purge_planned_secrets
  log "VPN 시험 자원 지우기: $(( $(date +%s) - t0 ))초. 남은 자원은 99_leftovers.sh로 확인"
  exit 0
fi

# ---------- test ----------
DEMO_ID=$(tf_out demo_onprem_instance_id)
DEMO_IP=$(tf_out demo_onprem_private_ip)
PROBE_ID=$(tf_out vpn_probe_instance_id)
PROBE_IP=$(tf_out vpn_probe_private_ip)
VPN_ID=$(tf_out vpn_connection_id)
TUNNEL_LOG=$(tf_out vpn_tunnel_log_group 2>/dev/null || true)
DODAM=$(tf_out_key demo_onprem_endpoints dodam_erp)
VDF=$(tf_out_key demo_onprem_endpoints vdf_erp)

dry_skip() { # dry-run이면 SKIP 기록 후 0
  if [ "$DRY_RUN" -eq 1 ]; then result "$1" SKIP "dry-run"; return 0; fi
  return 1
}

# SSM으로 명령을 돌리고 출력(표준 출력 + 오류)을 돌려준다: ssm_sh <인스턴스> <JSON 배열 문자열>
ssm_sh() {
  if [ "$DRY_RUN" -eq 1 ]; then echo "[dry-run] ssm $1 $2" >&2; printf 'DRY_RUN'; return; fi
  local cid i st
  cid=$(aws ssm send-command --instance-ids "$1" --document-name AWS-RunShellScript \
        --parameters "commands=$2" --query 'Command.CommandId' --output text) || return 0
  for i in $(seq 1 30); do
    sleep 3
    st=$(aws ssm get-command-invocation --command-id "$cid" --instance-id "$1" --query Status --output text 2>/dev/null || true)
    case "$st" in Success|Failed|TimedOut|Cancelled) break ;; esac
    : "$i"
  done
  aws ssm get-command-invocation --command-id "$cid" --instance-id "$1" \
    --query '[StandardOutputContent, StandardErrorContent]' --output text 2>&1 || true
}

log "1. SSM 연결"
for pair in "시연 EC2:${DEMO_ID}" "시험 EC2:${PROBE_ID}"; do
  name="${pair%%:*}"; id="${pair#*:}"
  if dry_skip "SSM ${name}"; then continue; fi
  ping=$(aws ssm describe-instance-information --filters "Key=InstanceIds,Values=${id}" --query 'InstanceInformationList[0].PingStatus' --output text)
  if [ "$ping" = "Online" ]; then result "SSM ${name}" PASS "Online"
  else result "SSM ${name}" FAIL "SSM ${ping}: 몇 분 뒤 다시(시험 EC2는 NAT, 시연 EC2는 인터넷 게이트웨이로 SSM에 붙는다)"; fi
done

log "2. 시연 EC2 첫 부팅"
boot=$(ssm_sh "$DEMO_ID" '["systemctl is-active venfit-demo.service","tail -3 /var/log/venfit-demo-onprem.log"]')
printf '%s\n' "$boot" > "${LAB_DIR}/demo-boot.txt" 2>/dev/null || true
if grep -q '^active' <<< "$boot"; then result "시연 EC2 부팅 스크립트" PASS "venfit-demo.service active"
else result "시연 EC2 부팅 스크립트" FAIL "아직 빌드 중이거나 멈춤: ${LAB_DIR}/demo-boot.txt"; fi

log "3. 터널"
if ! dry_skip "VPN 터널"; then
  aws ec2 describe-vpn-connections --vpn-connection-ids "$VPN_ID" \
    --query 'VpnConnections[0].VgwTelemetry[].[OutsideIpAddress,Status,StatusMessage,AcceptedRouteCount]' --output text > "${LAB_DIR}/telemetry.txt"
  up=$(grep -c $'\tUP\t' "${LAB_DIR}/telemetry.txt" || true)
  if [ "${up:-0}" -ge 1 ]; then result "VPN 터널" PASS "UP ${up}개"; else result "VPN 터널" FAIL "UP 0개: ${LAB_DIR}/telemetry.txt"; fi
fi

log "4. 양쪽 방향"
# 온프레미스 -> 벤핏: 시연 EC2에서 시험 EC2 8080
out=$(ssm_sh "$DEMO_ID" "[\"ping -c 3 -W 2 ${PROBE_IP} | tail -2\",\"curl -s --max-time 8 -o - -w ' HTTP=%{http_code}' http://${PROBE_IP}:8080/\"]")
printf '%s\n' "$out" > "${LAB_DIR}/onprem-to-aws.txt" 2>/dev/null || true
if grep -q 'VPN_PROBE_OK' <<< "$out"; then result "시연 EC2 -> VPN -> 시험 EC2:8080" PASS "응답"
else result "시연 EC2 -> VPN -> 시험 EC2:8080" FAIL "$(tr '\n' ' ' <<< "$out" | cut -c1-160)"; fi
# 벤핏 -> 온프레미스: 시험 EC2에서 시연 ERP 2종
out=$(ssm_sh "$PROBE_ID" "[\"ping -c 3 -W 2 ${DEMO_IP} | tail -2\",\"for u in ${DODAM}/ ${VDF}/; do echo \$u \$(curl -s -o /dev/null --max-time 8 -w %{http_code} \$u); done\"]")
printf '%s\n' "$out" > "${LAB_DIR}/aws-to-onprem.txt" 2>/dev/null || true
if [ "$(grep -cE ' [1-5][0-9]{2}$' <<< "$out")" = "2" ]; then result "시험 EC2 -> VPN -> 시연 ERP 2종" PASS "응답"
else result "시험 EC2 -> VPN -> 시연 ERP 2종" FAIL "$(tr '\n' ' ' <<< "$out" | cut -c1-160)"; fi

log "5. 진단 모으기: ${LAB_DIR}"
if [ "$DRY_RUN" -eq 0 ]; then
  ssm_sh "$DEMO_ID" '["ipsec statusall 2>&1 | tail -30","ip -s xfrm policy","ip -s xfrm state","ip route show table all | grep -v \"^local\\|^broadcast\"","ip rule","sysctl net.ipv4.ip_forward net.ipv4.conf.all.rp_filter net.ipv4.conf.default.rp_filter","iptables -S","iptables -t nat -S","iptables -t mangle -S","docker ps --format \"{{.Names}} {{.Status}} {{.Ports}}\"","ss -ltn"]' > "${LAB_DIR}/demo-diag.txt"
  ssm_sh "$PROBE_ID" '["ip addr","ip route","curl -s --max-time 3 -o /dev/null -w %{http_code} http://127.0.0.1:8080/"]' > "${LAB_DIR}/probe-diag.txt"
  vpc_id=$(aws ec2 describe-instances --instance-ids "$PROBE_ID" --query 'Reservations[0].Instances[0].VpcId' --output text)
  # shellcheck disable=SC2016  # JMESPath 문자열(셸 변수 아님)
  aws ec2 describe-route-tables --filters "Name=vpc-id,Values=${vpc_id}" \
    --query 'RouteTables[].{id:RouteTableId,name:Tags[?Key==`Name`]|[0].Value,routes:Routes[].[DestinationCidrBlock,GatewayId,NatGatewayId,State,Origin]}' --output json > "${LAB_DIR}/route-tables.json" 2>&1 || true
  end=$(date -u '+%Y-%m-%dT%H:%M:%SZ'); start=$(date -u -d '-40 min' '+%Y-%m-%dT%H:%M:%SZ' 2>/dev/null || date -u -v-40M '+%Y-%m-%dT%H:%M:%SZ')
  for m in TunnelDataIn TunnelDataOut; do
    aws cloudwatch get-metric-statistics --namespace AWS/VPN --metric-name "$m" --dimensions "Name=VpnId,Value=${VPN_ID}" \
      --start-time "$start" --end-time "$end" --period 300 --statistics Sum --query 'Datapoints[].[Timestamp,Sum]' --output text \
      | sort > "${LAB_DIR}/metric-${m}.txt" 2>&1 || true
  done
  if [ -n "$TUNNEL_LOG" ]; then
    aws logs filter-log-events --log-group-name "$TUNNEL_LOG" --start-time $(( ($(date +%s) - 3600) * 1000 )) \
      --query 'events[].message' --output text > "${LAB_DIR}/tunnel-log.txt" 2>&1 || true
  fi
  fl=$(aws logs describe-log-groups --log-group-name-prefix "/aws/vpc-flow-log/${vpc_id}" --query 'logGroups[0].logGroupName' --output text 2>/dev/null || true)
  if [ -n "$fl" ] && [ "$fl" != "None" ]; then
    aws logs filter-log-events --log-group-name "$fl" --start-time $(( ($(date +%s) - 3600) * 1000 )) \
      --filter-pattern "\"${PROBE_IP}\"" --query 'events[].message' --output text > "${LAB_DIR}/flow-log.txt" 2>&1 || true
  fi
  log "진단 파일: $(find "$LAB_DIR" -type f -printf "%f ")"
fi

write_results "vpn-lab.md"
[ "$FAILS" -eq 0 ] || [ "$DRY_RUN" -eq 1 ] || exit 1
