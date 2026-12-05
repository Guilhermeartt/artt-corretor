# artt • Corretor de Português

Versão **0.1.0** · código aberto sob a [licença MIT](LICENSE) · [como contribuir](CONTRIBUTING.md)

Uma extensão de navegador e um aplicativo macOS que revisam português usando o motor próprio **artt**, com LanguageTool como provedor linguístico. **A revisão acontece inteira no seu computador.** O botão **Melhorar com IA** é opcional e tem dois modos: um modelo instalado no próprio Mac (nada sai da máquina) ou, se você configurar, um serviço de API com a **sua** chave — nesse caso o texto só é enviado quando você clica e confirma. A primeira instalação precisa de internet para baixar o motor.

<p align="center"><img src="docs/captura-sugestao.png" width="640" alt="Campo de texto com a palavra “sera” sublinhada, o indicador “artt · 2 sugestões” e o cartão do artt oferecendo a correção “será”"></p>

## Guia visual e relatório

Abra [docs/dashboard.html](docs/dashboard.html) no navegador para acompanhar o funcionamento, a ativação e os caminhos de uso no Mac, navegador, Word e ChatGPT. O [relatório completo](docs/relatorio.md) registra arquitetura, testes e limites. A página é local e estática; não transmite dados nem apresenta status ao vivo.

## O que vem no pacote

| Componente | Como funciona |
|---|---|
| `extension/` | Extensão Manifest V3 para Chrome e Edge: revisão de campos compatíveis, marcação dos problemas, sugestões por clique, editor de revisão e dicionário pessoal. |
| `macos/` | Aplicativo nativo de barra de menus: editor de revisão, atalho global para seleção e acompanhamento opcional de campos compatíveis. |
| `engine/` | Motor artt em `127.0.0.1:8081`, LanguageTool 6.6 interno e melhoria opcional por IA: Ollama local ou uma API compatível com a da OpenAI, com a sua chave. |
| `Instalar-artt.command` | Instala o aplicativo e o motor no Mac. A extensão é carregada manualmente no navegador. |

**O aplicativo nativo é entregue como código-fonte com instalador que compila no Mac.** Não há um binário notarizado neste pacote. Consulte `VALIDACAO.md` para distinguir os testes executados dos testes que dependem do macOS.

## Instalar no seu Mac

Requisitos: **macOS 13 ou posterior**, processador Intel ou Apple Silicon, ferramentas de linha de comando da Apple e **JDK 17 ou posterior** com `javac` e `jar`. Reserve aproximadamente 1 GB de armazenamento para o motor extraído e seus arquivos; modelos de IA opcionais ocupam espaço adicional. O download do LanguageTool tem cerca de 252 MB; seu processo permite até 768 MB de heap Java e o coordenador artt até 128 MB, além da memória das JVMs.

