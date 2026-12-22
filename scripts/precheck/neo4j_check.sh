#!/usr/bin/env bash
# Neo4j 확인(작업 지시 v10). verify(30) 다음, venfit-deploy root.yaml을 적용하기 전에 돌린다. 15분 안팎.
#   Neptune 자원 0 / 파드 3개가 영역마다 1개 Ready / 조회 성공·쓰기 거부 / 라벨 없는 파드 차단
#   합성 덤프 + 변경분 2개 적재 시간 / 변경분 1개를 더해 롤링 재시작하는 동안 10초마다 조회(새 변경분만 넣는지도)
#   3개를 모두 껐다 켜도 데이터가 남고 다시 넣지 않는지(밤에 노드가 꺼지는 것과 같음)
#   중앙 쪽(중앙 Neo4j 켜기·끄기, 신호 202·400)은 venfit-infra-central의 30_verify.sh가 본다.
# 사용: AWS_PROFILE=<프로필> [DEPLOY_REF=main | DEPLOY_DIR=<venfit-deploy 폴더>] \
#       scripts/precheck/neo4j_check.sh [--env precheck|edu] [--dry-run] [--yes]
#
# 쓰는 것: 합성 묶음 precheck/neo4j/, 준비물 precheck/manifests/neo4j.yaml, venfit-deploy apps/neo4j(공개 레포)
# shellcheck source=scripts/precheck/lib.sh
source "$(dirname "$0")/lib.sh"
parse_args "$@"
confirm_account
set +e   # 검사는 하나가 실패해도 끝까지 본다

M="${REPO_ROOT}/precheck/manifests"
NS=venfit-app
DEPLOY_REPO="${DEPLOY_REPO:-https://github.com/refactory-lgcns6th/venfit-deploy}"
DEPLOY_REF="${DEPLOY_REF:-main}"
READY_WAIT="${READY_WAIT:-600}"   # 파드 3개 준비, 롤링 재시작을 기다리는 시간(초)

dry_skip() { # dry-run이면 SKIP 기록 후 0
  if [ "$DRY_RUN" -eq 1 ]; then result "$1" SKIP "dry-run"; return 0; fi
  return 1
}

stop() { echo "$1" >&2; write_results "neo4j.md"; exit 1; }

kube_apply() { # $1 파일, 나머지 이름=값
  local f="$1"; shift
  if [ "$DRY_RUN" -eq 1 ]; then echo "[dry-run] kubectl apply -f ${f} ($*)"; else render "$f" "$@" | kubectl apply -f -; fi
}

cypher() { # $1 쿼리 [추가 옵션]. 서비스 주소로 부른다
  local q="$1"; shift
  kubectl -n "$NS" exec precheck-graph-query -- timeout 25 cypher-shell -a bolt://neo4j:7687 --format plain "$@" "$q" 2>&1
}

port_open() { # $1 파드 → open | closed (서비스 IP로 7687에 붙어 본다. 이름 풀이와 섞이지 않게)
  kubectl -n "$NS" exec "$1" -- bash -c "timeout 5 bash -c 'exec 3<>/dev/tcp/${SVC_IP}/7687' 2>/dev/null && echo open || echo closed" 2>&1
}

pods_table() { # 파드별 준비 시간: 이름|영역|만든 뒤 Ready까지(초)|초기화 시간(초)
  kubectl -n "$NS" get pods -l app.kubernetes.io/name=neo4j -o json > "${W}/pods.json"
  kubectl get nodes -o json > "${W}/nodes.json"
  "$PY" - "${W}/pods.json" "${W}/nodes.json" <<'PYEOF'
import datetime, json, sys
pods, nodes = (json.load(open(p, encoding="utf-8"))["items"] for p in sys.argv[1:3])
zone = {n["metadata"]["name"]: n["metadata"]["labels"].get("topology.kubernetes.io/zone", "?") for n in nodes}
t = lambda s: datetime.datetime.strptime(s, "%Y-%m-%dT%H:%M:%SZ")
for p in sorted(pods, key=lambda p: p["metadata"]["name"]):
    ready = [c["lastTransitionTime"] for c in p["status"].get("conditions", []) if c["type"] == "Ready" and c["status"] == "True"]
    init = [c["state"].get("terminated") for c in p["status"].get("initContainerStatuses", []) if c["name"] == "graph-init"]
    sec = int((t(ready[0]) - t(p["metadata"]["creationTimestamp"])).total_seconds()) if ready else "-"
    load = int((t(init[0]["finishedAt"]) - t(init[0]["startedAt"])).total_seconds()) if init and init[0] else "-"
    print(p["metadata"]["name"], zone.get(p["spec"].get("nodeName"), "-"), sec, load, sep="|")
PYEOF
}

