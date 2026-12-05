#!/usr/bin/env python3
"""Exercise the optional API provider of the artt engine without any real service.

Usage: python3 tests/test-api-provider.py

Compiles engine/src/ArttEngine.java, starts a second engine on a free loopback port
(the installed one on 8081 is not touched) and points it at a fake OpenAI-compatible
server that runs inside this script. A throwaway key is stored in the login keychain
for the duration of the test and removed at the end. Needs macOS, a JDK 17+ and the
LanguageTool that Instalar-Motor.command installs. Nothing leaves 127.0.0.1.
"""
import http.server
import json
import os
import secrets
import shutil
import socket
import subprocess
import sys
import tempfile
import threading
import time
import urllib.error
import urllib.request
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent
ENGINE_HOME = Path.home() / "Library/Application Support/artt/engine"
LT_ROOT = ENGINE_HOME / "LanguageTool"
GSON = LT_ROOT / "libs/gson.jar"
SERVICE = "artt-corretor-api-key"
opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))


def free_port():
    with socket.socket() as probe:
        probe.bind(("127.0.0.1", 0))
        return probe.getsockname()[1]


def find_java():
    plist = Path.home() / "Library/LaunchAgents/com.artt.languagetool.plist"
    candidates = []
    if plist.exists():
        found = subprocess.run(["/usr/libexec/PlistBuddy", "-c", "Print :ProgramArguments:0", str(plist)],
                               capture_output=True, text=True).stdout.strip()
        candidates.append(found)
    candidates += [shutil.which("java") or "", "/opt/homebrew/opt/openjdk@17/bin/java"]
    for candidate in candidates:
        if candidate and Path(candidate).exists() and (Path(candidate).parent / "javac").exists():
            return candidate
    raise SystemExit("JDK 17+ não encontrado (java e javac).")


class Provider(http.server.BaseHTTPRequestHandler):
    """A fake chat-completions endpoint. `plan` decides the next answer."""
    plan = {"status": 200, "content": "", "delay": 0.0}
    seen = []

    def log_message(self, *args):
        pass

    def do_GET(self):
        Provider.seen.append(("GET", self.path, self.headers.get("Authorization"), None))
        self.reply(200, {"data": [{"id": "modelo-de-teste"}]})

    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers.get("Content-Length", "0"))) or b"{}")
        Provider.seen.append(("POST", self.path, self.headers.get("Authorization"), body))
        plan = dict(Provider.plan)
        time.sleep(plan.get("delay", 0))
        if plan["status"] == 302:
            self.send_response(302)
            self.send_header("Location", f"http://127.0.0.1:{self.server.server_port}/elsewhere")
            self.send_header("Content-Length", "0")
            self.end_headers()
            return
        if plan["status"] != 200:
            # A real provider may echo request details in errors; the engine must not relay them.
            self.reply(plan["status"], {"error": {"message": "segredo-do-provedor " + str(self.headers.get("Authorization"))}})
            return
        self.reply(200, {"id": "chatcmpl-teste", "usage": {"total_tokens": 1},
                         "choices": [{"index": 0, "finish_reason": plan.get("finish", "stop"),
                                      "message": {"role": "assistant", "content": plan["content"]}}]})

    def reply(self, status, payload):
        data = json.dumps(payload).encode()
        try:
            self.send_response(status)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)
        except OSError:
            pass  # the engine dropped a superseded call


def call(base, path, payload=None, headers=None, form=None):
    data = None
    request_headers = dict(headers or {})
    if payload is not None:
        data = json.dumps(payload).encode()
        request_headers.setdefault("Content-Type", "application/json")
    if form is not None:
        data = form.encode()
        request_headers.setdefault("Content-Type", "application/x-www-form-urlencoded")
    request = urllib.request.Request(base + path, data=data, headers=request_headers)
    try:
        with opener.open(request, timeout=90) as response:
            return response.status, json.load(response)
    except urllib.error.HTTPError as error:
        return error.code, json.load(error)


def keychain(command):
    return subprocess.run(["/usr/bin/security", "-i"], input=command + "\n", text=True,
                          capture_output=True).returncode


