CREATE INDEX part_code IF NOT EXISTS FOR (p:Part) ON (p.code);
UNWIND range(1,5) AS i MERGE (p:Part {code: 'SYN-' + i}) SET p.name = '합성 부품 ' + i;
UNWIND range(1,3) AS i MERGE (s:Spec {key: 'SPEC-' + i}) SET s.name = '합성 규격 ' + i;
MATCH (p:Part), (s:Spec) WHERE toInteger(right(p.code,1)) = toInteger(right(s.key,1)) MERGE (p)-[:HAS_SPEC]->(s);
