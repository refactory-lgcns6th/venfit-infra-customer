"""합성 그래프 묶음의 manifest.json과 manifest.json.sha256을 만든다. 형식은 venfit-deploy apps/neo4j/README.md.

사용: python manifest.py <묶음 폴더> <버전 1~4>
"""
import hashlib
import json
import pathlib
import sys

COUNTS = {1: (8, 3), 2: (9, 4), 3: (9, 4), 4: (10, 4)}  # 버전 → (노드 수, 관계 수)


def sha256(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def main():
    d, ver = pathlib.Path(sys.argv[1]), int(sys.argv[2])

    def item(v, key):
        nodes, rels = COUNTS[v]
        return {"version": v, "key": f"graph/{key}", "sha256": sha256(d / key), "node_count": nodes, "relationship_count": rels}

    m = {  # 배포 묶음 목록 v2의 payload(작업 지시 v11). 그래프만 채운다
        "bundle_version": ver,
        "created_at": "2026-12-24T00:00:00Z",
        "schemas": [],
        "datasets": {
            "graph": {
                "full": {**item(1, "base-v1.dump"), "labels": ["Part", "Spec"], "relationship_types": ["HAS_SPEC"]},
                "deltas": [item(v, f"delta-v{v}.cypher") for v in range(2, ver + 1)],
            },
        },
    }
    body = json.dumps(m, ensure_ascii=False, indent=2).encode("utf-8")
    (d / "manifest.json").write_bytes(body)
    (d / "manifest.json.sha256").write_bytes((hashlib.sha256(body).hexdigest() + "\n").encode())


main()
