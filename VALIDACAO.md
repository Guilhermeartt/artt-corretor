# Validação do artt Corretor

Registro atualizado em 11/10/2026 no macOS 26.6.2 arm64 (Apple M4), com JDK
17.0.19, Swift 6.3, Node 22 e Ollama 0.34.3. O pacote anterior havia sido
validado parcialmente em Linux; os testes abaixo foram feitos no Mac real.

## Resultados executados

| Verificação | Resultado |
| --- | --- |
| `Instalar-artt.command` | App AppKit compilado e instalado em `~/Applications/artt Corretor.app`; motor LT 6.6 baixado do domínio oficial e SHA-256 conferido. |
| `macos/Instalar-App.command --noninteractive` | Recompilação arm64 e assinatura ad hoc verificadas; o instalador preservou a versão anterior em backup. |
| Motor próprio Java | Compilou com JDK 17 e iniciou via LaunchAgent em `127.0.0.1:8081`; LanguageTool interno apenas em `127.0.0.1:8082`. |
| Regras reais pt-BR | `Eu vai para a escola. Voçe chegou.` retornou erro de concordância e ortografia com offsets UTF-16. |
| Cache exato | Mesmo texto: primeira chamada ~1,3 s e repetição ~2,5 ms, com `MISS` e `HIT`; exemplo de execução, não promessa de latência geral. |
| Segurança HTTP | `Host` ou `Origin` remoto recebeu 403; respostas sem CORS global. Corpo e resposta têm limites; redirecionamentos são recusados. |
| IA local real | Ollama com `OLLAMA_NO_CLOUD=true`, modelo Qwen2.5 1.5B local. `Eu vai para a escola amanha.` retornou `Eu vou para a escola amanhã.` em 2,24 s. |
| IA opcional | Sem configuração/modelo, `/v1/rewrite` responde 503; idioma inválido e texto >4.000 UTF-16 respondem 400. |
| Testes da extensão | 15 testes Node passaram. A fixture automatizada em Chromium verificou 13 cenários de revisão, proteção de campos, dicionário, pausa e fluxo IA controlado. |
| Sintaxe e metadados | Bash, JavaScript, Python e `Info.plist` validados; Java e Swift compilaram. |

O teste instalado do proxy pode ser repetido com:

```bash
python3 tests/test-engine-wrapper.py
node --test extension/tests/extension.test.js
bash -n Instalar-artt.command engine/*.sh engine/*.command macos/Instalar-App.command
```

O teste de navegador usa Playwright e Chromium. Com o motor instalado ativo,
`python3 tests/run-integration.py` executa a fixture em um perfil de navegador
temporário. O teste do proxy acima também consulta a instalação ativa.

## Verificações manuais restantes

- Carregar `extension/` manualmente em Chrome/Edge, conceder acesso aos sites
  desejados e testar nos editores usados no dia a dia. O Chrome instalado não
  carregou service worker em uma tentativa headless; o Chromium de teste passou.
- Autorizar o app em Acessibilidade e verificar captura, atalho global,
  substituição da seleção e Serviços nos aplicativos de destino. Esses fluxos
  dependem das APIs de cada aplicativo e da permissão do macOS.
- Testar janela pequena e temas claro/escuro visualmente. A compilação e os
  testes automatizados não validam todos os detalhes da interface.

O app reconfere texto, seleção, campo, janela e aplicativo antes de substituir,
mas a API de Acessibilidade não oferece uma transação atômica. Uma mudança no
campo durante a aplicação ainda exige conferência humana. A IA local pode
alterar nuance ou estilo: seu resultado deve ser revisado antes de aplicar.

## Revisão funcional — 11/10/2026

A falha principal reportada no app macOS foi reproduzida e localizada: o `NSClickGestureRecognizer` do cartão consumia o clique no botão de sugestão. O delegate agora ignora eventos originados em `NSButton`. Antes, um clique resultava em `buttonClicks=0/cardClicks=1`; depois, `buttonClicks=1/cardClicks=0`. No teste real, `Voçe chegou.` virou `Você chegou.` ao clicar no chip. O build completo `-O` e a regressão persistida em `macos/tests/ClickSuggestionIntegration.swift` passaram.

