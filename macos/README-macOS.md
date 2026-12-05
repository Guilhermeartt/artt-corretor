# artt Corretor para macOS

Aplicativo nativo AppKit/Swift, com marca artt, para revisar português do Brasil ou de Portugal usando o mesmo motor local da extensão. Esta versão é 0.1.0.

## Instalação

Use `Instalar-artt.command` na raiz do pacote para instalar app e motor juntos. O app requer macOS 13 ou superior e as ferramentas de linha de comando da Apple; se faltarem, execute `xcode-select --install` no Terminal, conclua a instalação e abra o instalador novamente.

Para instalar somente o aplicativo, abra `macos/Instalar-App.command`. O script compila na arquitetura do Mac atual, gera o ícone, assina localmente com `codesign` ad hoc e instala em `~/Applications/artt Corretor.app`. Em Apple Silicon produz arm64; em Intel produz x86_64. O código-fonte é o mesmo, mas o binário gerado não é universal.

Para uso em scripts: `bash macos/Instalar-App.command --noninteractive`. Essa opção não aguarda Enter nem abre o app. O motor precisa ser instalado separadamente por `engine/Instalar-Motor.command` ou pelo instalador principal.

O app não inicia nem baixa o motor. Ele faz requisições exclusivamente ao motor em `http://127.0.0.1:8081`: `/v2/check` para revisão, `/v1/rewrite` para a melhoria opcional com IA e `/v1/health` para o estado. O instalador do motor administra seu LaunchAgent. A revisão funciona mesmo quando a IA não está disponível.

## Uso

1. Abra artt Corretor. O nome **artt** fica na barra de menus.
2. No revisor, digite ou cole um texto e clique em **Revisar texto**. As sugestões aparecem ao lado; problemas de ortografia são sublinhados em vermelho e outros em laranja dentro do revisor.
3. Escolha cada alternativa desejada. Essas escolhas alteram somente o texto do revisor, e os outros avisos continuam na tela enquanto o motor confere o texto de novo em segundo plano. **Ignorar** esconde um aviso até você carregar outro texto.
4. Use **Copiar texto revisado** para levar o resultado a qualquer aplicativo que aceite texto colado.

**Melhorar com IA** envia o texto ao motor local somente após seu clique. É preciso ter configurado a IA no motor: um modelo Ollama no Mac (`engine/Instalar-IA.command`) ou um serviço com a sua chave de API (`engine/Configurar-IA-API.command`). No modo API, o botão aparece como **Melhorar com IA ↗** e o app pergunta “Enviar este texto para (endereço)?” a cada envio; em **Cancelar**, nada sai do Mac. Uma janela mostra original e sugestão; **Aplicar no revisor** só funciona se o texto não mudou desde o pedido. A seleção no aplicativo de origem continua exigindo o clique separado em **Substituir seleção original**. A IA aceita até 4.000 unidades UTF-16; a revisão normal aceita até 20.000.

**Saúde do sistema…** fica no revisor e no menu artt. O painel consulta em paralelo o motor (`/v1/health`) e os endpoints locais leves do Ollama (`/api/tags` e `/api/ps`), com timeout curto e sem enviar o texto digitado. Com a IA por API, ele mostra o serviço de destino, o modelo e se a chave está no Keychain (a chave nunca é exibida), no lugar das linhas do Ollama. Ele mostra a hora da verificação, disponibilidade do LanguageTool, modelo configurado, modelo baixado e se está carregado na memória. Um modelo baixado que aparece “Em repouso” está pronto para carregar no próximo uso; isso não é falha. O painel atualiza a cada 20 segundos enquanto aberto e também oferece **Verificar agora**. Ele lê `OLLAMA_MODELS` e `ProgramArguments` no LaunchAgent artt para mostrar os caminhos ativos do modelo e do runtime, informa se o volume está montado e permite copiar ou revelar a pasta no Finder. O manifesto Qwen3 **4B** fica em `manifests/registry.ollama.ai/library/qwen3/4b` sob a pasta indicada; os pesos binários ficam em `blobs/`.

<p align="center"><img src="../docs/saude-sistema.png" width="520" alt="Janela Saúde do sistema com motor, Ollama, modelo e volume dos modelos em verde, e os caminhos do modelo de IA"></p>

