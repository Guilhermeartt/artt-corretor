# artt • Corretor de Português

Versão **0.1.0** · código aberto sob a [licença MIT](LICENSE) · [como contribuir](CONTRIBUTING.md)

Uma extensão de navegador e um aplicativo macOS que revisam português usando o motor próprio **artt**, com LanguageTool como provedor linguístico e IA local opcional. A identidade apresentada usa a palavra **artt**. Os textos revisados permanecem no computador; a primeira instalação precisa de internet para baixar o motor.

## Guia visual e relatório

Abra [docs/dashboard.html](docs/dashboard.html) no navegador para acompanhar o funcionamento, a ativação e os caminhos de uso no Mac, navegador, Word e ChatGPT. O [relatório completo](docs/relatorio.md) registra arquitetura, testes e limites. A página é local e estática; não transmite dados nem apresenta status ao vivo.

## O que vem no pacote

| Componente | Como funciona |
|---|---|
| `extension/` | Extensão Manifest V3 para Chrome e Edge: revisão de campos compatíveis, marcação dos problemas, sugestões por clique, editor de revisão e dicionário pessoal. |
| `macos/` | Aplicativo nativo de barra de menus: editor de revisão, atalho global para seleção e acompanhamento opcional de campos compatíveis. |
| `engine/` | Motor artt em `127.0.0.1:8081`, cache temporário de revisões, LanguageTool 6.6 interno e reescrita opcional via Ollama local. |
| `Instalar-artt.command` | Instala o aplicativo e o motor no Mac. A extensão é carregada manualmente no navegador. |

**O aplicativo nativo é entregue como código-fonte com instalador que compila no Mac.** Não há um binário notarizado neste pacote. Consulte `VALIDACAO.md` para distinguir os testes executados dos testes que dependem do macOS.

## Instalar no seu Mac

Requisitos: **macOS 13 ou posterior**, processador Intel ou Apple Silicon, ferramentas de linha de comando da Apple e **JDK 17 ou posterior** com `javac` e `jar`. Reserve aproximadamente 1 GB de armazenamento para o motor extraído e seus arquivos; modelos de IA opcionais ocupam espaço adicional. O download do LanguageTool tem cerca de 252 MB; seu processo permite até 768 MB de heap Java e o coordenador artt até 128 MB, além da memória das JVMs.

1. Baixe o repositório (`git clone` ou **Code → Download ZIP** no GitHub) e mantenha a pasta inteira, por exemplo em `Documentos/artt-corretor`. A extensão depende dessa pasta continuar no mesmo lugar.
2. Caso não tenha as ferramentas da Apple, execute `xcode-select --install` no Terminal e conclua a instalação. Para Java, instale um JDK compatível; [Eclipse Temurin](https://adoptium.net/temurin/releases/?version=17&os=mac) oferece JDK 17 para macOS. Escolha a arquitetura do seu Mac.
3. Abra `Instalar-artt.command`. Se o Finder não executar o arquivo, no Terminal digite `bash `, arraste o arquivo para a janela e pressione Enter. O instalador informa os requisitos ausentes; não usa `sudo`.
4. O aplicativo fica em `~/Applications/artt Corretor.app`. Autorize **artt Corretor** em Ajustes do Sistema → Privacidade e Segurança → Acessibilidade. Reabra o app se o macOS não reconhecer a nova permissão.
5. No Chrome abra `chrome://extensions` (no Edge, `edge://extensions`), ative **Modo do desenvolvedor**, clique em **Carregar sem compactação** e selecione a pasta `extension` deste pacote. Fixe o ícone artt na barra do navegador.

O motor é configurado para iniciar na sessão do usuário. O aplicativo pode ser adicionado aos itens de início do macOS pelo próprio usuário. Os scripts `engine/Iniciar-Motor.command` e `engine/Parar-Motor.command` permitem controlar o motor separadamente.

## Usar no navegador

Digite em um campo de texto compatível e aguarde a revisão. Clique na marcação ou no botão artt junto ao campo para ver as sugestões. **Cada alteração depende da sua escolha.** O popup também oferece um editor para colar e revisar um trecho.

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
- As regras são as do **LanguageTool aberto 6.6**, fixado para uma instalação reproduzível. Esta versão não inclui IA em nuvem, sinônimos nem recursos exclusivos Premium. Sugestões ainda precisam de revisão humana.
- Chrome/Edge e macOS são os alvos desta entrega. Safari, Firefox, Windows e Linux não possuem instaladores de aplicativo neste pacote.

## Privacidade e componentes

A extensão solicita acesso às páginas para alcançar os campos de texto, mas envia ao motor local somente o conteúdo do campo que está sendo revisado. O app não acompanha teclas nem lê o clipboard automaticamente. Copiar resultados depende de ação do usuário. A leitura pelo serviço do macOS, se disponível, também depende de invocação explícita.

O endpoint é fixo em loopback, sem servidor público, sem telemetria no código artt e sem encaminhamento automático para nuvem. O instalador baixa o LanguageTool do domínio oficial e verifica seu SHA-256. Logs do motor e preferências ficam no perfil local do usuário.

O LanguageTool é um projeto independente distribuído sob **LGPL 2.1 ou posterior**. Seu motor é baixado separadamente, preservando os arquivos de licença da distribuição; o código-fonte correspondente está no projeto oficial. A marca artt identifica estas interfaces, sem afiliação ao LanguageTool.

Fontes técnicas:

- [Servidor HTTP local do LanguageTool](https://dev.languagetool.org/http-server)
- [Código e licença do LanguageTool](https://github.com/languagetool-org/languagetool)
- [Downloads oficiais](https://languagetool.org/download/)
- [Requisições de rede em extensões Chrome](https://developer.chrome.com/docs/extensions/develop/concepts/network-requests)
- [API de seleção de texto do macOS](https://developer.apple.com/documentation/applicationservices/kaxselectedtextattribute)

## Problemas comuns

**Motor indisponível:** inicie o motor com o script da pasta `engine`. Se Java estiver ausente, instale Java 17+ e execute a instalação novamente. A primeira inicialização pode levar mais tempo para carregar as regras.

**Atalho não captura texto:** confira Acessibilidade, selecione um trecho e teste em um campo simples. Se o aplicativo não expuser a seleção, use o editor artt.

**Correção recusada:** o campo original mudou ou não permite substituição. Capture uma seleção atualizada ou copie o resultado manualmente.

**Nada aparece no site:** confira o botão de ativação, a pausa por site, `spellcheck`, a permissão de acesso ao site da extensão e se o editor é compatível. Recarregue a página depois de carregar ou atualizar a extensão.

## Contribuir

Relatos de problemas, sugestões e alterações de código são bem-vindos. O [CONTRIBUTING.md](CONTRIBUTING.md) explica como preparar o ambiente, rodar os testes e enviar uma mudança. Para detalhes de cada componente, leia os arquivos de cada pasta e `VALIDACAO.md`.

## Licença

O código do artt é distribuído sob a [licença MIT](LICENSE). O LanguageTool, baixado pelo instalador, e o Ollama, opcional, são projetos independentes com licenças próprias; consulte [engine/THIRD-PARTY.md](engine/THIRD-PARTY.md). O nome e o ícone **artt** identificam este projeto e não são cobertos pela licença do código.
