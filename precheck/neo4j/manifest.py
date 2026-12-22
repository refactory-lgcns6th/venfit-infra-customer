"""합성 그래프 묶음의 manifest.json과 manifest.json.sha256을 만든다. 형식은 venfit-deploy apps/neo4j/README.md.

사용: python manifest.py <묶음 폴더> <버전 2~4>
"""
import hashlib
import json
import pathlib
import sys

COUNTS = {2: (9, 4), 3: (9, 4), 4: (10, 4)}  # 버전 → (노드 수, 관계 수)


def sha256(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def main():
    d, ver = pathlib.Path(sys.argv[1]), int(sys.argv[2])
    nodes, rels = COUNTS[ver]
    m = {
        "format": 1,
        "previous_version": ver - 1,
        "version": ver,
        "base_version": 1,
        "base": {"key": "graph/base-v1.dump", "sha256": sha256(d / "base-v1.dump")},
        "deltas": [
            {"version": v, "key": f"graph/delta-v{v}.cypher", "sha256": sha256(d / f"delta-v{v}.cypher")}
            for v in range(2, ver + 1)
        ],
        "labels": ["Part", "Spec"],
        "relationship_types": ["HAS_SPEC"],
        "node_count": nodes,
        "relationship_count": rels,
    }
    body = json.dumps(m, ensure_ascii=False, indent=2).encode("utf-8")
    (d / "manifest.json").write_bytes(body)
    (d / "manifest.json.sha256").write_bytes((hashlib.sha256(body).hexdigest() + "\n").encode())


main()
