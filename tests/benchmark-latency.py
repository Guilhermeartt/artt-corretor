#!/usr/bin/env python3
"""Measure response times of the installed artt engine on this machine.

Usage: python3 tests/benchmark-latency.py [--no-ai] [--keep-loaded]

Reports the rule check (/v2/check) by text size and, when AI is configured, the
rewrite (/v1/rewrite) with the model unloaded ("a frio") and loaded ("aquecida").
Only talks to 127.0.0.1. Sample texts are synthetic; nothing is stored.
"""
import json
import platform
import statistics
import subprocess
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
import uuid

BASE = "http://127.0.0.1:8081"
OLLAMA = "http://127.0.0.1:11434"
opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))

# Twenty different sentences with everyday mistakes: a repeated sentence would be
# answered from the engine's sentence cache, and a model tends to drop repeated text.
SENTENCES = [
    "Eu vai para a escola amanha e depois volto pra casa.",
    "Voce acha que a reuniao de ontem foi produtiva para todos?",
    "Os relatorio que chegou hoje ainda precisa de revisão.",
    "Nós vamos discutir o orçamento na proxima semana.",
    "A equipe terminou o projeto mas ainda falta a documentação.",
    "Quando eu escrevo rapido acabo esquecendo algumas virgulas.",
    "O cliente pediu para nos enviar a proposta ate sexta-feira.",
    "Fazem dois anos que a empresa mudou de endereço.",
    "A gente precisamos conversar sobre os prazos do contrato.",
    "Ela disse que ia chegar cedo porem o transito estava parado.",
    "Segue em anexo as planilhas atualizadas do ultimo trimestre.",
    "Se eu ver o diretor amanhã aviso ele sobre a mudança.",
    "Houveram muitos problemas durante a instalação do sistema.",
    "O novo funcionario começou hoje e ja conhece toda a equipe.",
    "Por favor confirme se voces receberam o e-mail de ontem.",
    "A onde fica a sala de reunião do terceiro andar?",
    "Meu computador esta lento então vou reiniciar ele agora.",
    "Entre eu e você não existe nenhum problema pendente.",
    "As criança brincava no parque enquanto os pais conversava.",
    "Obrigado pela atenção e fico no aguardo de um retorno.",
]
REWRITE_CASES = [
    ("frase curta", "agora quando eu escrevo aqui sera que ele corrige"),
    ("parágrafo (~300 caracteres)", " ".join(SENTENCES[:6])),
    ("texto longo (~1.100 caracteres)", " ".join(SENTENCES)),
]


def call(url, body=None, content_type=None, timeout=60):
    headers = {"Content-Type": content_type} if content_type else {}
    request = urllib.request.Request(url, data=body, headers=headers)
    started = time.perf_counter()
    try:
        with opener.open(request, timeout=timeout) as response:
            payload = json.load(response)
            status = response.status
    except urllib.error.HTTPError as error:
        status, payload = error.code, json.load(error)
    return status, payload, (time.perf_counter() - started) * 1000


# A text typed without accents: almost every sentence has several spelling mistakes,
# the heaviest realistic case for the rules.
UNACCENTED = [
    "Voce nao esta aqui amanha porque o relatorio {} da reuniao nao chegou.",
    "Ja faz {} dias que o funcionario nao responde os e-mails do ultimo mes.",
    "A proxima reuniao sera no escritorio {} e voces tambem estao convidados.",
]


def sample_text(length, sentences=None):
    """About `length` characters in which every sentence is new to the engine's cache.

    A different number in each sentence does that without adding spelling mistakes
    (a random code such as "3fa9c1" would, and looking for its corrections is slow).
    """
    parts, size, index = [], 0, 0
    while size < length:
        number = uuid.uuid4().int % 900000 + 100000
        if sentences:
            parts.append(sentences[index % len(sentences)].format(number))
        else:
            parts.append("Nota {}: {}".format(number, SENTENCES[index % len(SENTENCES)]))
        size += len(parts[-1]) + 1
        index += 1
    return " ".join(parts)[:length]


def check(text):
    body = urllib.parse.urlencode({"text": text, "language": "pt-BR"}).encode()
    return call(BASE + "/v2/check", body, "application/x-www-form-urlencoded")


