# 합성 그래프 묶음

`scripts/precheck/neo4j_check.sh`가 쓰는 작은 시험 자료다. 실제 부품·업체 정보는 없다.

| 파일 | 내용 | 적용 뒤 노드·관계 |
|---|---|---|
| `base-v1.dump` | 기준 덤프(`base.cypher`로 만든 부품 5·규격 3) | 8, 3 |
| `delta-v2.cypher` | 부품 1개와 관계 1개 더하기 | 9, 4 |
| `delta-v3.cypher` | 색인, 부품 1개 더하기, 1개 지우기 | v3 전체 9, 4 |
| `delta-v4.cypher` | 부품 1개 더하기(롤링 재시작 시험용) | 10, 4 |

`manifest.json`은 실행할 때 `manifest.py`가 만든다. Neo4j 버전을 5.26에서 다른 줄로 올리면 덤프를 다시 만든다(빈 Neo4j에 `base.cypher`를 넣고 `neo4j-admin database dump neo4j`).