1. Baixe o repositório (`git clone` ou **Code → Download ZIP** no GitHub) e mantenha a pasta inteira, por exemplo em `Documentos/artt-corretor`. A extensão depende dessa pasta continuar no mesmo lugar.
2. Caso não tenha as ferramentas da Apple, execute `xcode-select --install` no Terminal e conclua a instalação. Para Java, instale um JDK compatível; [Eclipse Temurin](https://adoptium.net/temurin/releases/?version=17&os=mac) oferece JDK 17 para macOS. Escolha a arquitetura do seu Mac.
3. Abra `Instalar-artt.command`. Se o Finder não executar o arquivo, no Terminal digite `bash `, arraste o arquivo para a janela e pressione Enter. O instalador informa os requisitos ausentes; não usa `sudo`.
4. O aplicativo fica em `~/Applications/artt Corretor.app`. Autorize **artt Corretor** em Ajustes do Sistema → Privacidade e Segurança → Acessibilidade. Reabra o app se o macOS não reconhecer a nova permissão.
5. No Chrome abra `chrome://extensions` (no Edge, `edge://extensions`), ative **Modo do desenvolvedor**, clique em **Carregar sem compactação** e selecione a pasta `extension` deste pacote. Fixe o ícone artt na barra do navegador.

O motor é configurado para iniciar na sessão do usuário. O aplicativo pode ser adicionado aos itens de início do macOS pelo próprio usuário. Os scripts `engine/Iniciar-Motor.command` e `engine/Parar-Motor.command` iniciam e encerram o motor e, quando instalado, o serviço da IA local.

## Que computador é preciso e quanto demora

| Uso | Recomendado | Observações |
|---|---|---|
| Revisão por regras (sem IA) | Qualquer Mac com macOS 13+ e 8 GB de memória | O motor ocupa até cerca de 1 GB de memória e 1 GB de disco. |
| IA local (`qwen3:4b`) | Mac com Apple Silicon e **16 GB** de memória | O modelo ocupa 2,5 GB em disco e cerca de 3 GB de memória enquanto está carregado; sai da memória após 5 minutos sem uso. Com 8 GB o sistema fica apertado e, em Mac Intel, a resposta é bem mais lenta — esses dois casos não foram medidos. |
| IA por API | Qualquer Mac com internet | Não usa memória nem disco extras. Depende da sua conta no serviço escolhido e pode ter custo por uso. |

Tempos medidos em 04/12/2026 em um Mac com Apple M4, 16 GB e macOS 26.6 (`python3 tests/benchmark-latency.py` repete a medição no seu computador):

| Operação | Tempo |
|---|---|
| Revisar uma frase | 0,01 s |
| Revisar um parágrafo (600 caracteres) | 0,04 s |
| Revisar uma página (3.000 caracteres) pela primeira vez | 0,13 s |
| Revisar o limite (19.000 caracteres) pela primeira vez | 0,7 s; cerca de 4 s se quase toda frase tiver erros (texto sem acentos, por exemplo) |
| Rever o texto depois de editar uma frase | 0,01 a 0,03 s; 0,12 s no pior caso acima |
| IA local, frase curta | 0,7 s |
| IA local, parágrafo (~300 caracteres) | 3 s |
| IA local, texto de ~1.100 caracteres | 9 s |
| IA local, primeira chamada depois de uma pausa | 1 a 2 s a mais para recarregar o modelo; cerca de 8 s na primeira chamada depois de o Ollama iniciar (medido com os modelos em um disco externo) |

A extensão espera 0,5 s depois que você para de digitar antes de revisar; o aplicativo espera 0,9 s. A IA aceita até 4.000 caracteres por pedido. Na extensão, a resposta da IA precisa chegar em 28 s (limite do navegador), o que neste Mac cobre perto de 3.000 caracteres com a IA local; para trechos maiores, use o aplicativo ou divida o texto. O tempo da IA por API depende do serviço e do modelo e não foi medido com um serviço real.

## Melhorar com IA (opcional)

A revisão normal não usa IA. O botão **Melhorar com IA** pede uma versão corrigida do texto, mostra uma **prévia** e só aplica se você aceitar. Antes de mostrar, o motor confere a sugestão: se ela muda o sentido, perde números, nomes ou negações, ou cria erros novos, é descartada e o texto original fica como está.

<p align="center"><img src="docs/captura-ia-local.png" width="640" alt="Cartão do artt com a sugestão da IA local: o texto original, a versão com vírgulas e ponto de interrogação, e os botões Aplicar no campo e Descartar"></p>

**IA no seu Mac.** Instale o [Ollama](https://ollama.com/download/mac) e abra `engine/Instalar-IA.command`. O instalador copia o Ollama para a pasta do artt, baixa o modelo `qwen3:4b` (2,5 GB) se ele ainda não existir e testa uma resposta antes de concluir. Nada sai do computador. Se você guardar os modelos em um disco externo, o macOS pergunta uma vez se o Ollama pode acessar esse volume.

**IA por API, com a sua chave.** Abra `engine/Configurar-IA-API.command` e siga as perguntas: endereço do serviço (o padrão é `https://api.openai.com/v1`; qualquer serviço compatível com a API da OpenAI serve), a chave e o nome do modelo. Um modelo de texto pequeno e rápido basta para corrigir parágrafos.

- A chave é guardada no **Keychain do macOS**. Ela não é escrita em arquivo, não aparece na tela nem em registros, e só é enviada ao serviço a que pertence.
- O texto só sai do computador quando você clica em **Melhorar com IA ↗** e **confirma** o envio para o endereço mostrado. Vai o texto do campo e a instrução de correção; nada mais.
- A revisão normal continua local, com ou sem API.
- O motor limita os envios a 60 a cada 10 minutos e 500 por dia, para que nenhum erro gaste o seu crédito.
- Para trocar ou apagar a chave, voltar para a IA local ou desativar a IA, abra o mesmo `Configurar-IA-API.command`. Desinstalar o motor também apaga a chave do Keychain.
- O uso do serviço segue os termos, os [preços](https://developers.openai.com/api/docs/pricing) e a política de dados do provedor que você escolher.

<p align="center"><img src="docs/captura-ia-api.png" width="640" alt="Cartão do artt perguntando “Enviar este texto para api.openai.com?”, com os botões Enviar para api.openai.com e Cancelar"></p>

As capturas mostram a extensão em uma página de exemplo. Na última, o motor foi simulado como se estivesse configurado com o endereço padrão do configurador; nada foi enviado.

## Usar no navegador

Digite em um campo de texto compatível e aguarde a revisão. Clique na marcação ou no botão artt junto ao campo para ver as sugestões. **Cada alteração depende da sua escolha.** Ao aplicar uma sugestão, as outras continuam na tela enquanto o texto é conferido de novo em segundo plano; **Ignorar** dispensa uma sugestão naquele texto. O botão artt também avisa quando o motor está parado ou iniciando. O popup oferece um editor para colar e revisar um trecho.

No **ChatGPT web**, após recarregar a extensão e a aba, clique na alternativa mostrada pelo artt para corrigir diretamente o texto do compositor. Antes de aplicar, a extensão confere se o conteúdo ainda é o mesmo da revisão e usa a edição nativa do navegador; **⌘Z** desfaz e **⌘⇧Z** refaz. A validação real corrigiu “auqi” para “aqui” sem enviar a mensagem. O botão **Melhorar com IA** mostra uma prévia e aplica no mesmo campo apenas após seu clique, quando o texto inteiro pode ser selecionado com segurança.

O idioma padrão é **português brasileiro**; também existe a opção português de Portugal. É possível pausar um site, desativar a revisão automática e adicionar palavras ao dicionário pessoal. O dicionário da extensão e o do aplicativo são independentes nesta versão.

Campos de senha e campos identificados como sensíveis são excluídos da revisão automática. A extensão respeita `spellcheck="false"` e `data-artt-ignore`. A proteção é baseada nos metadados do campo; use a pausa por site quando não quiser revisão naquele ambiente.

## Usar no computador

Selecione um trecho de texto e pressione **Control + Option + R**. O app captura a seleção antes de mostrar sua janela, revisa o trecho e permite escolher as sugestões. Ao aplicar o texto de volta, ele verifica se o aplicativo, o campo, a seleção e o texto original continuam compatíveis. Se você editar o original durante a revisão, capture novamente o trecho.

O acompanhamento do campo ativo é **opcional e começa desligado**. Ele revisa campos compatíveis, sem aplicar alterações automaticamente. O editor do artt funciona mesmo sem permissão de Acessibilidade; nesse modo, cole o texto, revise e use **Copiar**.

O app também registra **Revisar com artt** no menu **Serviços** do macOS. Em aplicativos que oferecem esse menu, selecione o texto e invoque o serviço para abrir a revisão. A disponibilidade do serviço também depende do aplicativo; o resultado pode ser copiado do artt.

## Alcance e limites

- **A integração não cobre todos os aplicativos.** Alguns editores não disponibilizam o texto por Acessibilidade ou não permitem substituir a seleção. A alternativa é revisar no editor artt e copiar o resultado.
- No navegador, páginas internas (`chrome://`, lojas de extensões), canvas, Google Docs e editores com modelos próprios além do compositor ChatGPT validado podem não aceitar marcação ou substituição direta. A extensão evita reescrever o HTML do editor; quando possível, oferece sugestões para copiar.
- No Mac, o acompanhamento automático aceita apenas os campos que o app consegue identificar de forma conservadora. A revisão por seleção possui alcance diferente e precisa ser testada nos seus aplicativos.
- O limite por revisão é **20.000 unidades UTF-16**. Emojis podem contar como duas unidades. Revise textos maiores em trechos.
- As regras são as do **LanguageTool aberto 6.6**, fixado para uma instalação reproduzível. Não há sinônimos nem os recursos exclusivos Premium. A IA é opcional, nunca corrige sozinha e pode errar ou recusar uma correção válida. Sugestões ainda precisam de revisão humana.
- Chrome/Edge e macOS são os alvos desta entrega. Safari, Firefox, Windows e Linux não possuem instaladores de aplicativo neste pacote.

## Privacidade e componentes

A extensão solicita acesso às páginas para alcançar os campos de texto, mas envia ao motor local somente o conteúdo do campo que está sendo revisado. O app não acompanha teclas nem lê o clipboard automaticamente. Copiar resultados depende de ação do usuário. A leitura pelo serviço do macOS, se disponível, também depende de invocação explícita.

A extensão e o aplicativo falam somente com o motor em `127.0.0.1:8081`: não há servidor público, telemetria nem envio automático para a nuvem. O único caminho para fora do computador é a IA por API, que só existe se você a configurar e só envia um texto depois do seu clique e da sua confirmação, para o endereço mostrado. O instalador baixa o LanguageTool do domínio oficial e verifica seu SHA-256. Registros do motor (sem o conteúdo dos textos) e preferências ficam no perfil local do usuário. O [SECURITY.md](SECURITY.md) descreve as proteções, os limites conhecidos e como relatar uma falha.

O LanguageTool é um projeto independente distribuído sob **LGPL 2.1 ou posterior**. Seu motor é baixado separadamente, preservando os arquivos de licença da distribuição; o código-fonte correspondente está no projeto oficial. A marca artt identifica estas interfaces, sem afiliação ao LanguageTool.

Fontes técnicas:

- [Servidor HTTP local do LanguageTool](https://dev.languagetool.org/http-server)
- [Código e licença do LanguageTool](https://github.com/languagetool-org/languagetool)
- [Downloads oficiais](https://languagetool.org/download/)
- [Requisições de rede em extensões Chrome](https://developer.chrome.com/docs/extensions/develop/concepts/network-requests)
- [API de seleção de texto do macOS](https://developer.apple.com/documentation/applicationservices/kaxselectedtextattribute)

## Problemas comuns

**Motor parado:** abra `engine/Iniciar-Motor.command`. Se Java estiver ausente, instale Java 17+ e execute a instalação novamente. Logo depois de ligar o Mac o motor leva alguns segundos para carregar as regras; a extensão e o app mostram “motor iniciando” e revisam sozinhos quando ele fica pronto. No app, **Saúde do sistema** mostra o que está faltando.

**IA indisponível:** a revisão normal continua funcionando. Para a IA local, confira em **Saúde do sistema** se o Ollama está ativo e o modelo baixado; se os modelos ficam em um disco externo, ele precisa estar conectado e o Ollama precisa de permissão para acessá-lo (Ajustes do Sistema → Privacidade e Segurança → Arquivos e Pastas). Para a IA por API, a mensagem diz o que houve: chave ausente ou recusada, modelo inexistente, limite da conta ou falta de internet.

**“A IA não propôs uma correção segura”:** a sugestão foi descartada pela conferência do motor. Tente um trecho menor ou corrija pelas sugestões normais.

**Atalho não captura texto:** confira Acessibilidade, selecione um trecho e teste em um campo simples. Se o aplicativo não expuser a seleção, use o editor artt.

**Correção recusada:** o campo original mudou ou não permite substituição. Capture uma seleção atualizada ou copie o resultado manualmente.

**Nada aparece no site:** confira o botão de ativação, a pausa por site, `spellcheck`, a permissão de acesso ao site da extensão e se o editor é compatível. Recarregue a página depois de carregar ou atualizar a extensão.

## Contribuir

Relatos de problemas, sugestões e alterações de código são bem-vindos. O [CONTRIBUTING.md](CONTRIBUTING.md) explica como preparar o ambiente, rodar os testes e enviar uma mudança. Para detalhes de cada componente, leia os arquivos de cada pasta e `VALIDACAO.md`.

## Licença

O código do artt é distribuído sob a [licença MIT](LICENSE). O LanguageTool, baixado pelo instalador, o Ollama e os serviços de API, opcionais, são projetos e serviços independentes com licenças e termos próprios; consulte [engine/THIRD-PARTY.md](engine/THIRD-PARTY.md). O nome e o ícone **artt** identificam este projeto e não são cobertos pela licença do código.
