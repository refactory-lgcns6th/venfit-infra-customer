#!/usr/bin/env bash
# 00. 시작 전에 막힐 것을 미리 찾는다. 조회 명령만 쓴다: get, list, describe, simulate.
# AWS 자원을 만들거나 바꾸지 않는다.
#
# 사용: AWS_PROFILE=<프로필> scripts/precheck/00_preflight.sh [--env precheck|edu] [--dry-run] [--yes]
# 결과: 통과 / 실패 / 직접 확인. 실패가 하나라도 있으면 무엇을 할지 출력하고 종료 코드 1.
# shellcheck source=scripts/precheck/lib.sh
source "$(dirname "$0")/lib.sh"
parse_args "$@"
set +e   # 검사는 하나가 실패해도 끝까지 본다

AZS="${AZS:-a b c}"
SPOT_TYPES="${SPOT_TYPES:-t3.large t3a.large}"             # variables.tf node_instance_types와 같게
ON_DEMAND_TYPES="${ON_DEMAND_TYPES:-t3a.large t3.large}"   # variables.tf node_on_demand_instance_types와 같게
NEED_ONDEMAND_VCPU=16   # 1/16~1/22: 노드 6대 x 2 + 시연 EC2 2 = 14, 여유 포함 16
NEED_SPOT_VCPU=12       # 1/12~1/15: Spot t3.large 6대 x 2
NEED_EIP=4              # NAT 3개 + 시연 EC2 1개
NEED_VPC=2              # 벤핏 VPC + 시연용 VPC

if [ "$DRY_RUN" -eq 1 ]; then
  cat <<'EOF'
[dry-run] 조회만 하는 검사 목록:
  - terraform(1.10 이상), kubectl, helm, aws(v2), session-manager-plugin 설치·버전
  - aws sts get-caller-identity (루트 키 거부)
  - aws ec2 describe-availability-zones (a·b·c)
  - aws ec2 describe-instance-type-offerings (Spot·온디맨드 노드 종류, 영역마다 하나 이상)
  - aws rds describe-orderable-db-instance-options (Aurora db.t4g.medium 16.16, 영역 a·b·c)
  - aws service-quotas list-service-quotas (온디맨드 16, Spot 12, EIP 4, VPC 2)
  - aws ec2 describe-addresses / describe-vpcs
  - aws iam simulate-principal-policy (15개 동작)
  - aws budgets describe-budgets (조직에 속한 계정이면 막혔는지)
  - aws bedrock list-inference-profiles (global.anthropic.claude-haiku-5-5)
  - aws bedrock-runtime converse (Haiku 5.5, 출력 1토큰)
  - docker.elastic.co 이미지 확인 (precheck/manifests/elastic.yaml 버전)
EOF
  exit 0
fi

fails=0
ok()    { printf '[통과] %s\n' "$*"; }
bad()   { printf '[실패] %s\n' "$*"; fails=$((fails + 1)); }
check() { printf '[직접 확인] %s\n' "$*"; }

# 이름에 글자가 들어간 한도 값을 찾는다. 적용 값이 없으면 기본값을 본다.
quota() { # $1 service-code, $2 JMESPath 조건
  local v
  # 목록이 여러 쪽으로 나뉘면 --output text는 빈 쪽마다 None을 찍는다. 첫 값만 쓴다
  v=$(aws service-quotas list-service-quotas --service-code "$1" \
        --query "Quotas[?$2].Value | [0]" --output text 2>/dev/null | grep -v '^None$' | head -n 1 || true)
  if [ -z "$v" ] || [ "$v" = "None" ]; then
    v=$(aws service-quotas list-aws-default-service-quotas --service-code "$1" \
          --query "Quotas[?$2].Value | [0]" --output text 2>/dev/null | grep -v '^None$' | head -n 1 || true)
  fi
  [ "$v" = "None" ] && v=""
  printf '%s' "${v%%.*}"
}


# 0. 필요한 CLI
for c in terraform kubectl helm aws session-manager-plugin; do
  if command -v "$c" >/dev/null 2>&1; then
    case "$c" in
      terraform) v=$(terraform version -json 2>/dev/null | "$PY" -c 'import json,sys;print(json.load(sys.stdin)["terraform_version"])' 2>/dev/null) ;;
      kubectl) v=$(kubectl version --client -o json 2>/dev/null | "$PY" -c 'import json,sys;print(json.load(sys.stdin)["clientVersion"]["gitVersion"])' 2>/dev/null) ;;
      helm) v=$(helm version --short 2>/dev/null) ;;
      aws) v=$(aws --version 2>&1 | cut -d' ' -f1) ;;
      session-manager-plugin) v=$(session-manager-plugin --version 2>/dev/null) ;;
    esac
    ok "${c} ${v:-버전 확인 실패}"
  else
    bad "${c} 없음. 설치한다(README \"팀원 접속\", docs/precheck.md)."
  fi
