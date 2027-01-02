# 파드별 IAM 역할 (IRSA). 앱 파드는 노드 권한이 아니라 자기 서비스 계정 역할만 쓴다.
# 서비스 계정 이름(네임스페이스:이름)은 앱 배포 설정과 맞춘다.
# 네임스페이스는 바깥으로 나가는 통신 규칙이 같은 것끼리 묶는다(클라우드 아키텍처 v2.0).
locals {
  namespaces = {
    app           = "venfit-app"    # 웹·백엔드, 동기화 작업(mirror, graph-sync), Neo4j(읽기 전용 사본), 이벤트 처리기, 스케줄러
    erp           = "venfit-erp"    # ERP 어댑터 (ERP와 통신하는 유일한 서비스)
    agent         = "venfit-agent"  # 에이전트, Valkey(Redis 대체)
    crawl         = "venfit-crawl"  # 웹 탐색
    observability = "observability" # Fluent Bit, Elasticsearch·Kibana(ECK), Grafana, Phoenix, Falco, Trivy Operator
  }
}
