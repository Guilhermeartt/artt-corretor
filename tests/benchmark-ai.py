#!/usr/bin/env python3
"""Exercise the installed local rewrite API and measure rule checks during inference."""
import concurrent.futures
import json
from pathlib import Path
import time
import urllib.error
import urllib.parse
import urllib.request

BASE = "http://127.0.0.1:8081"
opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))
CASES = [
    "Agora quando eu escrevo aqui será que ele corrige",
    "agora quando eu escrevo auqi sera que ele corrige",
    "agora quando eu escrevoauqi sera que ele corrige",
    "Eu vai para a escola amanha.",
    "Quero que ele aplique a correção diretamente no campo do ChatGPT quando eu clicar na sugestão, como o LanguageTool, sem precisar copiar e colar.",
    "Ele alterou o sentido do texto e ainda escreveu errado.",
    "Eu não quero que ele mude o sentido do texto.",
    "Instale o Qwen3 4B no Mac de 16 GB.",
    "A ideia é construir um motor mais moderno, mais simples, mais dinâmico, mais inteligente.",
    "Agora será que funciona? Depois testamos.",
    "Gosto de café ☕ e de música 🎵.",
    "quando eu digito aqui sera que voce corrige",
    "Se eu escrever aqui, você corrige os erros?",
    "Nao quero cancelar a reuniao de amanha.",
]


def call(path, body, content_type):
    req = urllib.request.Request(BASE + path, data=body, headers={"Content-Type": content_type})
    started = time.perf_counter()
    try:
        with opener.open(req, timeout=30) as response:
            return response.status, json.load(response), round((time.perf_counter() - started) * 1000)
    except urllib.error.HTTPError as error:
        return error.code, json.load(error), round((time.perf_counter() - started) * 1000)


def rewrite(text):
    return call("/v1/rewrite", json.dumps({"text": text, "language": "pt-BR"}).encode(), "application/json")


def check(text):
    body = urllib.parse.urlencode({"text": text, "language": "pt-BR"}).encode()
    return call("/v2/check", body, "application/x-www-form-urlencoded")


def main():
    results = []
    failures = []
    for index, original in enumerate(CASES):
        if index == 1:
            with concurrent.futures.ThreadPoolExecutor(max_workers=2) as pool:
                future = pool.submit(rewrite, original)
                time.sleep(0.1)
                check_status, check_data, check_ms = check("Eu vai para a escola. " + str(time.time_ns()))
                assert check_status == 200 and isinstance(check_data["matches"], list)
                status, data, ms = future.result()
                print(f"/v2/check durante IA: {check_ms} ms")
        else:
            status, data, ms = rewrite(original)
        if status not in (200, 422):
            failures.append((original, status, data))
        if status == 200:
            corrected = data["text"]
            if not isinstance(corrected, str) or not corrected:
                failures.append((original, status, data))
                continue
            if "será que" in original or "sera que" in original:
                if "será que" not in corrected or "?" not in corrected:
                    failures.append((original, status, data))
            if "não" in original:
                if "não" not in corrected:
                    failures.append((original, status, data))
        elif status == 422 and data.get("error") != "UNSAFE_REWRITE":
            failures.append((original, status, data))
        results.append({"original": original, "status": status, "result": data, "ms": ms})
        print(f"{index + 1:02d}: HTTP {status}, {ms} ms, {data}")
    accepted = sum(row["status"] == 200 for row in results)
    print(f"Aceitas: {accepted}/{len(results)}; recusadas com original preservado: {len(results)-accepted}/{len(results)}")
    output = Path("engine/validation-results.json")
    output.write_text(json.dumps({"cases": results, "failures": failures}, ensure_ascii=False, indent=2) + "\n")
    print(f"Resultados: {output}")
    if failures:
        raise AssertionError(f"{len(failures)} violações detectadas")


if __name__ == "__main__":
    main()
