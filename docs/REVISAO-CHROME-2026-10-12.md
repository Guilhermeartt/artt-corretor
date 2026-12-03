# Revisão do Chrome — 12/10/2026

## Causa e correções

- A aba Chrome executava código antigo da extensão. Nele, o badge tinha `hidden=true`, mas ainda calculava `display:flex`, enquanto seus campos de texto estavam ocultos por um ancestral. A fonte já define `#badge[hidden] { display: none }`.
- O host do popup era montado na raiz HTML, fora do top-layer de diálogos e fullscreen, podendo ficar cortado ou atrás do conteúdo. O runtime agora posiciona a UI em relação ao editor ativo e trata clipping, geometria e mudanças de layout, inclusive fullscreen, diálogos nativos e iframes.

## Validação e ativação

A fonte passou 25/25 cenários Chromium, 18 testes Node e verificação de sintaxe. A integração principal em modo layout-only também passou 6/6 cenários. A suíte cobre nested layout, scroller, resize, modal, transformação, diálogo nativo, fullscreen e iframe. A revisão visual local dos fixtures de modal, diálogo e fullscreen passou. Hash do conteúdo validado: `f5666a31303cf4618211df33f8a1b60f35b1bde30da67c231b15df2db4d5a0bf`.

A atualização altera apenas as fontes da extensão; ela ainda não foi ativada na instalação Chrome nem validada no CRM real. O gerenciamento automatizado de extensões foi bloqueado pela política das ferramentas. Para ativar manualmente, abra `chrome://extensions`, clique em **Recarregar** no artt e depois recarregue a aba CRM, protegendo qualquer rascunho antes. O CRM foi observado em modo readonly; não se alegam testes reais em seus modais, formulários ou aplicações. Nenhum app macOS foi alterado nesta rodada.
