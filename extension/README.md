# artt • Corretor de Português — extensão

Extensão Manifest V3 para Chrome e Edge. O motor de revisão é executado **somente no computador** em `http://127.0.0.1:8081/v2/check`. A opção **Melhorar com IA** usa `/v1/rewrite` e um modelo Ollama local, quando configurado.

## Instalação

1. Inicie o motor local com `Iniciar-Motor.command` do pacote principal artt.
2. Abra `chrome://extensions` ou `edge://extensions`.
3. Ative o modo de desenvolvedor e escolha **Carregar sem compactação**.
4. Selecione esta pasta `extension` (a pasta que contém `manifest.json`).
5. Recarregue as abas que já estavam abertas. Clique no ícone artt para confirmar **Motor local conectado**.

Para atualizar uma instalação já carregada, abra `chrome://extensions`, use **Recarregar** no cartão artt e recarregue a aba em que vai escrever. Antes de recarregar uma aba com um rascunho, salve ou proteja o texto.

## Uso

Ao escrever em um campo de texto, aguarde aproximadamente 700 ms. Clique no sublinhado ou no indicador artt para ver sugestões e aplique apenas as alterações que desejar. O popup oferece um editor para revisão manual, mesmo com a revisão automática desativada. Português do Brasil é o padrão; Português de Portugal está nas preferências.

Você pode pausar um domínio, desligar a revisão automática e adicionar palavras ao dicionário pessoal. O dicionário ignora apenas alertas de ortografia; avisos gramaticais continuam disponíveis.

**Melhorar com IA** é opcional e só consulta o modelo após seu clique. Compare original e sugestão antes de aplicar. Em campos `input` e `textarea` simples e no compositor ProseMirror do ChatGPT web, **Aplicar no campo** modifica o texto após conferir que ele não mudou. A aplicação direta da IA no ChatGPT exige que o texto inteiro caiba em um único trecho editável; caso contrário, a extensão oferece cópia. A IA aceita até 4.000 unidades UTF-16; se ela estiver indisponível, a revisão normal continua.

## Privacidade e limites

- Analisa o campo em que você escreve; não lê páginas inteiras nem a área de transferência. O botão “Copiar” apenas escreve a sugestão na área de transferência após seu clique.
- Campos de senha, e-mail, dados financeiros/documentos identificados e campos com `spellcheck="false"` ou `data-artt-ignore` ficam excluídos. A identificação por rótulos é conservadora e pode excluir algum campo comum.
- Usa só o endereço local fixo. Nenhum URL recebido da página pode modificar o destino da revisão.
- Aceita até 20.000 caracteres por revisão e 4.000 para melhoria com IA. Não salva o texto revisado. Preferências e dicionário ficam no armazenamento local da extensão.
- Editors simples com `contenteditable` são lidos por nós de texto. Correções usam a seleção do navegador e `insertText`, preservando a formatação ao redor; nunca sobrescrevem `innerHTML`.
- No compositor ProseMirror do ChatGPT web, clicar em uma sugestão aplica o trecho diretamente no campo. A extensão usa a edição nativa do navegador, preserva o estado do editor e o desfazer, e recusa sugestões antigas quando o texto muda. Trechos que atravessam quebras estruturais exigem revisão manual.
- No WhatsApp Web (`web.whatsapp.com`), a aplicação inline está limitada ao compositor `DIV` reconhecido e aos seus nós Lexical textuais `P`/`span`. A extensão usa `insertText`/`delete` nativos em ranges direcionados, remapeia após o foco e confere o texto reconciliado; não grava direto no modelo do editor. Reescritas completas com IA no WhatsApp continuam oferecendo cópia. Outros editores estruturados, incluindo Lexical fora dessa allowlist, recebem sugestões para copiar e aplicar manualmente até serem validados individualmente.
- Não funciona nas páginas internas do navegador, Chrome Web Store, PDFs do navegador, campos desenhados em canvas, aplicativos nativos ou campos marcados para não receber revisão. Google Docs em canvas não recebe correção inline.
- Ainda é uma versão de desenvolvimento, sem publicação na loja. Avalie sites e editores de uso frequente antes de uso diário.

## Validação

Na raiz do projeto: `node --test extension/tests/extension.test.js`.

Para repetir o teste isolado em Chromium com ProseMirror real (dependências de desenvolvimento fora da extensão):

```sh
npm install --prefix /tmp/artt-pm-test --no-audit --no-fund playwright esbuild prosemirror-model prosemirror-state prosemirror-view prosemirror-schema-basic
NODE_PATH=/tmp/artt-pm-test/node_modules PLAYWRIGHT_BROWSERS_PATH=/tmp/artt-pw-browsers node tests/chatgpt-prosemirror-browser.cjs
```

Esse teste cobre aplicação direta, sincronização do estado do editor, emoji, desfazer, recusa de revisão antiga e aplicação explícita da IA. A instalação de Chromium pelo Playwright pode ser necessária no primeiro uso.

Use `tests/fixture.html` via um servidor HTTP local para verificar inputs, textarea, formatação e campos excluídos. O motor local fornece os resultados de revisão; os testes unitários usam respostas controladas para validar integridade e destino das requisições.

## Motor local

Esta extensão usa os endpoints fixos do motor artt. A melhoria por IA é opcional e depende de um modelo Ollama instalado localmente.