done
if "$PY" -c 'import sys; sys.exit(0 if sys.version_info >= (3, 8) else 1)' 2>/dev/null; then ok "python ${PY} ($("$PY" --version 2>&1))"
else bad "실행되는 Python 3.8 이상이 없다. Windows는 설정 → 앱 → 고급 앱 설정 → 앱 실행 별칭에서 python 별칭을 끄거나 Python을 설치한다."; fi
tfv=$(terraform version -json 2>/dev/null | "$PY" -c 'import json,sys;print(json.load(sys.stdin)["terraform_version"])' 2>/dev/null)
case "$tfv" in
  1.[0-9].*|"") bad "terraform 1.10 이상이 필요하다(S3 잠금 파일 use_lockfile). 지금: ${tfv:-없음}" ;;
esac
case "$(aws --version 2>&1)" in aws-cli/2.*) ;; *) bad "AWS CLI v2가 필요하다" ;; esac

# 1. 자격 증명(프로필·계정 확인)
confirm_account
arn=$(aws sts get-caller-identity --query Arn --output text 2>/dev/null)
account="$ACCOUNT_ID"
ok "자격 증명: ${arn%%/*}/... (계정 ${account})"
if [ "$AWS_REGION" = "ap-northeast-2" ]; then ok "리전 ${AWS_REGION}"; else bad "리전이 ${AWS_REGION}이다. ap-northeast-2로 둔다."; fi

# 2. 가용 영역
for z in $AZS; do
  st=$(aws ec2 describe-availability-zones --zone-names "${AWS_REGION}${z}" \
        --query 'AvailabilityZones[0].State' --output text 2>/dev/null)
  if [ "$st" = "available" ]; then ok "영역 ${AWS_REGION}${z} 사용 가능"
  else bad "영역 ${AWS_REGION}${z} 상태: ${st:-조회 실패}"; fi
done

# 3. 영역마다 노드 인스턴스 유형. 노드 그룹마다 그 영역에서 띄울 수 있는 종류가 하나는 있어야 한다
offered=$(aws ec2 describe-instance-type-offerings --location-type availability-zone \
           --filters "Name=instance-type,Values=$(printf '%s %s' "$SPOT_TYPES" "$ON_DEMAND_TYPES" | tr -s ' ' ',')" \
           --query 'InstanceTypeOfferings[].[InstanceType,Location]' --output text 2>/dev/null | tr -d '\r' | tr '\t\n' ': ')
check_node_types() { # $1 노드 그룹 이름, $2 종류 목록, $3 variables.tf 변수 이름
  local z t have missing
  for z in $AZS; do
    have=""; missing=""
    for t in $2; do
      case " $offered " in
        *" ${t}:${AWS_REGION}${z} "*) have="${have:+$have, }$t" ;;
        *) missing="${missing:+$missing, }$t" ;;
      esac
    done
    if [ -n "$have" ]; then ok "$1 노드: ${AWS_REGION}${z}에서 ${have} 제공${missing:+ (${missing} 없음)}"
    else bad "$1 노드: ${AWS_REGION}${z}에서 ${missing}를 제공하지 않아 노드가 뜨지 않는다. variables.tf의 $3에 이 영역에 있는 종류를 더하거나 azs를 바꾼다."; fi
  done
}
check_node_types "Spot" "$SPOT_TYPES" node_instance_types
check_node_types "온디맨드" "$ON_DEMAND_TYPES" node_on_demand_instance_types

# 3b. Aurora: db.t4g.medium + 버전(variables.tf db_engine_version)을 영역마다 고를 수 있는지
DB_CLASS="${DB_CLASS:-db.t4g.medium}"
DB_VERSION="${DB_VERSION:-16.16}"
db_azs=$(aws rds describe-orderable-db-instance-options --engine aurora-postgresql --engine-version "$DB_VERSION" \
          --db-instance-class "$DB_CLASS" --query 'OrderableDBInstanceOptions[].AvailabilityZones[].Name' --output text 2>/dev/null)
for z in $AZS; do
  case " $db_azs " in
    *"${AWS_REGION}${z}"*) ok "Aurora ${DB_CLASS} ${DB_VERSION}: ${AWS_REGION}${z}에서 가능" ;;
    *) bad "Aurora ${DB_CLASS} ${DB_VERSION}: ${AWS_REGION}${z}에서 고를 수 없다(조회 결과 ${db_azs:-없음}). db_engine_version을 확인한다." ;;
  esac
