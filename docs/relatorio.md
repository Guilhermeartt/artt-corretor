# artt — relatório de arquitetura, uso e validação

Preparado em 11 de outubro de 2026. Relatório estático desta entrega; a saúde atual é mostrada no painel **Saúde do sistema…** do app artt.

> **Atualização de 5 de dezembro de 2026.** Este relatório registra a entrega de outubro; medições e contagens de testes são daquela data. Desde então:
>
> - **Melhorar com IA** pode usar, além do modelo local, um serviço compatível com a API da OpenAI, com a sua chave guardada no Keychain e confirmação do endereço a cada envio. A revisão normal continua só no computador.
> - O LanguageTool interno usa uma porta de loopback sorteada a cada início (era a 8082).
> - A IA local tem 45 segundos de prazo (eram 17), e um pedido novo cancela o anterior.
> - Rever um texto depois de uma edição leva centésimos de segundo, porque o motor guarda na memória as frases já analisadas.
>
> O estado atual está no [README](../README.md), no [README do motor](../engine/README.md), em [SECURITY.md](../SECURITY.md) e na última seção de [VALIDACAO.md](../VALIDACAO.md).

## Configuração final e saúde

Em **11/10/2026 às 19h10 (Brasília)**, `/v1/health` respondeu `status: ok`, `aiConfigured: true` e `aiModel: qwen3:4b`. O estado `ok` usa a disponibilidade do processo LanguageTool; uma chamada direta posterior a `127.0.0.1:8082/v2/languages` também respondeu HTTP 200. O Ollama local respondeu em `127.0.0.1:11434`: `/api/tags` listou `qwen3:4b` (2.497.293.931 bytes, Q4_K_M) e `qwen2.5:1.5b` (986.061.892 bytes); `/api/ps` mostrou Qwen3 carregado naquele instante. O modelo pode voltar a repouso automaticamente. Esta observação tem data e hora e não representa o estado atual após o registro.

Para verificar agora, abra `~/Applications/artt Corretor.app`, acesse **Saúde do sistema…** no menu artt ou no revisor e clique em **Verificar agora**. O painel atualiza a cada 20 segundos enquanto aberto e separa os estados do motor/LanguageTool, Ollama, modelo configurado, modelo baixado e modelo em memória. “Em repouso” significa que o modelo baixado será carregado no próximo uso. O painel consulta apenas endpoints de estado; não envia texto do usuário.

| Parte | Localização atual |
| --- | --- |
| Projeto, dashboard e extensão | pasta onde o repositório foi baixado (`docs/`, `extension/`) |
| Aplicativo Mac | `~/Applications/artt Corretor.app` |
| Motor artt, configuração de IA e logs | `~/Library/Application Support/artt/engine/` (`ai.properties`, `stdout.log`, `stderr.log`) |
| Runtime Ollama e `llama-server` | `~/Library/Application Support/artt/ollama/` ou a pasta definida em `ARTT_AI_DIR` |
| Modelos Qwen | `~/Library/Application Support/artt/ollama-models/` ou a pasta definida em `ARTT_AI_DIR` (`manifests/` e `blobs/`) |
| Inicialização automática | `~/Library/LaunchAgents/com.artt.languagetool.plist` e `~/Library/LaunchAgents/com.artt.ollama.plist` |

