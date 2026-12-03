#!/usr/bin/env python3
"""Smoke test the installed artt engine at 127.0.0.1:8081."""
import json
import time
import urllib.error
import urllib.parse
import urllib.request
import uuid

BASE = "http://127.0.0.1:8081"
opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))


def request(path, body=None, content_type=None, extra_headers=None):
    headers = {"Content-Type": content_type} if content_type else {}
    headers.update(extra_headers or {})
    req = urllib.request.Request(BASE + path, data=body, headers=headers)
    try:
        with opener.open(req, timeout=45) as response:
            return response.status, dict(response.headers), json.load(response)
    except urllib.error.HTTPError as error:
        return error.code, dict(error.headers), json.load(error)


status, _, health = request("/v1/health")
assert status == 200 and health["status"] == "ok"
status, _, languages = request("/v2/languages")
assert status == 200 and any(item["longCode"] == "pt-BR" for item in languages)

text = "Eu vai para a escola. Voçe chegou. " + uuid.uuid4().hex
body = urllib.parse.urlencode({"language": "pt-BR", "text": text}).encode()
start = time.perf_counter()
status, first_headers, first = request("/v2/check", body, "application/x-www-form-urlencoded")
first_ms = (time.perf_counter() - start) * 1000
assert status == 200 and first_headers.get("X-artt-cache") == "MISS"
assert {item["rule"]["issueType"] for item in first["matches"]} >= {"grammar", "misspelling"}

start = time.perf_counter()
status, second_headers, second = request("/v2/check", body, "application/x-www-form-urlencoded")
hit_ms = (time.perf_counter() - start) * 1000
assert status == 200 and second_headers.get("X-artt-cache") == "HIT" and second == first
status, _, health_after = request("/v1/health")
assert health_after["cacheHits"] > health["cacheHits"]

status, _, invalid = request("/v1/rewrite", b'{"text":"a","language":"invalid"}', "application/json")
assert status == 400 and invalid["error"] == "INVALID_LANGUAGE"
status, _, rewrite = request("/v1/rewrite", '{"text":"olá","language":"pt-BR"}'.encode(), "application/json")
assert ((status == 503 and rewrite["error"] == "AI_UNAVAILABLE")
        or (status == 422 and rewrite["error"] == "UNSAFE_REWRITE")
        or (status == 200 and isinstance(rewrite["text"], str)))
ai_status = status
status, _, oversized = request("/v1/rewrite", json.dumps({"text": "a" * 4001, "language": "pt-BR"}).encode(), "application/json")
assert status == 400 and oversized["error"] == "INVALID_TEXT"
status, _, forbidden = request("/v1/health", extra_headers={"Host": "unrelated.invalid:8081"})
assert status == 403 and forbidden["error"] == "FORBIDDEN"
status, _, forbidden = request("/v1/health", extra_headers={"Origin": "http://unrelated.invalid"})
assert status == 403 and forbidden["error"] == "FORBIDDEN"

print(f"Engine proxy, Portuguese rules, exact cache, AI status {ai_status} and origin guard: PASS (miss {first_ms:.1f} ms; hit {hit_ms:.1f} ms)")