Na captura, o nome do disco foi trocado por um genérico.

Para trabalhar com uma seleção em outro aplicativo, habilite artt Corretor em **Ajustes do Sistema → Privacidade e Segurança → Acessibilidade**. Selecione o trecho no aplicativo de origem e pressione **Control + Option + R**. Também pode escolher **Revisar seleção** no menu artt. A captura acontece antes de o revisor ganhar foco.

Depois de revisar, clique em **Substituir seleção original**. O app retorna ao processo de origem e verifica novamente o aplicativo, o campo, a janela, a seleção e, quando disponível, o conteúdo completo capturado. Se algo mudou, interrompe a aplicação. A substituição só usa o atributo de Acessibilidade `AXSelectedText`; não reescreve todo o `AXValue`, não simula teclas e não cola por conta própria. Se o aplicativo não aceitar esse atributo, copie e cole manualmente. Alguns apps aceitam a alteração sem oferecer uma leitura posterior confiável; nesse caso o revisor informa que é necessário conferir o resultado no destino.

Em aplicativos que oferecem Serviços do macOS, selecione texto e use **Serviços → Revisar com artt**. O serviço recebe apenas o texto que você pediu para enviar. Esse caminho não precisa de Acessibilidade e devolve o resultado por copiar e colar. A disponibilidade do menu depende do aplicativo de origem; após instalar, pode ser necessário fechar e reabrir esse aplicativo.

## Acompanhamento opcional

**Acompanhar campo ativo** começa desligado a cada abertura do app. Ao ativá-lo, o app consulta o campo em foco a cada 0,8 segundo e só pede revisão depois de o texto permanecer estável por pelo menos 1,2 segundo. Ele mostra um painel com sugestões e nunca modifica esse campo automaticamente.

São elegíveis campos `AXTextField` editáveis e áreas `AXTextArea` que declarem explicitamente não ser texto rico. Muitas áreas de edição não expõem essa informação; elas ficam fora do acompanhamento. Nesses casos, use a seleção manual ou copiar e colar. Essa verificação conservadora significa que o acompanhamento não funciona em todos os aplicativos.

Terminais e editores de código conhecidos são excluídos do acompanhamento automático. A seleção manual pelo atalho também pode funcionar nesses aplicativos, desde que o campo exponha uma seleção compatível por Acessibilidade. O motor continua sendo um corretor de português: sugestões sobre código-fonte podem não ser adequadas e exigem sua revisão.

Gerenciadores de senhas conhecidos são excluídos da captura e do acompanhamento por Acessibilidade. Campos protegidos e campos identificados como senha/código de segurança também são recusados. Isso depende dos metadados fornecidos por cada aplicativo; não é uma garantia de identificação de todos os campos sensíveis possíveis. Não ative acompanhamento em documentos que você não queira analisar localmente.

O painel **Abrir revisão** carrega uma cópia do campo simples no revisor e oferece copiar o resultado. Para substituição direta, capture uma seleção explicitamente pelo atalho. O revisor não injeta sublinhados ou botões dentro de aplicativos de terceiros; o acompanhamento aparece no painel separado.

## Dicionário e dados

**Adicionar ao dicionário** fica disponível nas sugestões de ortografia. A palavra é salva em preferências locais do app e deixa de ser sinalizada apenas pelas regras classificadas pelo motor como `misspelling`; verificações de gramática continuam ativas. O menu artt oferece visualizar e limpar esse dicionário. Não há sincronização automática com o dicionário da extensão nesta versão.

Texto revisado e capturas ficam na memória do processo. O app não grava esses textos em arquivos e não lê automaticamente o clipboard geral. Ele só escreve no clipboard quando você clica em **Copiar texto revisado**; o serviço macOS lê o pasteboard enviado por uma ação explícita em Serviços. Apenas idioma e palavras do dicionário pessoal são persistidos em `UserDefaults`. O motor local recebe o texto integral do trecho solicitado; consulte também as notas de privacidade do motor. Com a IA por API, o texto de **Melhorar com IA** segue do motor para o serviço que você configurou, somente depois da sua confirmação.

O limite é de 20.000 unidades UTF-16 por revisão. A captura pode precisar ler o valor completo do campo para validar a seleção; se esse valor ultrapassar 200.000 unidades UTF-16 ou tiver índices incompatíveis, a captura é recusada. Divida documentos grandes em trechos.