def rewrite(text):
    body = json.dumps({"text": text, "language": "pt-BR"}).encode()
    for _ in range(20):
        status, payload, elapsed = call(BASE + "/v1/rewrite", body, "application/json")
        if status != 429:
            return status, payload, elapsed
        time.sleep(1)  # another client is using the single rewrite slot
    return status, payload, elapsed


def machine():
    def sysctl(name):
        try:
            return subprocess.run(["/usr/sbin/sysctl", "-n", name], capture_output=True, text=True, timeout=5).stdout.strip()
        except Exception:
            return ""
    memory = sysctl("hw.memsize")
    return "{} · {} GB de memória · macOS {}".format(
        sysctl("machdep.cpu.brand_string") or platform.machine(),
        round(int(memory) / 2**30) if memory.isdigit() else "?",
        platform.mac_ver()[0] or "?")


def main():
    use_ai = "--no-ai" not in sys.argv
    keep_loaded = "--keep-loaded" in sys.argv
    status, health, _ = call(BASE + "/v1/health")
    if status != 200:
        raise SystemExit("O motor artt não respondeu em 127.0.0.1:8081. Inicie-o antes de medir.")
    print("Máquina:", machine())
    print()
    print("Verificação por regras (/v2/check), texto novo a cada chamada:")
    check(sample_text(40))  # warm the JVM path once
    for label, length in (("frase (60 caracteres)", 60), ("parágrafo (600)", 600),
                          ("página (3.000)", 3000), ("limite (19.000)", 19000)):
        times = []
        for _ in range(5):
            status, _, elapsed = check(sample_text(length))
            if status != 200:
                raise SystemExit(f"/v2/check devolveu HTTP {status}")
            times.append(elapsed)
        print(f"  {label:<34} mediana {statistics.median(times):6.0f} ms   máximo {max(times):6.0f} ms")
    status, _, heavy = check(sample_text(19000, UNACCENTED))
    print(f"  {'limite sem acentos (~1.400 erros)':<34} {heavy:14.0f} ms")
    # What typing feels like: the text was reviewed and one sentence changes.
    for label, length, sentences in (("página já revisada, 1 frase nova", 3000, None),
                                     ("limite já revisado, 1 frase nova", 19000, None),
                                     ("limite sem acentos, 1 frase nova", 19000, UNACCENTED)):
        times = []
        for _ in range(3):
            text = sample_text(length - 80, sentences)
            check(text)
            times.append(check(text + " Esta frase " + str(uuid.uuid4().int % 900000) + " acabou de ser digitada.")[2])
        print(f"  {label:<34} mediana {statistics.median(times):6.0f} ms   máximo {max(times):6.0f} ms")
    repeated = sample_text(600)
    check(repeated)
    print(f"  {'texto idêntico (resposta guardada)':<34} {check(repeated)[2]:6.1f} ms")

    if not use_ai:
        return
    print()
    if not health.get("aiConfigured"):
        print("IA: não configurada neste motor; medição de reescrita ignorada.")
        return
    model = health.get("aiModel", "")
    provider = health.get("aiProvider", "local")
    print(f"Reescrita por IA (/v1/rewrite) · provedor {provider} · modelo {model}:")
    if provider == "local" and not keep_loaded:
        # Unload the model so the first call measures loading it into memory.
        try:
            call(OLLAMA + "/api/generate", json.dumps({"model": model, "keep_alive": 0}).encode(), "application/json", 30)
            time.sleep(2)
        except Exception:
            pass
        status, payload, elapsed = rewrite(REWRITE_CASES[0][1])
        print(f"  {'primeira chamada, a frio':<32} {elapsed / 1000:5.1f} s   HTTP {status} {payload.get('error', 'ok')}")
    for label, text in REWRITE_CASES:
        times, outcomes = [], []
        for _ in range(3):
            status, payload, elapsed = rewrite(text)
            times.append(elapsed)
            outcomes.append(payload.get("error", "ok") if status != 200 else "ok")
        print(f"  {label:<32} mediana {statistics.median(times) / 1000:5.1f} s   máximo {max(times) / 1000:5.1f} s   {'/'.join(outcomes)}")
    if provider == "local":
        try:
            _, loaded, _ = call(OLLAMA + "/api/ps")
            for entry in loaded.get("models", []):
                print(f"  memória do modelo carregado: {entry.get('size', 0) / 2**30:.1f} GB ({entry.get('name')})")
        except Exception:
            pass


if __name__ == "__main__":
    main()