done

# 4. 한도
od=$(quota ec2 "contains(QuotaName, 'Running On-Demand Standard')")
if [ -z "$od" ]; then check "온디맨드 vCPU 한도를 읽지 못했다. Service Quotas 콘솔에서 'Running On-Demand Standard instances'를 본다."
elif [ "$od" -ge "$NEED_ONDEMAND_VCPU" ]; then ok "온디맨드 Standard vCPU 한도 ${od} (필요 ${NEED_ONDEMAND_VCPU})"
else bad "온디맨드 Standard vCPU 한도 ${od} < ${NEED_ONDEMAND_VCPU}. Service Quotas에서 한도 증가를 신청한다(며칠 걸릴 수 있다)."; fi

sp=$(quota ec2 "contains(QuotaName, 'Standard') && contains(QuotaName, 'Spot')")
if [ -z "$sp" ]; then check "Spot vCPU 한도를 읽지 못했다. Service Quotas 콘솔에서 'All Standard Spot Instance Requests'를 본다."
elif [ "$sp" -ge "$NEED_SPOT_VCPU" ]; then ok "Spot Standard vCPU 한도 ${sp} (필요 ${NEED_SPOT_VCPU})"
else bad "Spot Standard vCPU 한도 ${sp} < ${NEED_SPOT_VCPU}"; fi

eip=$(quota ec2 "contains(QuotaName, 'Elastic IP')")
used_eip=$(aws ec2 describe-addresses --query 'length(Addresses)' --output text 2>/dev/null || echo "")
if [ -z "$eip" ] || [ -z "$used_eip" ]; then check "EIP 한도·사용량을 읽지 못했다(한도 ${eip:-?}, 사용 ${used_eip:-?})."
elif [ $((eip - used_eip)) -ge "$NEED_EIP" ]; then ok "EIP 한도 ${eip}, 사용 중 ${used_eip}, 남은 $((eip - used_eip)) (필요 ${NEED_EIP})"
else bad "EIP 남은 수 $((eip - used_eip)) < ${NEED_EIP} (한도 ${eip}, 사용 중 ${used_eip})"; fi

vq=$(quota vpc "QuotaName=='VPCs per Region'")
used_vpc=$(aws ec2 describe-vpcs --query 'length(Vpcs)' --output text 2>/dev/null || echo "")
if [ -z "$vq" ] || [ -z "$used_vpc" ]; then check "VPC 한도·사용량을 읽지 못했다(한도 ${vq:-?}, 사용 ${used_vpc:-?})."
elif [ $((vq - used_vpc)) -ge "$NEED_VPC" ]; then ok "VPC 한도 ${vq}, 사용 중 ${used_vpc} (필요 ${NEED_VPC})"
else bad "VPC 남은 수 $((vq - used_vpc)) < ${NEED_VPC}"; fi