O motor limita a saída da IA a 4.000 unidades UTF-16 e preserva a posição das perguntas; as regressões passaram no `SafetyTest`. Java compilou e o smoke test da fonte nova usou porta temporária com o LanguageTool ativo. No macOS, o `AppDelegate` desarma capturas antigas por colagem, Serviços ou nova captura; o monitor invalida estado de idioma desatualizado. A abertura de revisão monitorada invalida seleções e aplicações pendentes antes da leitura assíncrona, inclusive em falha, e o token de aplicação invalida respostas tardias.

Na extensão, foram corrigidos o popup “Tudo certo” durante a renderização, a limpeza do estado ocupado ao editar texto/idioma/dicionário e `badge[hidden]` com `display: none`. Passaram 17 testes Node e 15 cenários Chromium com motor local e IA controlada, incluindo clique e texto final em input, textarea, popup, contenteditable, ProseMirror, desfazer e resposta obsoleta. Typecheck Swift, compilação completa e verificações com cliente real para gramática, ortografia e IA também foram concluídos.

O app foi instalado em `~/Applications/artt Corretor.app`; `codesign --verify --deep --strict` passou e o app foi reaberto. Backup do app: `~/Library/Application Support/artt/backups/artt Corretor-20261011-183511.app`. A verificação de interface no app instalado corrigiu `Voçe chegou.` para `Você chegou.` ao clicar no botão e confirmou “Sugestão aplicada no revisor”. O JAR do motor foi atualizado e o LaunchAgent reiniciado; health/check, cache, validações Host/Origin, smoke do wrapper e chamada real de IA passaram. `ai.properties` e `qwen3:4b` foram preservados; backup do motor: `~/Library/Application Support/artt/engine/artt-engine.jar.backup-20261011-functional-review`. Permanecem pendentes testes manuais de Acessibilidade em aplicativos de terceiros.

## Pontuação e gramática — 11/10/2026

A revisão regular usa as regras locais do LanguageTool para português, cobrindo correspondências de concordância, regência e pontuação, além de regras locais restritas para `Olá tudo bem` → `Olá, tudo bem?`, `Olá Maria!` → `Olá, Maria!` e `sim mas` → `sim, mas`. A regra local de vocativo limita-se a `Olá`/`Oi` + nome + pontuação final, para não classificar títulos como “Bom Dia Brasil” como saudação. `Bom dia Ana` aparece coberto por regra do LanguageTool em português de Portugal no corpus, não por essa regra local; isso não é garantia para todas as variantes do idioma. Não se promete detectar toda vírgula ambígua ou todo caso de pontuação. No LanguageTool 6.6, aposto, oração anteposta, justaposição e certas crases não têm cobertura garantida.

A ação opcional **Melhorar com IA** é explícita, usa modelo local, oferece análise contextual condicionada às regras e guardas conservadoras, com prévia antes de aplicar. Ela não garante corrigir toda construção que as regras não reconhecem, incluindo certos casos de crase. O resultado não substitui revisão humana.

Os clientes suportam **Pontuação** e **Tipografia**. Testes de cliente passaram cobrindo inserção, remoção, desfazer e offsets com emoji: 6 casos AppKit, 18 testes Node e 19 cenários Chromium. Os testes Java e de corpus da fonte passaram: variantes pt-BR/pt-PT, UTF-16, casos negativos, fences, opções e sobreposição; também passou smoke da fonte nova em porta temporária com LanguageTool real, incluindo gramática, vírgula, conjunção, saudação, cache e Host/Origin. O motor foi implantado; health/check e smoke pós-deploy passaram, inclusive chamada real de IA HTTP 200. A consulta real `Olá tudo bem` retornou `Olá, tudo bem?` com categoria `ARTT_GREETING_QUESTION` e `cat=PUNCTUATION`. Backup do JAR anterior: `~/Library/Application Support/artt/engine/artt-engine.jar.backup-20261011-punctuation-review`; configuração e modelo foram preservados. O app instalado já suporta essa categoria e aplicar a sugestão, sem reinstalação para receber a nova regra. Para usar as fontes atualizadas da extensão, é necessário recarregá-la. O fallback macOS de `issueType`/test hook consta apenas no código-fonte, não no binário instalado.


## Perfil automático `picky` — 11/10/2026

