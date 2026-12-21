#!/usr/bin/env bash
# Neptune 확인(작업 지시 v9 PR 14). verify(30) 다음에 돌린다. 15분 안에 끝난다(적재 대기 최대 10분).
#
#   1. 클러스터와 primary가 available
#   2. neptune-write 역할(graph-sync)로 합성 CSV 1개를 mirror 버킷 neptune/precheck/에 올리고 일괄 적재 → LOAD_COMPLETED
#   3. neptune-read 역할(graph-query)로 IAM 인증 MATCH (n) RETURN count(n) 성공
#   4. 같은 파드에서 CREATE 쿼리가 권한 오류로 거부
#
# 시험 매니페스트: precheck/manifests/neptune.yaml (공개 이미지 AWS CLI). 결과는 precheck-results/<환경>/neptune.md
#
# 사용: AWS_PROFILE=<프로필> scripts/precheck/neptune_check.sh [--env precheck|edu] [--dry-run] [--yes]
# shellcheck source=scripts/precheck/lib.sh
source "$(dirname "$0")/lib.sh"
parse_args "$@"
confirm_account
set +e   # 검사는 하나가 실패해도 끝까지 본다

M="${REPO_ROOT}/precheck/manifests"
POD_WAIT="${POD_WAIT:-660s}"

dry_skip() { # dry-run이면 SKIP 기록 후 0
  if [ "$DRY_RUN" -eq 1 ]; then result "$1" SKIP "dry-run"; return 0; fi
  return 1
}

pod_logs() { # $1 파드
  if [ "$DRY_RUN" -eq 1 ]; then echo "[dry-run] kubectl -n venfit-app wait pod/$1 && kubectl -n venfit-app logs $1" >&2; echo "DRY_RUN"; return; fi
  kubectl -n venfit-app wait --for=jsonpath='{.status.phase}'=Succeeded "pod/$1" --timeout="$POD_WAIT" >/dev/null 2>&1 \
    || kubectl -n venfit-app wait --for=jsonpath='{.status.phase}'=Failed "pod/$1" --timeout=5s >/dev/null 2>&1
  kubectl -n venfit-app logs "$1" 2>&1
}

log "Neptune 확인 시작(${ENV_NAME})"
CLUSTER=$(tf_out cluster_name)
GRAPH=$(tf_out neptune_cluster_identifier)
WRITER=$(tf_out neptune_endpoint)
READER=$(tf_out neptune_reader_endpoint)
LOADER_ROLE=$(tf_out neptune_loader_role_arn)
READ_ROLE=$(tf_out_key irsa_role_arns neptune_read)
WRITE_ROLE=$(tf_out_key irsa_role_arns neptune_write)
BUCKET=$(tf_out_key s3_buckets mirror)
run aws eks update-kubeconfig --name "$CLUSTER" --region "$AWS_REGION"

# ---------- 1. 클러스터·primary 상태 ----------
if ! dry_skip "Neptune 클러스터·primary"; then
  st=$(aws neptune describe-db-clusters --db-cluster-identifier "$GRAPH" --query 'DBClusters[0].Status' --output text 2>&1)
  prim=$(aws neptune describe-db-clusters --db-cluster-identifier "$GRAPH" \
         --query 'DBClusters[0].DBClusterMembers[?IsClusterWriter].DBInstanceIdentifier' --output text 2>&1)
  pst=$(aws neptune describe-db-instances --db-instance-identifier "$prim" --query 'DBInstances[0].[DBInstanceStatus,AvailabilityZone]' --output text 2>&1)
  n=$(aws neptune describe-db-instances --filters "Name=db-cluster-id,Values=${GRAPH}" --query 'length(DBInstances)' --output text 2>&1)
  if [ "$st" = "available" ] && [ "${pst%%[[:space:]]*}" = "available" ]; then
    result "Neptune 클러스터·primary" PASS "클러스터 ${st}, primary ${prim} ${pst//$'\t'/ }, 인스턴스 ${n}개"
  else
    result "Neptune 클러스터·primary" FAIL "클러스터 ${st}, primary ${prim:-없음} ${pst}(중지돼 있으면 aws neptune start-db-cluster)"
  fi