Se a IA foi instalada em um volume externo, ele deve estar montado para Ollama e Qwen. A correção ortográfica por regras usa o motor e o LanguageTool, sem exigir que o Qwen esteja carregado. O [dashboard](dashboard.html#saude) apresenta este registro datado; por ser aberto como `file://`, ele não consulta os serviços locais diretamente sob a política de origem do motor.

## O que o corretor faz

O artt reúne um aplicativo nativo para macOS, uma extensão para Chrome/Edge e um motor local de revisão de português do Brasil ou de Portugal. O usuário escolhe quais sugestões aplicar. O revisor manual permite trabalhar com texto copiado de outros aplicativos.

A extensão oferece sugestões em campos elegíveis do navegador. O app pode capturar uma seleção via Acessibilidade e apresentar sugestões em uma janela própria. O acompanhamento opcional de campos simples aparece em um painel separado.

Não há cobertura universal de edição inline: aplicativos com canvas, texto rico ou Acessibilidade limitada podem exigir copiar e colar. Esta entrega não instala suplemento do Microsoft Word e não substitui o Editor nativo do Word.

## Arquitetura

```text
Extensão Chrome / Edge ─┐
                       ├─ Motor artt local ── LanguageTool ── sugestões
Aplicativo macOS ───────┘                  └─ IA opcional (local ou API) ── reescrita
```

Os clientes preservam o contrato `/v2/check` e offsets em UTF-16. O motor próprio coordena o provedor linguístico; LanguageTool permanece responsável pela base ortográfica e gramatical. A evolução própria ocorre na coordenação, integração com clientes, cache e adaptador de IA.

O cache do coordenador preserva o texto completo: dividir frases arbitrariamente poderia alterar regras dependentes de contexto. Revisão idêntica pode ser reaproveitada; alteração no texto gera uma nova análise, que desde 04/12/2026 reaproveita as frases já analisadas pelo LanguageTool (`cacheSize=8000`) e por isso leva centésimos de segundo.

O coordenador artt atende em `127.0.0.1:8081` e usa o LanguageTool em uma porta de loopback sorteada a cada início (até 04/12/2026, a 8082 fixa). O instalador compila o Java sem Maven ou Gradle; usa Gson já presente no pacote LanguageTool verificado. O processo artt inicia o processo LanguageTool, e o LaunchAgent administra o início na sessão do usuário.

O cache possui limite de 128 entradas e 4 MiB para chaves/respostas contabilizadas, com validade de 60 segundos. A chave preserva os bytes completos da requisição; pedidos idênticos simultâneos compartilham a análise. Não há arquivo de cache persistente.

Em um smoke test do coordenador da entrega, uma revisão sem entrada no cache levou **1.279,5 ms** e a repetição idêntica levou **1,1 ms**. São duas observações do mesmo texto, não uma média ou estimativa geral. O resultado não mede IA, digitação completa, textos diferentes nem distribuição p50/p95.

## Instalação e ativação

1. Abra `Instalar-artt.command` na raiz do projeto.
2. Verifique os requisitos indicados pelo instalador: macOS 13+, JDK 17+ com `javac` e `jar` e ferramentas de linha de comando da Apple para compilar o app.
3. Abra `~/Applications/artt Corretor.app`.
4. Cole um texto curto e clique em **Revisar texto**.
5. Para capturar seleções de outros apps, habilite artt Corretor em **Ajustes do Sistema → Privacidade e Segurança → Acessibilidade**.
6. Para usar o navegador, siga o carregamento da extensão abaixo.

O motor tem serviço próprio de inicialização. A extensão precisa do motor ativo, mas não da janela do app. O atalho global e o acompanhamento dependem do app aberto.

Para controlar o motor, use `engine/Iniciar-Motor.command`, `engine/Parar-Motor.command` e `engine/Desinstalar-Motor.command`. Parar encerra o serviço no momento; o serviço volta no próximo login. A remoção do motor é independente do app.

## Navegador

1. Abra `chrome://extensions` ou `edge://extensions`.
2. Ative **Modo do desenvolvedor**.
3. Clique em **Carregar sem compactação** e selecione a pasta `extension`.
4. Recarregue as abas já abertas.
5. Escreva em um campo elegível e aguarde uma pausa de aproximadamente 700 ms.
6. Clique no indicador artt ou no sublinhado, examine a alternativa e aplique.

Inputs e textareas permitem aplicação direta. Em `contenteditable` simples, a extensão substitui o trecho selecionado sem sobrescrever todo o HTML. O compositor ProseMirror do ChatGPT web também aceita clique direto na sugestão: o artt confere o texto integral e o intervalo UTF-16, seleciona apenas o trecho e usa a edição nativa do navegador, mantendo o estado do editor e o desfazer. Se o texto mudou após a revisão, a ação é recusada. Outros editores com modelo próprio — Quill, Slate, Lexical, CKEditor — ou trechos que cruzam uma quebra estrutural continuam com cópia manual.

Páginas internas, Chrome Web Store, PDFs no navegador, campos em canvas e campos explicitamente excluídos não recebem revisão inline. Google Docs em canvas exige revisão manual. O popup contém um editor manual independente da revisão automática do site.

## Aplicativos do Mac

### Capturar uma seleção

1. Selecione o texto no aplicativo de origem.
2. Pressione **Control + Option + R** ou use **Revisar seleção** no menu artt.
3. Escolha as sugestões na janela do corretor.
4. Clique em **Substituir seleção original**, quando o aplicativo permitir.
5. Se a escrita por Acessibilidade não for suportada, use **Copiar texto revisado** e cole manualmente.

A substituição usa `AXSelectedText`. O app verifica novamente processo, campo, janela, seleção e conteúdo quando disponível antes da escrita. Não simula teclas nem sobrescreve todo o `AXValue`. Acessibilidade não oferece transação atômica de comparar e substituir: evite mudar a seleção durante a aplicação.

### Serviços do macOS

Em aplicativos compatíveis, selecione texto e use **Serviços → Revisar com artt**. Esse caminho recebe somente o texto enviado pela ação explícita e devolve o resultado por copiar e colar. A presença do serviço depende do aplicativo; pode ser necessário reabri-lo após instalar.

### Acompanhar campo ativo

O acompanhamento começa desligado. Quando ativado, consulta o campo em foco a cada 0,8 segundo e solicita revisão após estabilidade de pelo menos 1,2 segundo. Apresenta sugestões em painel próprio, sem substituir automaticamente o conteúdo.

São elegíveis campos de texto editáveis e áreas que indiquem explicitamente texto simples. Terminais, editores de código conhecidos, gerenciadores de senhas e campos protegidos são excluídos do acompanhamento. A seleção manual pode funcionar em terminais e editores de código, mas sugestões linguísticas sobre código precisam de avaliação cuidadosa.

## Word

**Word desktop não foi validado nesta entrega.** O caminho disponível é revisar trechos por seleção, Serviços ou copiar e colar.

1. Selecione um parágrafo de até 20.000 unidades UTF-16.
2. Tente o atalho do artt ou o menu Serviços.
3. Se o aplicativo não expuser a seleção, copie o texto e cole no revisor artt.
4. Revise e devolva o resultado ao documento.
5. Confira a formatação: a opção de copiar leva texto simples.

No Word para web, o comportamento depende do editor da página; texto rico ou canvas pode exigir revisão manual. Esta entrega não promete sublinhados dentro do documento Word.

## ChatGPT

**O compositor ChatGPT web recebeu suporte direcionado para aplicação direta; o app desktop ainda não foi validado.**

No Chrome ou Edge, recarregue a extensão e a aba do ChatGPT, escreva no compositor e clique na sugestão mostrada pelo artt. No ChatGPT web real, clicar na sugestão “aqui” corrigiu “auqi” diretamente no campo; ⌘Z desfez e ⌘⇧Z refez. Nenhuma mensagem foi enviada. Em Chromium isolado com ProseMirror real, também passaram substituição, atualização do estado, emoji, desfazer, recusa de resultado antigo e aplicação explícita da IA local. Outros editores complexos ainda exigem cópia. No aplicativo desktop, tente captura por Acessibilidade; copiar e colar no revisor permanece a alternativa manual.

[Ver o cartão de sugestão e o indicador artt](captura-sugestao.png). A captura foi refeita em 05/12/2026 com a identidade visual atual, em uma página de exemplo; a aplicação e o desfazer no ChatGPT foram verificados na sessão de outubro, descrita acima.

O artt não envia mensagens na conversa nem acessa seu histórico. O trecho escolhido é revisado localmente pelo corretor. Ao enviar o texto pelo próprio ChatGPT, aplicam-se o fluxo e as políticas desse serviço. A assinatura do ChatGPT não configura automaticamente um modelo no motor artt.

## Correção mínima com IA local

A ação opcional **Melhorar com IA** agora tem objetivo de correção mínima: ajustar ortografia, concordância e pontuação, preservando intenção, vocabulário correto e tom. A prévia exige aplicação explícita, com verificação de que o texto original não mudou. A correção normal durante a digitação continua usando o LanguageTool; não chama o modelo a cada tecla.

O problema observado na versão anterior foi transformar “Agora quando eu escrevo aqui será que ele corrige” em uma afirmação. A frase deve continuar sendo uma pergunta: **“Agora, quando eu escrevo aqui, será que ele corrige?”**. O novo motor protege expressões interrogativas e recusa uma alternativa que remova essa dúvida.

### Modelo instalado

O modelo ativo passa a ser **`qwen3:4b`**, quantizado em **Q4_K_M**, instalado no Ollama local. A verificação de `/api/tags` confirmou **2.497.293.931 bytes** (aproximadamente 2,50 GB em disco), digest `359d7dd4bcdab3d86b87d73ac27966f4dbb9f5efdfcc75d34a8764a09474fae7`. A [ficha oficial Ollama](https://ollama.com/library/qwen3:4b) informa 4,02 bilhões de parâmetros. O Qwen2.5 1.5B anterior foi preservado no disco, mas não é o modelo configurado para esta revisão.

Uma amostra de `/api/ps` com contexto de 4.096 tokens informou **3.175.339.786 bytes** para o modelo carregado (aproximadamente 3,18 GB). Essa métrica do Ollama não é o consumo total do computador: sistema, navegador, Java e app também usam memória.

A configuração fica em `~/Library/Application Support/artt/engine/ai.properties`. O serviço mantém `OLLAMA_NO_CLOUD=true`. Na máquina de validação, o Ollama e os modelos foram instalados em um volume externo com `ARTT_AI_DIR`, e a cópia antiga no disco interno foi removida após comparação de SHA-256. Depois da remoção, `/v1/health` informou `ok` com `qwen3:4b`; `/v1/rewrite` corrigiu a pergunta de teste e `/v2/check` sugeriu “Eu vou” para “Eu vai”. Para reproduzir, use `engine/Instalar-IA.command` em um Mac com Ollama instalado. Quando o destino é um volume externo, o instalador não baixa modelos em outro disco se o volume estiver ausente; ele também detecta conflito na porta 11434.

A migração comparou o conteúdo da pasta de modelos de 3,2 GB com `rsync -acni` sem diferenças; os SHA-256 do executável de origem e da cópia são idênticos, e a assinatura da cópia passou. O LaunchAgent ativo apontou aos dois caminhos configurados, `/api/tags` encontrou `qwen3:4b` e `qwen2.5:1.5b`, e uma geração real do Qwen3 4B retornou HTTP 200 em 3,12 s com carregamento inicial. A frase de teste dessa geração foi curta e não mede qualidade linguística. O Ollama é carregado quando a IA é usada; a correção durante a digitação continua independente do modelo.

### Como a alternativa é validada

1. LanguageTool revisa o texto original e fornece as alternativas linguísticas disponíveis.
2. Qwen3 recebe o texto como dado e um pedido de correção mínima. O raciocínio longo fica desativado com `think:false`; a saída é JSON e tem limite de geração. O [controle é documentado pelo Ollama](https://docs.ollama.com/capabilities/thinking).
3. O motor compara fonte e alternativa: limita o tamanho e a quantidade de mudanças, protege negações, perguntas, números e nomes identificáveis e exige apoio linguístico para substituições de palavras.
4. LanguageTool revisa a alternativa. O motor compara regra, trecho e quantidade de ocorrências para recusar erros novos; só contar o total permitiria trocar um erro por outro.
5. O cliente mostra a prévia. Uma proposta recusada retorna `422 / UNSAFE_REWRITE` e preserva o campo original; a interface informa que não conseguiu oferecer uma correção segura.

Há uma geração por vez; um pedido novo cancela o anterior, que recebe `409 SUPERSEDED` (até 04/12/2026, o segundo pedido recebia `429`). O modelo é mantido carregado por cinco minutos para reduzir o custo de recarregamento. O limite de entrada permanece em 4.000 unidades UTF-16. A geração tem prazo de 45 segundos com o modelo local e 25 com a IA por API (eram 17), além das verificações locais; a extensão espera até 28 segundos e o aplicativo, até 70. Texto longo ou modelo frio pode exceder o prazo e não produzir sugestão. Ortografia normal continua disponível se a IA falhar.

Na verificação real no Chrome após a atualização, o cartão artt apresentou a prévia “Agora, quando eu escrevo aqui, será que ele corrige?” para a frase original do print. [Ver a prévia com Qwen3](captura-ia-local.png), em captura refeita em 05/12/2026 com a identidade visual atual, em uma página de exemplo e com o mesmo modelo local. Essa verificação cobre a geração da prévia; o suporte anterior de aplicação direta e desfazer está descrito na seção ChatGPT.

### Qualidade e limites

As proteções são conservadoras e heurísticas. Elas reduzem o risco de reescrever uma ideia, mas não demonstram equivalência semântica universal. Nomes, ambiguidades e pontuação ainda exigem atenção; uma correção válida pode ser recusada quando o motor não encontra apoio nas regras. Texto correto deve permanecer igual. Uma recusa não é contada como uma correção bem-sucedida.

O corpus de validação usa frases desta conversa e variações com pergunta, negação, concordância, nomes de produtos, números e emoji. São testes dirigidos de regressão; exemplos usados no ajuste do prompt não constituem avaliação cega. Latência de IA é medida separadamente da revisão normal e do cache. Não se generaliza a amostra para todo texto ou outro computador.

### Resultados reais de 11/10/2026

Esta bateria de qualidade e seus tempos pertencem à etapa anterior de validação da IA; são separados do registro de saúde das 19h10 acima.

No corpus de **14 frases**, **12 propostas foram aceitas**: seis frases corrigidas e seis mantidas como estavam. **Duas propostas foram recusadas** pelo motor, sem alterar o texto original. Nos 12 resultados aceitos, a revisão dirigida não identificou mudança de sentido. Isso não é uma garantia para outros textos.

A recusa da frase correta “A ideia é construir um motor mais moderno, mais simples, mais dinâmico, mais inteligente.” é um falso negativo conhecido: demonstra o custo da proteção conservadora. O texto com “escrevoauqi” também foi recusado; nesse caso, separar a palavra manualmente permite uma nova revisão. Essas duas recusas não contam como sucesso de correção.

Os 12 pedidos aceitos levaram **1,45 a 5,21 segundos**, com mediana de **2,33 segundos** nessa amostra. O modelo já estava carregado durante o corpus. Uma medição separada com modelo inicialmente descarregado levou **3,25 s**; é uma observação isolada, não uma estimativa geral de partida fria. A mediana considerando as 14 requisições, inclusive as recusadas, foi **2,10 s**. A frase do print com pergunta levou **2,87 s**, a variante com “auqi sera” **5,21 s** e “Eu vai para a escola amanha.” **2,49 s**. Uma revisão normal durante a geração da IA respondeu em **845 ms**; é uma amostra de coexistência, não uma promessa de latência estável nem uma comparação antes/depois.

Abaixo estão todas as entradas, saídas e recusas daquela execução. O [arquivo de resultados](../engine/validation-results.json) guarda sempre a execução mais recente de `tests/benchmark-ai.py` (hoje, a de 05/12/2026: 13 aceitas e 1 recusada). A métrica inclui a chamada ao motor e suas verificações; não inclui o tempo de o usuário ler e aplicar a prévia.

| Texto original | Resultado observado | Tempo |
| --- | --- | --- |
| Agora quando eu escrevo aqui será que ele corrige | Agora, quando eu escrevo aqui, será que ele corrige? | 2.87 s |
| agora quando eu escrevo auqi sera que ele corrige | Agora, quando eu escrevo aqui, será que ele corrige? | 5.21 s |
| agora quando eu escrevoauqi sera que ele corrige | Recusada; texto original preservado (422). | 1.93 s |
| Eu vai para a escola amanha. | Eu vou para a escola amanhã. | 2.49 s |
| Quero que ele aplique a correção diretamente no campo do ChatGPT quando eu clicar na sugestão, como o LanguageTool, sem precisar copiar e colar. | Quero que ele aplique a correção diretamente no campo do ChatGPT quando eu clicar na sugestão, como o LanguageTool, sem precisar copiar e colar. | 2.26 s |
| Ele alterou o sentido do texto e ainda escreveu errado. | Ele alterou o sentido do texto e ainda escreveu errado. | 1.69 s |
| Eu não quero que ele mude o sentido do texto. | Eu não quero que ele mude o sentido do texto. | 1.59 s |
| Instale o Qwen3 4B no Mac de 16 GB. | Instale o Qwen3 4B no Mac de 16 GB. | 1.57 s |
| A ideia é construir um motor mais moderno, mais simples, mais dinâmico, mais inteligente. | Recusada; texto original preservado (422). | 1.86 s |
| Agora será que funciona? Depois testamos. | Agora, será que funciona? Depois testamos. | 2.44 s |
| Gosto de café ☕ e de música 🎵. | Gosto de café ☕ e de música 🎵. | 1.45 s |
| quando eu digito aqui sera que voce corrige | Quando eu digito aqui, será que você corrige? | 2.40 s |
| Se eu escrever aqui, você corrige os erros? | Se eu escrever aqui, você corrige os erros? | 1.58 s |
| Nao quero cancelar a reuniao de amanha. | Não quero cancelar a reunião de amanhã. | 2.53 s |


## Dados e privacidade

- App e extensão não salvam o conteúdo revisado em arquivos. Preferências e palavras do dicionário ficam no armazenamento local correspondente.
- Os dicionários do app e da extensão são separados; não há sincronização automática.
- O app não lê o clipboard geral automaticamente. Copiar texto revisado escreve no clipboard após clique; Serviços recebe o pasteboard da ação solicitada.
- A extensão analisa campos elegíveis, sem ler páginas inteiras. Campos identificados como senha, documentos, dados financeiros ou excluídos pelo site são ignorados.
- A identificação de campos sensíveis depende dos metadados fornecidos por sites e aplicativos. Não é garantia universal.
- A revisão aceita até 20.000 unidades UTF-16. A captura via Acessibilidade pode ler o valor completo para revalidar a seleção e recusa campos acima de 200.000 unidades UTF-16.
- Cache temporário deve permanecer em memória; logs não devem conter o texto revisado.
- Desde 04/12/2026: com a IA por API configurada, o texto de **Melhorar com IA** segue do motor para o serviço escolhido, somente após clique e confirmação do endereço. A chave fica no Keychain do macOS. Sem essa configuração, nada sai do computador.

## Validação desta entrega

Resultados observados pelos agentes desta entrega. Nesta atualização foram repetidos os 17 testes unitários da extensão e a suíte Java das proteções da IA, além do corpus Qwen3 real. Os 13 cenários de navegador e a verificação do ChatGPT abaixo registram a etapa anterior de aplicação direta. Testes com respostas controladas validam a integração, mas não medem qualidade ou velocidade de um modelo real.

| Área | Estado | Limite |
| --- | --- | --- |
| Motor próprio | Instalação real, health e revisão em português passaram | Ajustes de Host/Origin, limite de corpo HTTP, deadline, supervisão do filho e recusa de modelos remotos revisados |
| Extensão / testes unitários | 17 de 17 testes passaram | Validação de lógica e contratos |
| Extensão / Chromium | 13 cenários passaram; ortografia e gramática com motor real | IA foi simulada no service worker; não corresponde a teste de modelo real |
| IA / interface | Prévia e aplicação no popup, aplicação explícita em textarea, recusa de snapshot alterado, editor complexo somente copiar e erro 503 preservando texto | Respostas controladas nos testes de navegador |
| IA / modelo real | Qwen3 4B: 12 propostas aceitas e 2 recusadas entre 14 frases; 6 correções e 6 textos mantidos | Teste dirigido; latência de 1,45–5,21 s com modelo carregado; duas recusas não são sucesso |
| IA / proteções determinísticas | Suíte Java passou; recusa negação perdida, mudanças de nomes/números, palavras não apoiadas pelas regras e erros novos | Casos dirigidos; heurísticas não são garantia de equivalência semântica |
| Host / Origin | Pedido com domínio estranho retornou 403; pedido local legítimo retornou 200 | Verificação real dos endpoints locais |
| Paridade / UTF-16 | Três pedidos comparados entre artt e LT: `matches` idênticos em pt-BR e pt-PT, incluindo emoji | Amostra dirigida, não corpus linguístico completo |
| App Swift | Typecheck, compilação otimizada arm64, instalação e abertura passaram; assinatura ad hoc verificada | Um warning de depreciação em Acessibilidade; não substitui teste em cada app de destino |
| Cache / smoke test | 1.279,5 ms sem cache; 1,1 ms na repetição | Uma amostra pareada, sem generalização de desempenho |
| Word desktop | Não testado | Acessibilidade depende do aplicativo |
| ChatGPT web | Site real: “auqi” → “aqui” ao clicar, ⌘Z e ⌘⇧Z confirmados, sem envio de mensagem. Chromium com ProseMirror real: estado, UTF-16, recusa de texto alterado e IA aplicada | Verificação real feita no compositor web atual; a estrutura do site pode mudar |
| ChatGPT desktop | Não testado especificamente | Tipo de editor e Acessibilidade variam |

A supervisão do processo filho, os deadlines de leitura e a recusa de metadados de modelo remoto foram revisados no código. Queda real do processo e upstream que trava o corpo HTTP não foram simulados nesta revisão. Não se afirma cobertura desses cenários por testes dinâmicos.

O dashboard foi renderizado no Chromium em 1.440 px e 390 px, com abas por clique/teclado e temas claro/escuro. Não houve overflow da página, inclusive com texto base ampliado a 200%. Contraste do texto secundário: 5,80:1 no tema claro e 9,55:1 no escuro. As referências locais foram verificadas.

A nova seção de IA do dashboard também foi renderizada em 1.440 px e 390 px, nos temas claro e escuro: sem overflow horizontal nem erros de JavaScript.

Comandos de validação dos clientes: `node --test extension/tests/extension.test.js` e `python3 tests/run-browser.py`. Havia um segundo runner, `tests/run-integration.py`, que exercitava os mesmos 13 cenários; foi removido em 04/12/2026.

## Fontes e arquivos de referência

- [API Java e recomendação de uso HTTP do LanguageTool](https://dev.languagetool.org/java-api)
- [Servidor HTTP LanguageTool](https://dev.languagetool.org/http-server)
- [API de chat Ollama](https://docs.ollama.com/api/chat)
- [Modelo Qwen3 4B](https://ollama.com/library/qwen3:4b)
- [Controle de raciocínio Ollama](https://docs.ollama.com/capabilities/thinking)
- [Respostas estruturadas Ollama](https://docs.ollama.com/capabilities/structured-outputs)
- [README do app](../macos/README-macOS.md)
- [README da extensão](../extension/README.md)
- [README do motor](../engine/README.md)