# 5. 권한 (IAM 정책 시뮬레이터, 실제로 실행하지 않는다)
case "$arn" in
  *:assumed-role/*) src="arn:aws:iam::${account}:role/$(printf '%s' "$arn" | cut -d/ -f2)" ;;
  *) src="$arn" ;;
esac
actions="iam:CreateRole iam:PassRole iam:CreateOpenIDConnectProvider scheduler:CreateSchedule \
eks:CreateCluster ec2:CreateVpc ec2:CreateVpnConnection rds:CreateDBCluster rds:CreateDBInstance \
cloudtrail:CreateTrail guardduty:CreateDetector backup:CreateBackupVault \
bedrock:CreateInferenceProfile ecr:CreateRepository secretsmanager:CreateSecret s3:CreateBucket"
# shellcheck disable=SC2086
sim=$(aws iam simulate-principal-policy --policy-source-arn "$src" --action-names $actions \
       --query 'EvaluationResults[].[EvalActionName,EvalDecision]' --output text 2>/dev/null)
if [ -z "$sim" ]; then
  check "권한 시뮬레이터를 쓸 수 없다(iam:SimulatePrincipalPolicy 없음). 특히 iam:CreateRole 가능 여부를 강사에게 확인한다."
else
  while read -r act dec; do
    [ -z "$act" ] && continue
    if [ "$dec" = "allowed" ]; then ok "권한 ${act}"
    else
      case "$act" in
        iam:CreateRole|iam:PassRole|iam:CreateOpenIDConnectProvider|scheduler:CreateSchedule)
          check "권한 ${act}: ${dec}. 스케줄 역할을 못 만들면 enable_work_hours_schedule=false로 둔다(README)." ;;
        *) bad "권한 ${act}: ${dec}" ;;
      esac
    fi
  done <<< "$sim"
  check "시뮬레이터는 조직 SCP를 모두 반영하지 못할 수 있다. '거부'가 없어도 bootstrap 적용 때 다시 본다."
fi

# 5b. 예산. 조직에 속한 계정은 관리 계정이 막아 둘 수 있고 시뮬레이터에는 나오지 않아 실제로 조회해 본다
if err=$(aws budgets describe-budgets --account-id "$account" --max-results 1 2>&1 >/dev/null); then ok "예산(AWS Budgets) 조회됨"
elif budget_off; then check "예산(AWS Budgets)을 쓸 수 없다. enable_budget = false라 만들지 않는다. 비용 경보 메일이 오지 않는다."
elif grep -q AccessDenied <<< "$err"; then bad "예산(AWS Budgets)이 막혀 있어 apply가 실패한다. ${VAR_FILE}에 enable_budget = false를 넣는다. ($(tail -n1 <<< "$err" | sed -E 's/^.*operation: //; s/[0-9]{12}/<계정>/g' | cut -c1-120))"
else check "예산(AWS Budgets) 조회 실패: $(tail -n1 <<< "$err" | cut -c1-160)"; fi

# 6. Bedrock 기본 모델 프로필 (README: Haiku 5.5, 서울은 global 프로필)
prof=$(aws bedrock list-inference-profiles --type-equals SYSTEM_DEFINED \
        --query "inferenceProfileSummaries[?inferenceProfileId=='global.anthropic.claude-haiku-5-5'].inferenceProfileId | [0]" \
        --output text 2>/dev/null)
if [ "$prof" = "global.anthropic.claude-haiku-5-5" ]; then ok "Bedrock 프로필 global.anthropic.claude-haiku-5-5 있음"
else check "Bedrock 프로필 global.anthropic.claude-haiku-5-5를 찾지 못했다(${prof:-조회 실패}). 콘솔에서 모델 사용 신청을 확인한다."; fi
# 실제로 한 번 불러 본다(출력 1토큰, 1원 미만). 12/19 사전 점검에서 "not available for this account"가 verify에서야 드러났다
if [ "$prof" = "global.anthropic.claude-haiku-5-5" ]; then
  if out=$(aws bedrock-runtime converse --model-id global.anthropic.claude-haiku-5-5 \
            --messages '[{"role":"user","content":[{"text":"ping"}]}]' --inference-config '{"maxTokens":1}' \
            --query stopReason --output text 2>&1); then ok "Bedrock Haiku 5.5 호출됨(${out})"
  else check "Bedrock Haiku 5.5 호출 실패: $(tail -n1 <<< "$out" | cut -c1-160). 콘솔 Bedrock에서 모델 사용 신청을 한다."; fi
fi

# 7. Elasticsearch·Kibana 이미지가 레지스트리에 있는지 (artifacts 목록에만 있고 이미지가 없던 9.6.1 사례, 12/19)
es_ver=$(grep -m1 -E '^  version: ' "$(dirname "$0")/../../precheck/manifests/elastic.yaml" | awk '{print $2}')
for repo in elasticsearch/elasticsearch kibana/kibana; do
  tok=$(curl -s "https://docker-auth.elastic.co/auth?service=token-service&scope=repository:${repo}:pull" | sed -E 's/.*"token":"([^"]+)".*/\1/')
  code=$(curl -s -o /dev/null -w '%{http_code}' -H "Authorization: Bearer ${tok}" \
          -H 'Accept: application/vnd.oci.image.index.v1+json, application/vnd.docker.distribution.manifest.list.v2+json' \
          "https://docker.elastic.co/v2/${repo}/manifests/${es_ver}")
  if [ "$code" = "200" ]; then ok "이미지 docker.elastic.co/${repo}:${es_ver} 있음"
  else bad "이미지 docker.elastic.co/${repo}:${es_ver} 없음(HTTP ${code}). precheck/manifests/elastic.yaml과 venfit-deploy의 버전을 레지스트리에 있는 값으로 바꾼다."; fi
done

echo
if [ "$fails" -eq 0 ]; then echo "== 실패 없음. '직접 확인' 항목만 사람이 본다."
else
  echo "== 실패 ${fails}개. 위 [실패] 줄의 안내대로 고친 뒤 다시 돌린다. 고치기 전에는 10_bootstrap으로 넘어가지 않는다."
  exit 1
fi
