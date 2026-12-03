# Revisão do WhatsApp Web — 13/10/2026

A aplicação direta de sugestões era bloqueada para qualquer editor que usasse modelo Lexical, encaminhando a ação para **Copiar**. A fonte nova cria uma allowlist estreita para `web.whatsapp.com` e o compositor reconhecido: `DIV` com atributos esperados e conteúdo lexical textual em `P`/`span`. Outros editores estruturados continuam com cópia.

A aplicação usa `insertText`/`delete` nativos em ranges direcionados, preserva offsets UTF-16, remapeia depois do foco e reconcilia o texto para verificar o resultado. Não escreve diretamente no modelo Lexical e mantém as guardas contra sugestões antigas. Reescrita completa com IA no WhatsApp continua oferecendo apenas cópia.

A fixture local usa Lexical 0.52+. Passaram 5/5 cenários focados e 18/18 testes Node. Na suíte Chromium completa, 29 testes passaram e um cenário foi explicitamente ignorado porque a API de fullscreen não estava disponível; portanto, o resultado não é 30/30 testes aprovados. A cobertura incluiu modelo do editor, rerender, desfazer, segundo parágrafo e digitação, deleção nativa, texto obsoleto atualizado externamente, formatação forte com fallback para cópia e aplicação nos demais fixtures. Isso não valida uma conversa real no WhatsApp. A extensão ainda não foi recarregada no Chrome; preserve rascunhos antes de recarregar a extensão e a aba.
