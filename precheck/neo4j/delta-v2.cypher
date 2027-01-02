// 합성 변경분 v1 → v2
MERGE (p:Part {code: 'SYN-6'}) SET p.name = '합성 부품 6', p.load = 12.5;
MATCH (p:Part {code: 'SYN-6'}), (s:Spec {key: 'SPEC-1'}) MERGE (p)-[r:HAS_SPEC]->(s) SET r.value = 10, r.unit = 'mm';
