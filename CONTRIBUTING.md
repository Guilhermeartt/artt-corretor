# Como contribuir

Obrigado pelo interesse em melhorar o artt. Este guia explica como relatar um problema, preparar o ambiente e enviar uma alteração.

## Relatar um problema ou sugerir algo

Abra uma [issue](../../issues) e informe:

- o que você fez, o que esperava e o que aconteceu;
- onde ocorreu: extensão (qual site e navegador) ou aplicativo macOS (qual aplicativo de origem);
- versões do macOS e do navegador;
- uma frase de exemplo que reproduza o caso, **sem dados pessoais**.

Para regras de português (falso alerta ou erro não detectado), inclua a frase exata e a correção esperada. As regras vêm do LanguageTool; quando o problema for da regra em si, vale relatar também no [projeto deles](https://github.com/languagetool-org/languagetool).

## Preparar o ambiente

Requisitos: macOS 13 ou posterior, ferramentas de linha de comando da Apple (`xcode-select --install`), JDK 17 ou posterior, Node.js 18 ou posterior e Chrome ou Edge.

1. Clone o repositório.
2. Execute `Instalar-artt.command` para instalar o motor local e compilar o aplicativo.
3. Em `chrome://extensions`, ative o **Modo do desenvolvedor**, clique em **Carregar sem compactação** e selecione a pasta `extension`.

Depois de alterar a extensão, recarregue-a em `chrome://extensions` **e** atualize as abas abertas. Depois de alterar o aplicativo, feche-o e execute `macos/Instalar-App.command`.

## Estrutura

| Pasta | Conteúdo |
|---|---|
| `extension/` | Extensão Manifest V3: `content.js` (interface na página), `background.js` (comunicação com o motor), `text-utils.js` (funções puras, testáveis). |
| `macos/` | Aplicativo nativo em Swift, compilado direto com `swiftc`. |
| `engine/` | Coordenador Java em `127.0.0.1:8081` e scripts de instalação do LanguageTool e da IA local opcional. |
| `tests/` | Testes do motor, do aplicativo e de integração com navegador. |
| `docs/` | Relatórios de validação e guia visual. |

## Rodar os testes

Não exigem o motor em execução:

```bash
node --test extension/tests/extension.test.js
```

```bash
xcrun swiftc -swift-version 5 -parse-as-library macos/Sources/LanguageEngine.swift tests/IncrementalCheckTest.swift -o "$TMPDIR/artt-incremental" && "$TMPDIR/artt-incremental"
```

Os testes do motor em Java usam o `gson.jar` que vem com o LanguageTool instalado (`engine/Instalar-Motor.command`), mas não chamam o motor:

```bash
GSON="$HOME/Library/Application Support/artt/engine/LanguageTool/libs/gson.jar"; javac -encoding UTF-8 --release 17 -cp "$GSON" -d "$TMPDIR/artt-engine-check" engine/src/ArttEngine.java tests/ArttEngineSafetyTest.java tests/ArttEnginePunctuationTest.java && java -cp "$TMPDIR/artt-engine-check:$GSON" ArttEngineSafetyTest && java -cp "$TMPDIR/artt-engine-check:$GSON" ArttEnginePunctuationTest
```

Exigem o motor local em execução (`engine/Iniciar-Motor.command`):

```bash
python3 tests/test-engine-wrapper.py
```

```bash
python3 tests/test-api-provider.py
```

O segundo sobe um motor separado e um serviço de API falso em loopback (com uma chave descartável, apagada ao final). `python3 tests/benchmark-latency.py` mede os tempos de resposta.

Os testes de integração do aplicativo ficam em `macos/tests/`. Compile cada um com os arquivos de `macos/Sources/` exceto `main.swift`, por exemplo:

```bash
xcrun swiftc -swift-version 5 -parse-as-library -framework Cocoa -framework Carbon -framework ApplicationServices macos/Sources/LanguageEngine.swift macos/Sources/SystemHealth.swift macos/Sources/Accessibility.swift macos/Sources/AppDelegate.swift macos/tests/KeepSuggestionsIntegration.swift -o "$TMPDIR/artt-keep" && "$TMPDIR/artt-keep"
```

O teste com navegador real precisa do motor em execução e do Playwright com seu Chromium, que não fazem parte do projeto. Instale-os em uma pasta à parte e aponte `ARTT_TEST_DEPS` para ela:

```bash
npm install --prefix "$TMPDIR/artt-test-deps" --no-audit --no-fund playwright && "$TMPDIR/artt-test-deps/node_modules/.bin/playwright" install chromium
```

```bash
ARTT_TEST_DEPS="$TMPDIR/artt-test-deps" python3 tests/run-browser.py
```

O teste do editor do ChatGPT (`tests/chatgpt-prosemirror-browser.cjs`) pede mais algumas bibliotecas; os comandos estão em [extension/README.md](extension/README.md).

## Enviar uma alteração

1. Crie um branch a partir de `main`.
2. Faça a mudança com o menor alcance possível e inclua um teste quando alterar comportamento.
3. Rode os testes acima.
4. Abra um pull request explicando o problema, a solução e como você testou.

## Princípios do projeto

Alterações precisam preservar estes pontos:

- **Local por padrão.** A revisão só fala com `127.0.0.1`, sem telemetria. A única saída é a IA por API, opcional: destino vindo apenas de `ai.properties`, chave no Keychain e envio só com clique e confirmação do usuário. Veja [SECURITY.md](SECURITY.md).
- **O usuário decide.** Nenhuma correção é aplicada sem clique. O texto original nunca é alterado quando mudou desde a última revisão.
- **Campos sensíveis ficam de fora.** Senhas, cartões, códigos e e-mails não são lidos.
- **Sem reescrever o HTML dos editores.** A extensão usa edição nativa do navegador para manter o histórico de desfazer.

## Licença

Ao contribuir, você concorda que sua contribuição seja distribuída sob a [licença MIT](LICENSE) do projeto.
