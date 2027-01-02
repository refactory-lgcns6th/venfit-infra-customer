"""precheck-v11-backend 파드 안에서 도는 확인(scripts/precheck/v11_check.sh). 표준 라이브러리만 쓴다.

  python3 in_pod.py ports <host> <포트>...   포트마다 "<포트> open|closed"
  python3 in_pod.py review < 토큰            백엔드 서비스 계정으로 TokenReview: "<authenticated> <username>"
"""
import json
import socket
import ssl
import sys
import urllib.request
from concurrent.futures import ThreadPoolExecutor

SA = "/var/run/secrets/kubernetes.io/serviceaccount"


def port(host, p):
    try:
        socket.create_connection((host, int(p)), timeout=5).close()
        return f"{p} open"
    except OSError:
        return f"{p} closed"


def review(token):
    with open(f"{SA}/token", encoding="utf-8") as f:
        me = f.read()
    body = {"apiVersion": "authentication.k8s.io/v1", "kind": "TokenReview",
            "spec": {"token": token, "audiences": ["venfit-backend-tools"]}}
    req = urllib.request.Request("https://kubernetes.default.svc/apis/authentication.k8s.io/v1/tokenreviews", method="POST",
                                 data=json.dumps(body).encode(),
                                 headers={"authorization": f"Bearer {me}", "content-type": "application/json"})
    with urllib.request.urlopen(req, timeout=10, context=ssl.create_default_context(cafile=f"{SA}/ca.crt")) as r: # nosemgrep: dynamic-urllib-use-detected
        s = json.load(r)["status"]
    return f"{str(s.get('authenticated', False)).lower()} {s.get('user', {}).get('username', '-')}"


if sys.argv[1] == "ports":
    with ThreadPoolExecutor(8) as ex:
        print("\n".join(ex.map(lambda p: port(sys.argv[2], p), sys.argv[3:])))
else:
    print(review(sys.stdin.read().strip()))
