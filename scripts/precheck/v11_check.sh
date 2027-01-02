#!/usr/bin/env bash
# 작업 지시 v11 확인(고객사): 로그인 직접 연결, 토큰 교환, 에이전트 확인, 로그 가리기. 2~3분.
#   20_apply → 25_demo_tls → 30_verify 다음에 돌린다. 배포 API 쪽은 venfit-infra-central의 v11_check.sh가 본다.
# 네트워크 정책과 TokenReview 권한은 venfit-deploy의 것을 쓴다. 이미 배포돼 있으면 그대로 보고, 없으면 잠깐 적용했다가 지운다.
# 로그인 시험 파일(tests/token_test.py)은 sso 레포의 것을 쓴다.
# 합성 데이터만 쓴다. 토큰은 서명을 뺀 claim만 기록한다.
#   주의: Keycloak 시험은 시연 사용자 3명의 비밀번호를 무작위로 바꾼다. 교육용 계정(edu)에서는 RESET_DEMO_PASSWORDS=1을 줘야 한다.
# 사용: AWS_PROFILE=<프로필> [DEPLOY_REF=main | DEPLOY_DIR=<venfit-deploy 폴더>] [SSO_REF=main | SSO_DIR=<sso 폴더>] \
#       scripts/precheck/v11_check.sh [--env precheck|edu] [--dry-run] [--yes]
# shellcheck source=scripts/precheck/lib.sh
source "$(dirname "$0")/lib.sh"
parse_args "$@"
confirm_account
set +e

DEPLOY_REPO="${DEPLOY_REPO:-https://github.com/refactory-lgcns6th/venfit-deploy}"
DEPLOY_REF="${DEPLOY_REF:-main}"
SSO_REPO="${SSO_REPO:-https://github.com/refactory-lgcns6th/sso}"
SSO_REF="${SSO_REF:-main}"
if [ "$ENV_NAME" = "edu" ] && [ "$DRY_RUN" -eq 0 ] && [ "${RESET_DEMO_PASSWORDS:-0}" != "1" ]; then
  echo "이 시험은 시연 사용자 3명의 비밀번호를 바꾼다. 괜찮으면 RESET_DEMO_PASSWORDS=1을 준다. 끝난 뒤 sso README.md의 명령으로 다시 정한다." >&2
  exit 1
fi

CLUSTER=$(tf_out cluster_name)
DEMO_IP=$(tf_out demo_onprem_private_ip)
DEMO_ID=$(tf_out demo_onprem_instance_id)
DEMO_SECRET=$(tf_out demo_onprem_secret_name)
TLS_SECRET=$(tf_out demo_keycloak_tls_secret_name)
run aws eks update-kubeconfig --name "$CLUSTER" --region "$AWS_REGION" || { echo "클러스터에 접속하지 못했다" >&2; exit 1; }

if [ "$DRY_RUN" -eq 1 ]; then
  echo "[dry-run] git clone ${DEPLOY_REPO}(${DEPLOY_REF}); 네트워크 정책·TokenReview 권한이 없으면 적용"
  echo "[dry-run] git clone ${SSO_REPO}(${SSO_REF}): 로그인 시험 파일"
  echo "[dry-run] Secret·ConfigMap precheck-v11, kubectl apply -f precheck/manifests/v11.yaml"
  echo "[dry-run] kubectl exec precheck-v11-backend -- python3 /files/token_test.py | in_pod.py ports | in_pod.py review"
  for n in "사설 CA로 Keycloak 접속" "로그인 토큰 aud" "aud 교환" "erp.write 역할별" "조회 전용 클라이언트" "empNo 수정 거부" "백엔드 → ERP·메일 막힘" "시연 EC2 8080 안 열림" "TokenReview(에이전트)" "도구 API 접속 제한" "로그 가리기"; do result "$n" SKIP "dry-run"; done
  write_results "v11.md"; exit 0
fi

