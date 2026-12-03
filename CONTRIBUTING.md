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
xcrun swiftc -swift-version 5 -parse-as-library macos/Sources/LanguageEngine.swift tests/IncrementalCheckTest.swift -o /tmp/artt-incremental && /tmp/artt-incremental
```

Exigem o motor local em execução (`engine/Iniciar-Motor.command`):

```bash
python3 tests/test-engine-wrapper.py
```

Os testes de integração do aplicativo ficam em `macos/tests/`. Compile cada um com os arquivos de `macos/Sources/` exceto `main.swift`, por exemplo:

```bash
xcrun swiftc -swift-version 5 -parse-as-library -framework Cocoa -framework Carbon -framework ApplicationServices macos/Sources/LanguageEngine.swift macos/Sources/SystemHealth.swift macos/Sources/Accessibility.swift macos/Sources/AppDelegate.swift macos/tests/KeepSuggestionsIntegration.swift -o /tmp/artt-keep && /tmp/artt-keep
```

O teste com navegador real (`python3 tests/run-browser.py`) precisa do Playwright; veja `VALIDACAO.md`.

## Enviar uma alteração

1. Crie um branch a partir de `main`.
2. Faça a mudança com o menor alcance possível e inclua um teste quando alterar comportamento.
3. Rode os testes acima.
4. Abra um pull request explicando o problema, a solução e como você testou.

## Princípios do projeto

Alterações precisam preservar estes pontos:

- **Tudo local.** O texto do usuário só vai para `127.0.0.1`. Nada de telemetria, serviços em nuvem ou endereços configuráveis para fora da máquina.
- **O usuário decide.** Nenhuma correção é aplicada sem clique. O texto original nunca é alterado quando mudou desde a última revisão.
- **Campos sensíveis ficam de fora.** Senhas, cartões, códigos e e-mails não são lidos.
- **Sem reescrever o HTML dos editores.** A extensão usa edição nativa do navegador para manter o histórico de desfazer.

## Licença

Ao contribuir, você concorda que sua contribuição seja distribuída sob a [licença MIT](LICENSE) do projeto.