O motor usa `picky` como perfil padrão de revisão automática, sem IA. O filtro seletivo por categoria suprime regras de estilo específicas e preserva `CLARITY` e gramática/conjunções pertinentes, ao mesmo tempo em que evita regras como `EU_NÓS_REMOVAL`. Para `Você chegou a testar a escrita`, sem erro gramatical, não há alerta normal; `FINAL_STOPS` oferece `.`, `?`, `!`, `:` e `;` sem escolher a intenção (offset 23, tamanho 7, texto incompleto falso). Frases corretas e terminações `!?` dos controles negativos foram preservadas; `,,` continua detectado como erro. Redundâncias relevantes permanecem disponíveis.

A validação comparou 6 frases corretas e 6 com erros em 3 perfis; o texto correto verificado não recebeu alerta. `javac`, `SafetyTest`, `ArttEnginePunctuationTest` e execução isolada contra LanguageTool real passaram. Em execução aquecida, as consultas ficaram em torno de 0,55–0,75 s. O deploy de `picky` e o microfix de compatibilidade passaram; backup do JAR anterior: `~/Library/Application Support/artt/engine/artt-engine.jar.backup-20261011-greeting-merge`. Health passou e configuração/modelo local foram preservados. O harness do app para correção automática, clique em sugestão e desfazer passou. No motor implantado, `Olá tudo bem` retorna `Olá, tudo bem?` com `ARTT_GREETING_QUESTION`; o exemplo `Você chegou a testar a escrita` mantém as alternativas de `FINAL_STOPS` sem inferir a intenção. A regra parcial de interjeição substitui a regra local completa somente quando a sugestão de vírgula é equivalente e não há outra sobreposição.

## Revisão do Chrome — 12/10/2026

A aba Chrome executava código antigo da extensão: o badge tinha `hidden=true`, mas ainda calculava `display:flex`, enquanto as áreas de texto eram ocultadas por um ancestral. A fonte atual define `#badge[hidden] { display: none }`. Também se corrigiu o host do popup, antes anexado à raiz HTML fora do top-layer de diálogos/fullscreen; o runtime posiciona a UI junto ao editor ativo e trata clipping, geometria e mudanças de layout, incluindo fullscreen, diálogo nativo e iframe.

A fonte passou 25/25 cenários Chromium, 18 testes Node e verificação de sintaxe. A integração principal em modo layout-only passou 6/6 cenários. A cobertura Chromium inclui nested layout, scroller, resize, modal, transformação, diálogo nativo, fullscreen e iframe. Visual QA local de fixtures de modal, diálogo e fullscreen passou. Hash do conteúdo validado: `f5666a31303cf4618211df33f8a1b60f35b1bde30da67c231b15df2db4d5a0bf`.

A atualização altera somente as fontes da extensão; não foi ativada na instalação do Chrome nem validada no CRM real. O gerenciamento automatizado de extensões foi bloqueado pela política das ferramentas. Para usar a versão nova, abra `chrome://extensions`, clique em **Recarregar** no artt e depois recarregue a aba CRM, protegendo qualquer rascunho antes. A observação do CRM foi readonly; não se alegam testes reais em modais, formulários ou aplicações. Nenhum app macOS foi alterado nesta rodada.

## Revisão do WhatsApp Web — 13/10/2026

O bloqueio anterior encaminhava qualquer editor baseado em Lexical para **Copiar**. A fonte nova permite aplicação somente no compositor reconhecido em `web.whatsapp.com`: `DIV` com atributos esperados e nós Lexical textuais `P`/`span`. A edição usa `insertText`/`delete` nativos em ranges direcionados, offsets UTF-16, remapeamento pós-foco e reconciliação para verificar o texto; não grava diretamente no modelo Lexical. Guardas de texto obsoleto permanecem. Outros editores estruturados seguem com cópia; reescrita completa com IA no WhatsApp também segue com cópia.

Em fixture local com Lexical 0.52+, passaram 5/5 cenários focados e 18/18 testes Node. Na suíte Chromium completa, 29 testes passaram e um foi explicitamente ignorado porque a API de fullscreen estava indisponível; não se reporta 30/30 aprovados. A cobertura incluiu integração com o modelo do editor, rerender, desfazer, segundo parágrafo e digitação, deleção nativa, stale update externo e fallback para cópia em formatação forte. Isso não valida uma conversa real no WhatsApp. A extensão não foi recarregada no Chrome nem testada em uma conversa real. Antes de ativar, preserve rascunhos, recarregue artt em `chrome://extensions` e recarregue a aba.