W=$(mktemp -d)
if command -v cygpath >/dev/null 2>&1; then W=$(cygpath -m "$W"); fi
applied=0; made_sa=()
cleanup() {
  log "시험 자원 정리"
  kubectl delete -f "${REPO_ROOT}/precheck/manifests/v11.yaml" --ignore-not-found --wait=false >/dev/null
  kubectl -n venfit-app delete secret/precheck-v11 configmap/precheck-v11 --ignore-not-found >/dev/null
  if [ "$applied" -eq 1 ]; then kubectl delete -f "${W}/policies.yaml" --ignore-not-found >/dev/null; fi
  local x; for x in "${made_sa[@]}"; do kubectl -n "${x%/*}" delete serviceaccount "${x#*/}" --ignore-not-found >/dev/null; done
  rm -rf "${W:?}"
}
trap cleanup EXIT

# ---------- 준비 ----------
log "1. 준비"
have=$(kubectl -n venfit-app get pods -l app.kubernetes.io/name=backend -o name) || { echo "클러스터를 조회하지 못했다" >&2; exit 1; }
others=$(grep -v precheck-v11 <<< "$have")
if [ -n "$others" ]; then
  echo "venfit-app에 백엔드 파드가 이미 있다. 시험 파드가 같은 라벨을 써서 실제 요청을 받을 수 있어 멈춘다." >&2; exit 1
fi
if [ -z "${DEPLOY_DIR:-}" ]; then
  DEPLOY_DIR="${W}/deploy"
  git clone -q --depth 1 --branch "$DEPLOY_REF" "$DEPLOY_REPO" "$DEPLOY_DIR" || { echo "venfit-deploy를 받지 못했다" >&2; exit 1; }
fi
if [ -z "${SSO_DIR:-}" ]; then
  SSO_DIR="${W}/sso"
  git clone -q --depth 1 --branch "$SSO_REF" "$SSO_REPO" "$SSO_DIR" || { echo "sso를 받지 못했다" >&2; exit 1; }
fi
[ -s "${SSO_DIR}/tests/token_test.py" ] || { echo "로그인 시험 파일이 없다: ${SSO_DIR}/tests/token_test.py" >&2; exit 1; }
for n in venfit-app venfit-agent venfit-erp; do kubectl get namespace "$n" >/dev/null 2>&1 || kubectl create namespace "$n"; done
for x in venfit-app/backend venfit-agent/agent; do
  kubectl -n "${x%/*}" get serviceaccount "${x#*/}" >/dev/null 2>&1 || { kubectl -n "${x%/*}" create serviceaccount "${x#*/}" >/dev/null && made_sa+=("$x"); }
done
if kubectl -n venfit-app get networkpolicy backend-tools-from-agent >/dev/null 2>&1; then log "네트워크 정책: 이미 배포된 것을 본다"
else
  kubectl kustomize "${DEPLOY_DIR}/platform/overlays/customer-a" | "$PY" -c '
import re, sys
sys.stdin.reconfigure(encoding="utf-8"); sys.stdout.reconfigure(encoding="utf-8")
for d in re.split(r"(?m)^---\n", sys.stdin.read()):
    kind = re.search(r"(?m)^kind: (\w+)", d)
    if not kind: continue
    if kind[1] == "NetworkPolicy" and re.search(r"(?m)^  namespace: venfit-(app|agent|erp)$", d): print("---\n" + d)
    if kind[1] == "ClusterRoleBinding" and "system:auth-delegator" in d: print("---\n" + d)' > "${W}/policies.yaml"
  grep -q backend-tools-from-agent "${W}/policies.yaml" || { echo "venfit-deploy(${DEPLOY_REF})에 v11 네트워크 정책이 없다" >&2; exit 1; }
  applied=1; kubectl apply -f "${W}/policies.yaml" >/dev/null || { echo "네트워크 정책을 적용하지 못했다" >&2; exit 1; }
fi