## Atualização e remoção

Feche o app pelo menu artt → Sair antes de recompilar. Uma instalação anterior reconhecida pelo identificador `com.artt.corretor` é preservada em `~/Library/Application Support/artt/backups/` antes de instalar a nova. O script não substitui um app de mesmo nome com outro identificador.

Para remover somente o app, feche-o e mova `~/Applications/artt Corretor.app` para o Lixo. O motor possui sua própria desinstalação. A permissão de Acessibilidade pode ser revogada nos Ajustes; depois de uma recompilação, o macOS pode pedir que você remova e adicione novamente o app nessa lista. A assinatura ad hoc é adequada a este build local; a versão não é notarizada nem assinada com certificado de distribuição Apple.

## Validação e limites desta entrega

O código compila com `swiftc`, e os testes em `tests/IncrementalCheckTest.swift` e `macos/tests/` cobrem o cliente do motor e os cliques nas sugestões do revisor (comandos no [CONTRIBUTING.md](../CONTRIBUTING.md)). Isso não demonstra o comportamento em aplicativos como Word. O instalador realiza a compilação real no Mac; erros de compilação são exibidos no Terminal e não produzem um app parcialmente instalado.

Verificações necessárias no primeiro Mac:

| Cenário | Resultado esperado |
| --- | --- |
| Instalar em macOS 13+ com ferramentas Apple | App compilado e assinatura local verificada; palavra artt no menu |
| Motor desligado / conexão indisponível | Mensagem clara; texto preservado; nenhuma requisição para fora do Mac |
| Motor iniciando | Aviso de que o motor está iniciando; a revisão recomeça sozinha em alguns segundos |
| IA por API configurada | Botão **Melhorar com IA ↗**; confirmação com o endereço a cada envio; **Cancelar** não envia nada |
| `Nós vai para a escola amanha.` | Motor apresenta sugestões; escolhas alteram apenas o revisor |
| Texto com acentos e emoji antes do erro | Sugestões atingem os offsets corretos em UTF-16 |
| Editar texto enquanto uma análise está em curso | Resposta antiga descartada |
| Atalho sem Acessibilidade | Instrução para ativar permissão; nenhum destino antigo fica armado |
| Atalho em seleção de campo compatível | Captura a seleção do aplicativo de origem, antes de abrir o revisor |
| Mudar texto/seleção/janela depois da captura | Substituição recusada; copiar permanece disponível |
| Destino sem `AXSelectedText` gravável | Orientação para copiar e colar; nenhum evento de tecla ou `AXValue` gravado |
| Campo protegido / gerenciador de senhas | Captura e acompanhamento recusados |
| Terminal / editor de código conhecido | Acompanhamento recusado; seleção explícita permitida se o campo expuser seleção compatível |
| Acompanhar desligado | Nenhuma leitura de campos externos pela rotina de acompanhamento |
| Acompanhar campo simples / motor reiniciado | Painel após pausa; falha do motor gera nova tentativa com espera de 10 segundos |
| Serviço em aplicativo compatível | Seleção abre no revisor; saída é manual por copiar e colar |
| Palavra personalizada | Ortografia dessa palavra ignorada; regras gramaticais continuam disponíveis |
| Janela estreita / tema claro e escuro | Editor, sugestões e rodapé legíveis, sem controles cortados |

A aplicação por Acessibilidade não é uma transação atômica: as informações são verificadas de novo imediatamente antes da escrita, mas o sistema não oferece uma operação de comparar e substituir. Por isso, evite mudar a seleção durante a aplicação. Suporte real depende da implementação de Acessibilidade de cada aplicativo.

Referências técnicas oficiais: [AXUIElementSetAttributeValue](https://developer.apple.com/documentation/applicationservices/1460434-axuielementsetattributevalue), [AXUIElementSetMessagingTimeout](https://developer.apple.com/documentation/applicationservices/1459345-axuielementsetmessagingtimeout), [ATS e rede local](https://developer.apple.com/documentation/bundleresources/information-property-list/nsapptransportsecurity/nsallowslocalnetworking) e [propriedades de Serviços](https://developer.apple.com/library/archive/documentation/Cocoa/Conceptual/SysServices/Articles/properties.html).