fi

# ---------- 2~4. 파드 ----------
log "시험 파드: 적재(graph-sync)와 조회(graph-query)"
if [ "$DRY_RUN" -eq 1 ]; then
  echo "[dry-run] kubectl apply -f ${M}/neptune.yaml (WRITER READER BUCKET REGION LOADER_ROLE_ARN READ_ROLE_ARN WRITE_ROLE_ARN)"
else
  kubectl create namespace venfit-app --dry-run=client -o yaml | kubectl apply -f - >/dev/null
  kubectl -n venfit-app delete pod precheck-neptune-write precheck-neptune-read --ignore-not-found >/dev/null
  render "${M}/neptune.yaml" "WRITER=${WRITER}" "READER=${READER}" "BUCKET=${BUCKET}" "REGION=${AWS_REGION}" \
    "LOADER_ROLE_ARN=${LOADER_ROLE}" "READ_ROLE_ARN=${READ_ROLE}" "WRITE_ROLE_ARN=${WRITE_ROLE}" | kubectl apply -f -
fi

wout=$(pod_logs precheck-neptune-write)
rout=$(pod_logs precheck-neptune-read)
if [ "$DRY_RUN" -eq 0 ]; then printf '%s\n--- read ---\n%s\n' "$wout" "$rout" > "${RESULTS_DIR}/neptune.log"; fi

if ! dry_skip "일괄 적재(neptune-write)"; then
  case "$wout" in
    *"LOAD_STATUS LOAD_COMPLETED"*) result "일괄 적재(neptune-write)" PASS "합성 CSV 1개 LOAD_COMPLETED ($(grep -o 'LOAD_ID [^ ]*' <<< "$wout"))" ;;
    *CSV_FAIL*) result "일괄 적재(neptune-write)" FAIL "CSV를 mirror 버킷에 못 올림(neptune-write 역할 S3 권한): ${RESULTS_DIR}/neptune.log" ;;
    *) result "일괄 적재(neptune-write)" FAIL "$(grep -E 'LOAD_' <<< "$wout" | tr '\n' ' ')(게이트웨이 엔드포인트, loader 역할, Neptune 보안 그룹 나가는 443)" ;;
  esac
fi

if ! dry_skip "IAM 인증 읽기(neptune-read)"; then
  case "$rout" in
    *READ_OK*) result "IAM 인증 읽기(neptune-read)" PASS "MATCH (n) RETURN count(n): $(grep -o 'READ_OK.*' <<< "$rout" | cut -c9-120)" ;;
    *) result "IAM 인증 읽기(neptune-read)" FAIL "$(grep -o 'READ_FAIL.*' <<< "$rout" | cut -c1-200)(8182 보안 그룹, IAM 인증, 역할 ARN)" ;;
  esac
fi

if ! dry_skip "쓰기 거부(neptune-read)"; then
  case "$rout" in
    *CREATE_DENIED*) result "쓰기 거부(neptune-read)" PASS "CREATE가 권한 오류로 거부됨" ;;
    *CREATE_ALLOWED*) result "쓰기 거부(neptune-read)" FAIL "읽기 역할로 CREATE가 됨: neptune.tf neptune_read 정책" ;;
    *) result "쓰기 거부(neptune-read)" FAIL "$(grep -o 'CREATE_ERROR.*' <<< "$rout" | cut -c1-200)" ;;
  esac
fi

run kubectl -n venfit-app delete pod precheck-neptune-write precheck-neptune-read --ignore-not-found

write_results "neptune.md"
[ "$FAILS" -eq 0 ] || { log "FAIL ${FAILS}개. docs/precheck.md \"FAIL이 나면\"을 본다."; exit 1; }