secret() { aws secretsmanager get-secret-value --secret-id "$1" --query SecretString --output text; }
# 비밀 값은 화면과 명령 인자에 남기지 않고 표준 입력으로만 넘긴다
{ secret "$DEMO_SECRET"; secret "${NAME_PREFIX}/backend-oidc"; secret "$TLS_SECRET"; } | "$PY" -c '
import json, sys
demo, oidc, tls = (json.loads(l) for l in sys.stdin.read().splitlines() if l.strip())
open(sys.argv[1], "w", newline="\n").write(tls["ca_cert"])
print(json.dumps({"apiVersion": "v1", "kind": "Secret", "metadata": {"name": "precheck-v11", "namespace": "venfit-app"}, "stringData": {
    "KC_ADMIN_PASSWORD": demo["keycloak_admin_password"], "VENFIT_BACKEND_CLIENT_SECRET": oidc["client_secret"],
    "SVC_ERP_VDF_READ_CLIENT_SECRET": oidc["svc_erp_vdf_read_client_secret"], "SVC_ERP_DODAM_READ_CLIENT_SECRET": oidc["svc_erp_dodam_read_client_secret"]}}))' \
  "${W}/venfit-demo-ca.crt" | kubectl apply -f - >/dev/null
[ "${PIPESTATUS[1]}" -eq 0 ] || { echo "비밀 값을 읽지 못했다(25_demo_tls.sh를 먼저 돌린다)" >&2; exit 1; }
kubectl -n venfit-app create configmap precheck-v11 --from-file="${W}/venfit-demo-ca.crt" \
  --from-file="token_test.py=${SSO_DIR}/tests/token_test.py" --from-file="in_pod.py=${REPO_ROOT}/precheck/v11/in_pod.py" \
  --dry-run=client -o yaml | kubectl apply -f - >/dev/null
kubectl apply -f "${REPO_ROOT}/precheck/manifests/v11.yaml" >/dev/null
for x in venfit-app/precheck-v11-backend venfit-agent/precheck-v11-agent venfit-erp/precheck-v11-other; do
  kubectl -n "${x%/*}" wait --for=condition=Ready "pod/${x#*/}" --timeout=120s >/dev/null || { echo "시험 파드가 뜨지 않는다: ${x}" >&2; exit 1; }
done
BE() { MSYS_NO_PATHCONV=1 kubectl -n venfit-app exec -i precheck-v11-backend -- "$@"; }

# ---------- 로그인·토큰 교환 ----------
log "2. 백엔드 파드 → Keycloak(이름 풀이, 사설 CA, 로그인, 토큰 교환)"
out=$(BE python3 /files/token_test.py < /dev/null 2>&1)
printf '%s\n' "$out" > "${RESULTS_DIR}/v11-token.txt"
marks() { # $1 항목 이름, 나머지: 모두 있어야 하는 표시
  local n="$1" m bad=""; shift
  for m in "$@"; do grep -q "^${m}_OK" <<< "$out" || bad+="${m} "; done
  if [ -z "$bad" ]; then result "$n" PASS "$*"; else result "$n" FAIL "${bad}: ${RESULTS_DIR}/v11-token.txt"; fi
}
marks "사설 CA로 Keycloak 접속" DISCOVERY
marks "로그인 토큰 aud" LOGIN
marks "aud 교환" EXCHANGE_erp-vdf EXCHANGE_erp-dodam
marks "erp.write 역할별" ERP_WRITE_requester ERP_WRITE_buyer ERP_WRITE_venfit-admin ERP_WRITE_precheck-operator
marks "VDF 직원 토큰" VDF_USER_vdf-requester VDF_USER_vdf-buyer
marks "조회 전용 클라이언트" SERVICE_svc-erp-vdf-read SERVICE_svc-erp-dodam-read
marks "empNo 수정 거부" EMPNO_READONLY

