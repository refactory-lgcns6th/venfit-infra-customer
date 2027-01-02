#!/usr/bin/env bash
# 25. 시연 Keycloak HTTPS 인증서: 사설 CA(venfit-demo-ca)와 서버 인증서(keycloak.demo.internal)를 만들어 비밀 값에 넣는다.
#   20_apply.sh 뒤에 한 번 돌린다. 시연 EC2가 30초마다 비밀 값을 확인하다가 값이 들어오면 Keycloak을 올린다.
#   CA 개인 키와 서버 개인 키는 비밀 값과 시연 EC2에만 둔다(노트북의 임시 폴더는 끝나면 지운다).
#   공개 인증서는 precheck-results/<환경>/venfit-demo-ca.crt 에 남긴다. venfit-deploy apps/backend/venfit-demo-ca.crt에 넣어 PR로 올린다.
#
# 이미 값이 있으면 새로 만들지 않고 공개 인증서만 다시 꺼낸다. 새로 만들려면 RENEW=1을 준다
#   (그 뒤 시연 EC2에서 sudo systemctl restart venfit-keycloak, venfit-deploy의 공개 인증서도 바꾼다).
# 사용: AWS_PROFILE=<프로필> scripts/precheck/25_demo_tls.sh [--env precheck|edu] [--dry-run] [--yes]
# shellcheck source=scripts/precheck/lib.sh
source "$(dirname "$0")/lib.sh"
parse_args "$@"

HOST="keycloak.demo.internal"
IP="${DEMO_ONPREM_IP:-10.40.0.10}" # demo_onprem.tf demo_onprem_ip
SECRET_ID="${NAME_PREFIX}/demo-keycloak-tls"
OUT="${RESULTS_DIR}/venfit-demo-ca.crt"

make_certs() { # $1 빈 폴더: ca.crt ca.key tls.crt tls.key
  local d="$1"
  printf '%s\n' '[req]' 'distinguished_name=dn' 'prompt=no' '[dn]' 'CN=venfit-demo-ca' \
    '[ca]' 'basicConstraints=critical,CA:TRUE,pathlen:0' 'keyUsage=critical,keyCertSign,cRLSign' 'subjectKeyIdentifier=hash' > "$d/ca.cnf"
  printf '%s\n' '[req]' 'distinguished_name=dn' 'prompt=no' '[dn]' "CN=${HOST}" \
    '[srv]' 'basicConstraints=critical,CA:FALSE' 'keyUsage=critical,digitalSignature' 'extendedKeyUsage=serverAuth' \
    "subjectAltName=DNS:${HOST},DNS:localhost,IP:${IP},IP:127.0.0.1" > "$d/srv.cnf"
  openssl ecparam -name prime256v1 -genkey -noout -out "$d/ca.key"
  openssl req -x509 -new -sha256 -days 90 -key "$d/ca.key" -config "$d/ca.cnf" -extensions ca -out "$d/ca.crt"
  openssl ecparam -name prime256v1 -genkey -noout -out "$d/tls.key"
  openssl req -new -sha256 -key "$d/tls.key" -config "$d/srv.cnf" -out "$d/tls.csr"
  openssl x509 -req -sha256 -days 90 -in "$d/tls.csr" -CA "$d/ca.crt" -CAkey "$d/ca.key" -CAcreateserial \
    -extfile "$d/srv.cnf" -extensions srv -out "$d/tls.crt" 2>/dev/null
  openssl verify -CAfile "$d/ca.crt" "$d/tls.crt" >/dev/null
}

# 노트북·CI 시험용: 폴더에 인증서만 만든다(AWS에 접속하지 않는다)
if [ -n "${CERT_ONLY_DIR:-}" ]; then
  mkdir -p "$CERT_ONLY_DIR"
  make_certs "$CERT_ONLY_DIR"
  echo "인증서 시험 통과: ${CERT_ONLY_DIR}"
  exit 0
fi

confirm_account
if [ "$DRY_RUN" -eq 1 ]; then
  run aws secretsmanager get-secret-value --secret-id "$SECRET_ID" --query SecretString --output text
  echo "[dry-run] openssl: CA venfit-demo-ca, 서버 인증서 ${HOST}(${IP}) 만들기"
  run aws secretsmanager put-secret-value --secret-id "$SECRET_ID" --secret-string '{"ca_cert":"...","ca_key":"<hidden>","tls_cert":"...","tls_key":"<hidden>"}'
  echo "[dry-run] 공개 인증서 -> ${OUT}"
  exit 0
fi

cur=""
if [ "${RENEW:-0}" != "1" ]; then
  cur=$(aws secretsmanager get-secret-value --secret-id "$SECRET_ID" --query SecretString --output text 2>/dev/null) || cur=""
fi
if [ -n "$cur" ]; then
  log "비밀 값 ${SECRET_ID}에 인증서가 이미 있다. 공개 인증서만 꺼낸다(새로 만들려면 RENEW=1)"
  printf '%s' "$cur" | "$PY" -c 'import json,sys; sys.stdout.write(json.load(sys.stdin)["ca_cert"])' > "$OUT"
else
  umask 077
  d=$(mktemp -d)
  trap 'rm -rf "$d"' EXIT
  make_certs "$d"
  confirm "새 인증서를 비밀 값 ${SECRET_ID}에 넣는다."
  json=$(cd "$d" && "$PY" -c 'import json; r=lambda p: open(p).read(); print(json.dumps({"ca_cert": r("ca.crt"), "ca_key": r("ca.key"), "tls_cert": r("tls.crt"), "tls_key": r("tls.key")}))')
  aws secretsmanager put-secret-value --secret-id "$SECRET_ID" --secret-string "$json" >/dev/null
  unset json
  cp "$d/ca.crt" "$OUT"
  log "비밀 값 ${SECRET_ID}에 넣었다. 1분쯤 뒤 시연 EC2가 Keycloak을 올린다"
fi
unset cur
openssl x509 -in "$OUT" -noout -subject -enddate
log "공개 인증서: ${OUT} (venfit-deploy apps/backend/venfit-demo-ca.crt에 넣는다)"