init_logs() { local i; for i in 0 1 2; do kubectl -n "$NS" logs "neo4j-$i" -c graph-init; done; }

upload() { # $1 버전: manifest를 만들어 올린다. 순서는 파일 → manifest.json → sha256
  if [ "$DRY_RUN" -eq 1 ]; then echo "[dry-run] 합성 묶음 v$1 → s3://${BUCKET}/graph/"; return; fi
  "$PY" "${B}/manifest.py" "$B" "$1" || return 1
  local f
  for f in base-v1.dump $(seq -f 'delta-v%g.cypher' 2 "$1") manifest.json manifest.json.sha256; do
    aws s3 cp --only-show-errors "${B}/${f}" "s3://${BUCKET}/graph/${f}" || return 1
  done
}

log "Neo4j 확인 시작(${ENV_NAME})"
if [ "$DRY_RUN" -eq 0 ]; then
  W=$(mktemp -d)
  # Windows의 aws.exe·python이 읽을 수 있는 경로로 바꾼다
  if command -v cygpath >/dev/null 2>&1; then W=$(cygpath -m "$W"); fi
  trap 'rm -rf "${W:?}"' EXIT
  mkdir -p "${W}/bundle"
  cp "${REPO_ROOT}"/precheck/neo4j/* "${W}/bundle/"
else
  W="(임시 폴더)"
fi
B="${W}/bundle"

# ---------- 1. Neptune 자원 0 ----------
log "1. Neptune 자원"
nep=$(query aws rds describe-db-clusters --query "DBClusters[?Engine=='neptune'].DBClusterIdentifier" --output text); rc1=$?
nepi=$(query aws rds describe-db-instances --query "DBInstances[?Engine=='neptune'].DBInstanceIdentifier" --output text); rc2=$?
if ! dry_skip "Neptune 자원 없음"; then
  if [ "$rc1" -ne 0 ] || [ "$rc2" -ne 0 ]; then result "Neptune 자원 없음" FAIL "조회하지 못함"
  elif [ -z "$nep$nepi" ]; then result "Neptune 자원 없음" PASS "클러스터 0, 인스턴스 0"
  else result "Neptune 자원 없음" FAIL "${nep} ${nepi}"; fi
fi

CLUSTER=$(tf_out cluster_name)
BUCKET=$(tf_out_key s3_buckets mirror)
LOADER_ROLE=$(tf_out_key irsa_role_arns graph_loader)
READER_ROLE=$(tf_out_key secret_reader_role_arns "$NS")
AGENT_ROLE=$(tf_out_key irsa_role_arns agent)
run aws eks update-kubeconfig --name "$CLUSTER" --region "$AWS_REGION" || stop "클러스터에 접속하지 못했다"

# 실제 배포가 있으면 멈춘다: 합성 자료가 실제 그래프를 덮거나, 끝날 때 실제 파드를 지우면 안 된다
if [ "$DRY_RUN" -eq 0 ]; then
  have=$(kubectl -n "$NS" get statefulset neo4j --ignore-not-found -o name) || stop "클러스터를 조회하지 못했다"
  [ -z "$have" ] || stop "venfit-app에 neo4j가 이미 있다. 실제 배포이면 이 시험을 돌리지 않는다. 앞 시험이 남긴 것이면 지우고 다시 돌린다."
  pvcs=$(kubectl -n "$NS" get pvc -l app.kubernetes.io/name=neo4j -o name) || stop "볼륨을 조회하지 못했다"
  [ -z "$pvcs" ] || stop "venfit-app에 neo4j 볼륨(PVC)이 이미 있다. 실제 그래프이면 이 시험을 돌리지 않는다."
  objs=$(aws s3api list-objects-v2 --bucket "$BUCKET" --prefix graph/ --max-keys 1 --query 'KeyCount' --output text) || stop "mirror 버킷을 조회하지 못했다"
  [ "$objs" = "0" ] || stop "s3://${BUCKET}/graph/ 에 파일이 이미 있다. 실제 묶음을 덮지 않으려고 멈춘다."
fi

# ---------- 2. 배포 ----------
log "2. 합성 묶음 v3(기준 덤프 1 + 변경분 2)과 Neo4j 배포"
if [ -z "${DEPLOY_DIR:-}" ]; then
  DEPLOY_DIR="${W}/deploy"
  run git clone -q --depth 1 --branch "$DEPLOY_REF" "$DEPLOY_REPO" "$DEPLOY_DIR" || stop "venfit-deploy(${DEPLOY_REF})를 받지 못했다"
fi
if [ "$DRY_RUN" -eq 1 ]; then
  IMAGE="DRY_RUN_IMAGE"
else
  ver=$(sed -n 's/^NEO4J_VERSION=//p' "${DEPLOY_DIR}/versions.env"); dig=$(sed -n 's/^NEO4J_DIGEST=//p' "${DEPLOY_DIR}/versions.env")
  { [ -n "$ver" ] && [ -n "$dig" ]; } || stop "${DEPLOY_DIR}/versions.env에 Neo4j 버전이 없다"
  IMAGE="neo4j:${ver}@${dig}"
fi

cleanup() { # 이 스크립트가 만든 것만 지운다
  log "시험 자원 정리"
  run kubectl -n "$NS" delete pod precheck-graph-query precheck-graph-blocked --ignore-not-found --wait=false
  if [ "$DRY_RUN" -eq 1 ]; then echo "[dry-run] kubectl delete -f <venfit-deploy apps/neo4j>"
  else kubectl delete -f "${W}/neo4j.yaml" --ignore-not-found --wait=true --timeout=180s; fi
  # 볼륨은 StatefulSet을 지워도 남는다. 시작할 때 없음을 확인했으므로 모두 이 시험이 만든 것이다
  run kubectl -n "$NS" delete pvc data-neo4j-0 data-neo4j-1 data-neo4j-2 --ignore-not-found --wait=true --timeout=180s
  run kubectl -n "$NS" delete externalsecret/neo4j-auth serviceaccount/graph-loader --ignore-not-found
  local f
  for f in base-v1.dump delta-v2.cypher delta-v3.cypher delta-v4.cypher manifest.json manifest.json.sha256; do
    run aws s3 rm --only-show-errors "s3://${BUCKET}/graph/${f}"
  done
}
if [ "$DRY_RUN" -eq 0 ]; then trap 'cleanup; rm -rf "${W:?}"' EXIT; fi

upload 3 || stop "합성 묶음을 올리지 못했다"
kube_apply "${M}/namespaces.yaml" "AGENT_ROLE_ARN=${AGENT_ROLE}" "SECRET_READER_APP_ROLE_ARN=${READER_ROLE}"
kube_apply "${M}/external-secret.yaml" "REGION=${AWS_REGION}" "NAME_PREFIX=${NAME_PREFIX}"
kube_apply "${M}/neo4j.yaml" "LOADER_ROLE_ARN=${LOADER_ROLE}" "NAME_PREFIX=${NAME_PREFIX}" "NEO4J_IMAGE=${IMAGE}"
if [ "$DRY_RUN" -eq 1 ]; then
  echo "[dry-run] kubectl kustomize ${DEPLOY_DIR}/apps/neo4j (버킷 이름 ${BUCKET}) | kubectl apply -f -"
else
  kubectl kustomize "${DEPLOY_DIR}/apps/neo4j" | sed "s/venfit-customer-a-mirror-ACCOUNT_ID/${BUCKET}/g" > "${W}/neo4j.yaml"
  grep -q "GRAPH_BUCKET: ${BUCKET}\$" "${W}/neo4j.yaml" || stop "venfit-deploy apps/neo4j에서 GRAPH_BUCKET을 바꾸지 못했다"
  kubectl apply -f "${W}/neo4j.yaml"
  kubectl -n "$NS" wait --for=condition=Ready pod/precheck-graph-query pod/precheck-graph-blocked --timeout=180s
fi

# ---------- 3. 파드 3개 ----------
log "3. 파드 준비(최대 ${READY_WAIT}초)"
run kubectl -n "$NS" rollout status statefulset/neo4j --timeout="${READY_WAIT}s"
if ! dry_skip "파드 3개·영역 분포"; then
  table=$(pods_table)
  { echo "== 첫 적재"; printf '%s\n' "$table"
    for i in 0 1 2; do echo "== neo4j-$i"; kubectl -n "$NS" logs "neo4j-$i" --all-containers --tail=60; done; } > "${RESULTS_DIR}/neo4j.log" 2>&1
  zones=$(printf '%s\n' "$table" | awk -F'|' '$3 != "-" {print $2}' | sort -u | grep -c .)
  if [ "$zones" = "3" ]; then
    result "파드 3개·영역 분포" PASS "$(printf '%s\n' "$table" | awk -F'|' '{printf "%s %s %s초; ", $1, $2, $3}')"
    result "덤프 1 + 변경분 2 적재" PASS "graph-init $(printf '%s\n' "$table" | awk -F'|' '{printf "%s초 ", $4}')(단계별 시간은 neo4j.log)"
  else
    result "파드 3개·영역 분포" FAIL "$(tr '\n' ';' <<< "$table") ${RESULTS_DIR}/neo4j.log"
  fi
fi

# ---------- 4. 읽기 전용·접속 제한 ----------
log "4. 조회·쓰기 거부·접속 제한"
if ! dry_skip "조회(count)"; then
  out=$(cypher "MATCH (n) RETURN count(n)")
  if [ "$(tail -1 <<< "$out")" = "9" ]; then result "조회(count)" PASS "노드 9"; else result "조회(count)" FAIL "$(tail -2 <<< "$out" | tr '\n' ' ')"; fi
fi
if ! dry_skip "쓰기 거부(CREATE)"; then
  out=$(cypher "CREATE (n:T)"); rc=$?
  if [ "$rc" -ne 0 ] && grep -q "read-only" <<< "$out"; then result "쓰기 거부(CREATE)" PASS "$(grep -m1 'read-only' <<< "$out")"
  else result "쓰기 거부(CREATE)" FAIL "종료 코드 ${rc}: $(tail -1 <<< "$out")"; fi
fi
if ! dry_skip "틀린 비밀번호 거부"; then
  out=$(cypher "RETURN 1" -p precheck-wrong); rc=$?
  if [ "$rc" -ne 0 ] && grep -qi "unauthorized" <<< "$out"; then result "틀린 비밀번호 거부" PASS "unauthorized"
  else result "틀린 비밀번호 거부" FAIL "종료 코드 ${rc}: $(tail -1 <<< "$out")"; fi
fi
if ! dry_skip "라벨 없는 파드 차단(7687)"; then
  SVC_IP=$(kubectl -n "$NS" get service neo4j -o jsonpath='{.spec.clusterIP}')
  a=$(port_open precheck-graph-query); b=$(port_open precheck-graph-blocked)
  if [ "$a" = "open" ] && [ "$b" = "closed" ]; then result "라벨 없는 파드 차단(7687)" PASS "라벨 있음 열림, 없음 막힘"
  else result "라벨 없는 파드 차단(7687)" FAIL "라벨 있음 ${a}, 없음 ${b}(VPC CNI enableNetworkPolicy)"; fi
fi

# ---------- 5. 변경분 1개 추가 → 롤링 재시작 ----------
log "5. 변경분 1개(v4)를 올리고 하나씩 다시 시작. 그동안 10초마다 조회"
upload 4 || stop "변경분을 올리지 못했다"
if ! dry_skip "롤링 재시작 중 조회 유지"; then
  t0=$SECONDS
  ( while [ ! -f "${W}/done" ]; do
      s=$SECONDS; r=$(cypher "MATCH (n) RETURN count(n)" | tail -1); echo "$(date '+%H:%M:%S') ${r}"
      w=$((10 - (SECONDS - s))); if [ "$w" -gt 0 ]; then sleep "$w"; fi
    done ) > "${W}/roll.txt" &
  qpid=$!
  kubectl -n "$NS" patch statefulset neo4j --type merge -p '{"spec":{"template":{"metadata":{"annotations":{"venfit.io/graph-version":"4"}}}}}'
  kubectl -n "$NS" rollout status statefulset/neo4j --timeout="$((READY_WAIT * 2))s"; rolled=$?
  total=$((SECONDS - t0)); touch "${W}/done"; wait "$qpid"
  table=$(pods_table); last=$(cypher "MATCH (n) RETURN count(n)" | tail -1)
  { echo "== 롤링 재시작(${total}초)"; printf '%s\n' "$table"; cat "${W}/roll.txt"; } >> "${RESULTS_DIR}/neo4j.log"
  n=$(grep -c . "${W}/roll.txt"); bad=$(grep -cvE ' (9|10)$' "${W}/roll.txt")
  if [ "$n" -gt 0 ] && [ "$bad" = "0" ]; then result "롤링 재시작 중 조회 유지" PASS "${n}번 모두 성공"
  else result "롤링 재시작 중 조회 유지" FAIL "${n}번 가운데 ${bad}번 실패: ${RESULTS_DIR}/neo4j.log"; fi
  if [ "$rolled" -eq 0 ] && [ "$last" = "10" ]; then
    result "새 버전 반영" PASS "3개 모두 ${total}초, 파드마다 $(printf '%s\n' "$table" | awk -F'|' '{printf "%s초 ", $3}')노드 10"
  else result "새 버전 반영" FAIL "롤링 종료 코드 ${rolled}, 노드 ${last}"; fi
  n=$(init_logs | grep -c "v3에서 이어서: 새 변경분 1개")
  if [ "$n" = "3" ]; then result "새 변경분만 적용" PASS "3개 모두 v3에서 이어서 1개만"
  else result "새 변경분만 적용" FAIL "이어서 넣은 파드 ${n}개: kubectl -n ${NS} logs neo4j-0 -c graph-init"; fi
else
  echo "[dry-run] kubectl -n ${NS} patch statefulset neo4j (주석 venfit.io/graph-version) && rollout status"
fi

# ---------- 6. 모두 껐다 켜기 ----------
log "6. 3개를 모두 껐다 켠다(밤에 노드가 꺼졌다 아침에 켜지는 것과 같음)"
run kubectl -n "$NS" scale statefulset neo4j --replicas=0
run kubectl -n "$NS" wait --for=delete pod -l app.kubernetes.io/name=neo4j --timeout=180s
run kubectl -n "$NS" scale statefulset neo4j --replicas=3
run kubectl -n "$NS" rollout status statefulset/neo4j --timeout="${READY_WAIT}s"
if ! dry_skip "껐다 켜도 데이터 유지"; then
  table=$(pods_table); last=$(cypher "MATCH (n) RETURN count(n)" | tail -1); n=$(init_logs | grep -c "바뀐 것 없음")
  { echo "== 껐다 켠 뒤"; printf '%s\n' "$table"; init_logs; } >> "${RESULTS_DIR}/neo4j.log"
  if [ "$last" = "10" ] && [ "$n" = "3" ]; then
    result "껐다 켜도 데이터 유지" PASS "노드 10, 다시 넣지 않음, 준비 $(printf '%s\n' "$table" | awk -F'|' '{printf "%s초 ", $3}')"
  else result "껐다 켜도 데이터 유지" FAIL "노드 ${last}, 다시 넣지 않은 파드 ${n}개: ${RESULTS_DIR}/neo4j.log"; fi
else
  cleanup
fi

write_results "neo4j.md"
[ "$FAILS" -eq 0 ] || { log "FAIL ${FAILS}개. docs/precheck.md \"FAIL이 나면\"을 본다."; exit 1; }