# ---------- 막혀야 하는 길 ----------
log "3. 막혀야 하는 길"
p=$(BE python3 /files/in_pod.py ports "$DEMO_IP" 8443 8101 8201 1025 8025 8080 < /dev/null 2>&1 | tr '\r\n' '  ')
if [[ "$p" == *"8443 open"* ]] && [ "$(grep -o closed <<< "$p" | wc -l)" = "5" ]; then result "백엔드 → ERP·메일 막힘" PASS "$p"
else result "백엔드 → ERP·메일 막힘" FAIL "$p"; fi
# 네트워크 정책 때문에 파드에서는 8080이 늘 막혀 보이므로 보안 그룹도 직접 본다
sgs=$(aws ec2 describe-instances --instance-ids "$DEMO_ID" --query 'Reservations[0].Instances[0].SecurityGroups[].GroupId' --output text)
# shellcheck disable=SC2086
aws ec2 describe-security-groups --group-ids $sgs --output json > "${W}/sg.json"
sg=$("$PY" -c '
import json, sys
hit = [p for g in json.load(open(sys.argv[1], encoding="utf-8"))["SecurityGroups"] for p in g["IpPermissions"]
       if p["IpProtocol"] == "-1" or (p["IpProtocol"] == "tcp" and p["FromPort"] <= 8080 <= p["ToPort"])]
print(len(hit))' "${W}/sg.json" 2>/dev/null)
if [ "$sg" = "0" ]; then result "시연 EC2 8080 안 열림" PASS "보안 그룹에 8080 규칙 없음"; else result "시연 EC2 8080 안 열림" FAIL "8080을 여는 규칙 ${sg:-조회 실패}개"; fi

# ---------- 에이전트 확인 ----------
log "4. 에이전트 확인"
r=$(MSYS_NO_PATHCONV=1 kubectl -n venfit-agent exec precheck-v11-agent -- cat /var/run/secrets/venfit/token | BE python3 /files/in_pod.py review 2>&1 | tail -1 | tr -d '\r')
if [ "$r" = "true system:serviceaccount:venfit-agent:agent" ]; then result "TokenReview(에이전트)" PASS "$r"; else result "TokenReview(에이전트)" FAIL "$r"; fi
BIP=$(kubectl -n venfit-app get pod precheck-v11-backend -o jsonpath='{.status.podIP}')
reach() { MSYS_NO_PATHCONV=1 kubectl -n "$1" exec "$2" -- nc -z -w 5 "$BIP" 8081 >/dev/null 2>&1 && echo open || echo closed; }
a=$(reach venfit-agent precheck-v11-agent); b=$(reach venfit-erp precheck-v11-other)
if [ "$a" = "open" ] && [ "$b" = "closed" ]; then result "도구 API 접속 제한" PASS "에이전트 열림, 다른 네임스페이스 막힘"
else result "도구 API 접속 제한" FAIL "에이전트 ${a}, 다른 네임스페이스 ${b}"; fi

# ---------- 로그 가리기 ----------
log "5. 로그 가리기(Fluent Bit → Elasticsearch, Kibana가 보는 것과 같은 자료)"
if ! kubectl -n observability get daemonset fluent-bit >/dev/null 2>&1 || ! kubectl -n observability get secret venfit-logs-es-elastic-user >/dev/null 2>&1; then
  result "로그 가리기" SKIP "Fluent Bit·Elasticsearch가 없다. venfit-deploy를 배포한 뒤 다시 돌린다"
else
  id="precheck-$(date +%s)"
  BE sh -c "echo '${id} GET /tools Authorization: Bearer LEAK-${id}' > /proc/1/fd/1" < /dev/null
  espw=$(kubectl -n observability get secret venfit-logs-es-elastic-user -o jsonpath='{.data.elastic}' | base64 -d)
  espod=$(kubectl -n observability get pods -l elasticsearch.k8s.elastic.co/cluster-name=venfit-logs -o jsonpath='{.items[0].metadata.name}')
  hit=""
  for _ in $(seq 1 12); do
    hit=$(printf 'user = "elastic:%s"\n' "$espw" | MSYS_NO_PATHCONV=1 kubectl -n observability exec -i "$espod" -c elasticsearch -- \
      curl -sk -K - "https://localhost:9200/logs-venfit-k8s/_search?q=%22${id}%22&size=5")
    if grep -q "$id" <<< "$hit"; then break; fi
    sleep 5
  done
  unset espw
  if grep -q 'Authorization: \*\*\*' <<< "$hit" && ! grep -q "LEAK-${id}" <<< "$hit"; then result "로그 가리기" PASS "Authorization: ***"
  else result "로그 가리기" FAIL "${id}: 60초 안에 오지 않았거나 값이 남았다"; fi
fi

write_results "v11.md"
[ "$FAILS" -eq 0 ] || { log "FAIL ${FAILS}개. docs/precheck.md를 본다."; exit 1; }
