# Validação da IA local — 11/10/2026

Instalação verificada no Mac: `qwen3:4b` (2.497.293.931 bytes) no Ollama gerenciado
pelo artt, `ai.properties` com `enabled=true` e `model=qwen3:4b`, motor saudável
em `127.0.0.1:8081`. A configuração anterior foi guardada em
`ai.properties.backup-20261011-155133`. As requisições de revisão por regras
continuam independentes da chamada de IA.

O wrapper usa o [chat local do Ollama](https://docs.ollama.com/api/chat), com
saída JSON, limite de tokens e resposta sem streaming. A IA tem 17 segundos;
antes e depois dela, o texto passa pelo LanguageTool local. O resultado só é
exposto se não perder pergunta, negação, nomes, números ou símbolos e se cada
troca lexical tiver apoio numa sugestão original do LanguageTool. Um conjunto
pequeno de acentos inequívocos também é permitido. Erros
objetivos remanescentes e novos avisos geram `422 UNSAFE_REWRITE`; o texto no
campo permanece intacto. Esses critérios são conservadores e não constituem
prova semântica completa.

Corpus real e holdouts: **12/14 respostas aceitas, 2/14 recusadas**. A frase
`agora quando eu escrevo auqi sera que ele corrige` virou `Agora, quando eu
escrevo aqui, será que ele corrige?` em 5.214 ms. `Eu vai para a escola
amanha.` virou `Eu vou para a escola amanhã.` em 2.491 ms. O holdout `quando
eu digito aqui sera que voce corrige` preservou a pergunta e corrigiu a
acentuação em 2.397 ms. `Nao quero cancelar a reuniao de amanha.` preservou a
negação e foi corrigido em 2.531 ms. A grafia unida `escrevoauqi` e uma
frase já correta que o modelo tentou alterar receberam 422; nenhuma sugestão
arriscada foi aplicada. As 14 entradas e saídas estão em
[`validation-results.json`](validation-results.json).

Mediana das 14 chamadas: **2.098 ms**. P95 amostral por *nearest rank*:
**5.214 ms**. Após descarregar explicitamente o modelo, uma correção fria de
`Eu vai...` levou **3.246 ms**. Uma chamada `/v2/check` executada durante a
IA terminou em **845 ms**. A amostra é pequena e local; não prevê todos os
textos nem a latência em outros Macs. O limite do cliente é 30 segundos; no
pior caso de configuração, 2 segundos de consulta de modelo, 4 de checagem
inicial, 17 de IA e 4 de validação final somam até 27 segundos.

Verificações executadas:

```sh
/usr/bin/python3 tests/benchmark-ai.py
/usr/bin/python3 tests/test-engine-wrapper.py
/bin/bash -n engine/common.sh engine/install-ai.sh engine/install.sh
/opt/homebrew/opt/openjdk@17/bin/javac -encoding UTF-8 -source 17 -target 17 -cp "$HOME/Library/Application Support/artt/engine/LanguageTool/libs/gson.jar" -d /tmp/artt-engine-check engine/src/ArttEngine.java tests/ArttEngineSafetyTest.java
/opt/homebrew/opt/openjdk@17/bin/java -cp "/tmp/artt-engine-check:$HOME/Library/Application Support/artt/engine/LanguageTool/libs/gson.jar" ArttEngineSafetyTest
```

O teste do wrapper, o teste determinístico de rejeição semântica e a sintaxe
dos scripts passaram. O benchmark foi executado contra o motor instalado, sem
serviços remotos. O validador pode recusar correções legítimas quando o
LanguageTool não reconhece o erro original; nesses casos, a revisão por regras
e o texto original continuam disponíveis.