def main():
    if sys.platform != "darwin" or not GSON.exists():
        raise SystemExit("Instale o motor (engine/Instalar-Motor.command) antes deste teste.")
    java = find_java()
    work = Path(tempfile.mkdtemp(prefix="artt-api-test."))
    provider = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Provider)
    provider_port = provider.server_port
    host = f"127.0.0.1:{provider_port}"
    threading.Thread(target=provider.serve_forever, daemon=True).start()
    key = "artt-teste-" + secrets.token_hex(16)
    engine = None
    try:
        subprocess.run([str(Path(java).parent / "javac"), "-encoding", "UTF-8", "-nowarn", "-cp", str(GSON),
                        "-d", str(work / "classes"), str(REPO / "engine/src/ArttEngine.java")],
                       check=True, capture_output=True)
        root = work / "engine"
        root.mkdir()
        shutil.copy(REPO / "engine/server.properties", root / "server.properties")
        (root / "ai.properties").write_text(
            f"enabled=true\nprovider=api\nmodel=qwen3:4b\napi.base_url=http://{host}/v1\napi.model=modelo-de-teste\n")
        assert keychain(f"add-generic-password -U -s {SERVICE} -a {host} -l artt-teste -w {key}") == 0
        port = free_port()
        base = f"http://127.0.0.1:{port}"
        engine = subprocess.Popen([java, "-Xmx128m", "-Djava.net.preferIPv4Stack=true", f"-Dartt.port={port}",
                                   "-cp", f"{work / 'classes'}:{GSON}", "ArttEngine", str(root), str(LT_ROOT), java],
                                  stdout=open(root / "stdout.log", "w"), stderr=open(root / "stderr.log", "w"))
        starting_seen = False
        for _ in range(120):
            try:
                status, health = call(base, "/v1/health")
                starting_seen = starting_seen or health.get("status") == "starting"
                if status == 200:
                    break
            except OSError:
                pass
            time.sleep(0.5)
        else:
            raise AssertionError("o motor de teste não iniciou")

        assert health["aiConfigured"] is True and health["aiProvider"] == "api", health
        assert health["aiRemote"] is True and health["aiHost"] == host and health["aiModel"] == "modelo-de-teste", health
        assert key not in json.dumps(health)

        text = "Eu vai para a escola amanha."
        ask = {"text": text, "language": "pt-BR"}
        agreed = dict(ask, remote=True, remoteHost=host)

        # 1. Nothing is sent without the user's consent for this exact destination.
        Provider.plan = {"status": 200, "content": "Eu vou para a escola amanhã."}
        for body in (ask, dict(ask, remote=True), dict(ask, remote=True, remoteHost="api.openai.com"),
                     dict(ask, remote="true", remoteHost=host)):
            status, answer = call(base, "/v1/rewrite", body)
            assert status == 428 and answer == {"error": "REMOTE_CONSENT_REQUIRED", "aiHost": host}, (body, answer)
        assert not Provider.seen, "texto enviado sem consentimento"

        # 2. With consent: the key goes in the Authorization header, the text in one user message.
        status, answer = call(base, "/v1/rewrite", agreed)
        assert status == 200 and answer == {"remote": True, "text": "Eu vou para a escola amanhã."}, answer
        method, path, authorization, sent = Provider.seen[-1]
        assert (method, path, authorization) == ("POST", "/v1/chat/completions", "Bearer " + key)
        assert sent["model"] == "modelo-de-teste" and sent["stream"] is False
        assert [m["role"] for m in sent["messages"]] == ["system", "user"] and sent["messages"][1]["content"] == text
        assert set(sent) == {"model", "stream", "messages"}

        # 3. The same guard as the local model: meaning changes are refused, safe parts are kept.
        Provider.plan["content"] = "Eu não vou para a escola amanhã."
        assert call(base, "/v1/rewrite", agreed) == (422, {"error": "UNSAFE_REWRITE"})
        Provider.plan["content"] = text
        assert call(base, "/v1/rewrite", agreed) == (200, {"remote": True, "text": text, "unchanged": True})
        paragraph = "Os relatorio que chegou hoje ainda precisa de revisão. Eu fui no mercado ontem."
        Provider.plan["content"] = "Os relatórios que chegaram hoje ainda precisam de revisão. Eu fui ao shopping ontem."
        status, answer = call(base, "/v1/rewrite", dict(agreed, text=paragraph))
        assert status == 200 and answer["text"] == "Os relatórios que chegaram hoje ainda precisam de revisão. Eu fui no mercado ontem.", answer
        Provider.plan["content"] = "```\nEu vou para a escola amanhã.\n```"
        assert call(base, "/v1/rewrite", agreed)[1]["text"] == "Eu vou para a escola amanhã."
        Provider.plan = {"status": 200, "content": "Eu vou para a escola amanhã.", "finish": "length"}
        assert call(base, "/v1/rewrite", agreed) == (503, {"error": "AI_UNAVAILABLE"})

        # 4. Provider failures become fixed codes; nothing the provider says is relayed.
        for provider_status, code, engine_status in ((401, "AI_KEY_REJECTED", 503), (403, "AI_KEY_REJECTED", 503),
                                                     (429, "AI_PROVIDER_LIMIT", 429), (404, "AI_REQUEST_REJECTED", 503),
                                                     (400, "AI_REQUEST_REJECTED", 503), (500, "AI_UNAVAILABLE", 503),
                                                     (302, "AI_UNAVAILABLE", 503)):
            Provider.plan = {"status": provider_status, "content": ""}
            assert call(base, "/v1/rewrite", agreed) == (engine_status, {"error": code}), provider_status
        assert not any(path == "/elsewhere" for _, path, _, _ in Provider.seen), "redirecionamento seguido"

        # 5. The newest request wins; the abandoned one is cancelled instead of blocking it.
        Provider.plan = {"status": 200, "content": "Eu vou para a escola amanhã.", "delay": 3.0}
        slow = {}
        waiting = threading.Thread(target=lambda: slow.update(result=call(base, "/v1/rewrite", agreed)))
        waiting.start()
        time.sleep(1.0)
        Provider.plan = {"status": 200, "content": "Eu vou para a escola amanhã."}
        started = time.perf_counter()
        assert call(base, "/v1/rewrite", agreed)[0] == 200
        assert time.perf_counter() - started < 2.5, "a chamada nova esperou a antiga"
        waiting.join()
        assert slow["result"] == (409, {"error": "SUPERSEDED"}), slow

        # 6. Guard of the public port and of what reaches LanguageTool.
        assert call(base, "/v1/health", headers={"Origin": "https://example.com"})[0] == 403
        assert call(base, "/v1/health", headers={"Host": "localhost:" + str(port)})[0] == 403
        assert call(base, "/v2/check", form="language=pt-BR&text=Eu+vai&callback=f") == (400, {"error": "INVALID_REQUEST"})
        status, checked = call(base, "/v2/check", form="language=pt-BR&text=Eu+vai+para+a+escola.")
        assert status == 200 and checked["matches"], checked

        # 7. A runaway client cannot spend without limit.
        Provider.plan = {"status": 200, "content": text}
        codes = [call(base, "/v1/rewrite", agreed)[1].get("error") for _ in range(70)]
        assert "AI_LIMIT" in codes and codes.index("AI_LIMIT") >= 30, codes

        # 8. Without the key in the keychain there is no call at all.
        assert keychain(f"delete-generic-password -s {SERVICE} -a {host}") == 0
        before = len(Provider.seen)
        assert call(base, "/v1/rewrite", agreed) == (503, {"error": "AI_KEY_MISSING"})
        assert len(Provider.seen) == before

        # 9. The key and the texts never reach the engine's files.
        engine.terminate()
        engine.wait(timeout=15)
        for file in root.iterdir():
            content = file.read_bytes()
            assert key.encode() not in content, f"chave em {file.name}"
            assert "relatórios".encode() not in content and b"escola" not in content, f"texto em {file.name}"
        print(f"API provider: consent, key handling, guard, error codes, last-wins and limits: PASS"
              f"{' (starting state seen)' if starting_seen else ''}")
    finally:
        keychain(f"delete-generic-password -s {SERVICE} -a {host}")
        if engine and engine.poll() is None:
            engine.terminate()  # a clean stop lets the engine close its LanguageTool process
            try:
                engine.wait(timeout=15)
            except subprocess.TimeoutExpired:
                engine.kill()
        # An engine that was killed cannot stop its child; the temporary folder in the
        # command line identifies the processes of this run and nothing else.
        subprocess.run(["/usr/bin/pkill", "-f", str(work)], capture_output=True)
        provider.shutdown()
        shutil.rmtree(work, ignore_errors=True)


if __name__ == "__main__":
    main()
