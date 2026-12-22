// 합성 변경분 v2 → v3
CREATE INDEX spec_key IF NOT EXISTS FOR (s:Spec) ON (s.key);
MERGE (p:Part {code: 'SYN-7'}) SET p.name = '합성 부품 7';
MATCH (p:Part {code: 'SYN-5'}) DETACH DELETE p;
