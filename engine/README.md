# Motor local artt

Este componente fornece revisão em **português brasileiro (`pt-BR`)** e português
de Portugal (`pt-PT`). O serviço Java próprio artt atende em `127.0.0.1:8081` e
encaminha `/v2/check` e `/v2/languages` ao LanguageTool 6.6, que roda no mesmo
computador em uma porta de loopback sorteada a cada início (uma página web não
tem como adivinhá-la). A extensão e o app usam a API `/v2/check`, com offsets
UTF-16.

`/v1/rewrite` oferece a melhoria opcional por IA, só chamada depois de uma ação
explícita do usuário: por um modelo Ollama neste computador ou, se configurado,
por uma API compatível com a da OpenAI usando a chave do próprio usuário. O
LanguageTool continua sendo o mecanismo da revisão automática.

## Instalação no Mac

1. Instale um **JDK 17 ou posterior** (inclui `java`, `javac` e `jar`), caso ainda
   não esteja disponível. A opção Eclipse Temurin é gratuita: https://adoptium.net/temurin/releases/?version=17.
   Escolha macOS e a arquitetura do Mac: aarch64 para Apple Silicon ou x64 para Intel.
2. Abra `Instalar-Motor.command`. O pacote original de aproximadamente 252 MB
   será baixado por HTTPS; seu SHA-256 é conferido antes de extraí-lo.
3. Aguarde a confirmação de que o motor está pronto. O serviço passa a iniciar
   ao entrar na sua conta do Mac. Não use `sudo`.

`install.sh` pode ser chamado pelo instalador principal do artt. Seu status de
saída é zero somente quando `/v2/languages` responde com `pt-BR` e uma chamada
de revisão em português confirma o formato `matches` da API.

Os arquivos ficam em `~/Library/Application Support/artt/engine`. O LaunchAgent
é `~/Library/LaunchAgents/com.artt.languagetool.plist`. Os logs locais ficam em
`stdout.log` e `stderr.log` na pasta do motor. O instalador não usa Python,
Homebrew nem permissões de administrador. Um `JAVA_HOME` fornecido pelo usuário
pode selecionar uma instalação de Java compatível.

## Uso e controle

- `Iniciar-Motor.command`: inicia o motor (e o serviço da IA local, se instalado)
  ou confirma que já está pronto.
- `Parar-Motor.command`: encerra o motor e o serviço da IA local agora; voltam no
  próximo login.
- `Desinstalar-Motor.command`: remove o motor, seus serviços de início automático,
  a configuração da IA e a chave de API guardada no Keychain. Preserva o Java, o
  aplicativo artt, a cópia do Ollama e os modelos.
- Se outra aplicação usar a porta 8081, o instalador informa o conflito e não
  encerra o processo dessa aplicação.

O processo Java do motor usa até 128 MB de heap; o LanguageTool interno usa até
768 MB, além da memória da própria JVM (na prática, até cerca de 1 GB no total).
Ambos atendem somente no loopback: o modo público `--public` não é usado, não há
CORS com origem `*`, e pedidos com `Host` ou `Origin` de fora são recusados com
403. Os clientes se comunicam pelo processo de fundo da extensão ou pelo app
nativo. Revisões são limitadas a 20.000 caracteres UTF-16 por chamada e a 20
segundos de processamento.

Enquanto o LanguageTool carrega (alguns segundos depois do login), a porta já
responde: `/v1/health` devolve 503 `{"status":"starting"}` e as outras rotas
503 `{"error":"ENGINE_STARTING"}`, para os clientes mostrarem “iniciando” em vez
de “parado”.

**Memória de frases.** Os clientes enviam o texto inteiro a cada revisão, e o
LanguageTool guarda na memória o resultado das frases que já analisou
(`cacheSize=8000` em `server.properties`; cada frase sai após 5 minutos sem uso).
Por isso rever um texto depois de editar uma frase leva centésimos de segundo, e
o resultado é sempre o mesmo de uma revisão completa. O motor ainda guarda por
60 segundos a resposta de textos idênticos e junta chamadas iguais em andamento.
Nada disso vai para o disco, e o motor não registra o conteúdo das revisões.

## IA opcional

A configuração fica em `~/Library/Application Support/artt/engine/ai.properties`,
escrita pelos scripts abaixo e relida a cada pedido (não é preciso reiniciar):

```properties
enabled=true
# local = Ollama neste computador; api = serviço externo com a sua chave
provider=local
model=qwen3:4b
# usados só com provider=api (a chave NUNCA fica neste arquivo):
# api.base_url=https://api.openai.com/v1
# api.model=nome-do-modelo
```

### IA local (`Instalar-IA.command`)

Exige o [Ollama](https://ollama.com/download/mac) instalado. O script copia o
programa (com o executor de modelos que o acompanha) para
`~/Library/Application Support/artt/ollama/`, sempre no disco interno, e guarda os
modelos em `~/Library/Application Support/artt/ollama-models`. Para usar outro
disco para os modelos, defina `ARTT_AI_DIR` antes de instalar, por exemplo
`ARTT_AI_DIR="/Volumes/MeuDisco/artt" bash engine/install-ai.sh`. Reinstalações
mantêm os locais já configurados; o acervo em `~/.ollama/models` fica intacto.

- Com os modelos em um **volume externo**, ele precisa estar montado na
  instalação e no uso, e o macOS pergunta uma vez se “ollama” pode acessar
  arquivos em volumes removíveis; o instalador avisa e espera a resposta. Sem o
  volume ou sem a permissão a IA local fica indisponível — nenhum modelo é
  baixado em outro disco.
- O script usa o `qwen3:4b` já presente e só baixa (cerca de 2,5 GB) se faltar.
- Antes de concluir, pede uma resposta de uma palavra ao modelo. Se o serviço
  novo não responder, a instalação anterior da IA é restaurada.
- O serviço inicia com `OLLAMA_NO_CLOUD=true` e atende só em `127.0.0.1:11434`.
  Se outro serviço ocupar essa porta, o script avisa e não o encerra.
- Modelos “cloud” do Ollama são recusados pelo motor: o provedor local nunca sai
  do computador.

### IA por API (`Configurar-IA-API.command`)

Pergunta o endereço do serviço (padrão `https://api.openai.com/v1`), a chave e o
nome do modelo; pode testar a chave listando os modelos e enviar uma frase de
exemplo. O mesmo menu troca ou apaga a chave, volta para a IA local e desativa a
IA.

- **Chave.** Vai para o Keychain do macOS (serviço `artt-corretor-api-key`, conta
  = endereço do serviço). É entregue ao Keychain pela entrada padrão, sem passar
  por argumento de comando, histórico do shell ou arquivo. O motor a lê a cada
  pedido, envia somente ao serviço a que pertence e nunca a registra. Uma chave
  salva para um serviço não é enviada a outro.
- **Destino.** Vem apenas de `ai.properties`, nunca de um pedido. Precisa ser
  `https://` com nome de domínio (sem IPs), ou `http://127.0.0.1:porta` para um
  servidor neste mesmo Mac. Redirecionamentos são recusados.
- **Consentimento.** Cada pedido precisa dizer `"remote": true` e repetir em
  `"remoteHost"` o endereço que o usuário viu e aceitou. Sem isso o motor responde
  428 `REMOTE_CONSENT_REQUIRED` com o endereço configurado, e nada é enviado.
- **Limites.** 60 envios a cada 10 minutos e 500 por dia (`AI_LIMIT`), 25 segundos
  de espera por resposta.

### Contrato de `/v1/rewrite`

Entrada: JSON `{"text", "language"}` e, no modo API, `"remote": true` e
`"remoteHost"`. Até 4.000 caracteres UTF-16; um pedido por vez (um pedido novo
cancela o anterior, que recebe 409 `SUPERSEDED`). A IA local tem 45 segundos.

Saída 200: `{"remote": false|true, "text": "..."}`, com `"unchanged": true` quando
não há o que melhorar. O motor pede edições mínimas e confere a sugestão: sentido,
números, nomes, negações, perguntas e símbolos preservados, e nenhum erro novo do
LanguageTool. Se não consegue validar, devolve 422 `UNSAFE_REWRITE` e o texto
original fica intacto. Algumas correções válidas podem ser recusadas; nenhum
verificador automático garante preservar todo sentido, e a resposta aceita ainda
aparece como prévia antes de qualquer aplicação.

| Código (`error`) | Significado |
|---|---|
| `AI_UNAVAILABLE` | IA desativada, Ollama parado, modelo ausente ou resposta inesperada do serviço. |
| `AI_KEY_MISSING`, `AI_KEY_REJECTED` | Não há chave no Keychain; o serviço recusou a chave. |
| `AI_REQUEST_REJECTED` | O serviço recusou o pedido (modelo inexistente, por exemplo). |
| `AI_PROVIDER_LIMIT`, `AI_LIMIT` | Limite ou crédito da conta no serviço; limite de segurança do artt. |
| `AI_NETWORK`, `TIMEOUT` | Sem conexão com o serviço; a IA demorou demais. |
| `ENGINE_STARTING`, `ENGINE_UNAVAILABLE` | O LanguageTool ainda está iniciando; não respondeu para conferir a sugestão. |
| `INVALID_REQUEST`, `INVALID_TEXT`, `INVALID_LANGUAGE` | Pedido malformado (400). |

`/v1/health` informa `aiConfigured`, `aiProvider` (`local` ou `api`), `aiRemote`,
`aiModel` e, no modo API, `aiHost` e `aiKeyMissing` — é assim que a extensão e o
app sabem para onde um texto iria antes de enviar qualquer coisa. O resultado da
IA não é guardado em cache nem em registros.

O download do LanguageTool é necessário apenas na instalação. Depois disso, as
revisões funcionam sem conexão externa. Não estão incluídas regras Premium nem os
modelos opcionais de n-gramas/fastText. O idioma é explícito, então não dependemos
da identificação automática por fastText.

Para medir os tempos no seu computador: `python3 tests/benchmark-latency.py`.

## Fontes oficiais verificadas em 11/10/2026

- Downloads e disponibilidade de `LanguageTool-6.6.zip`:
  https://languagetool.org/download/
- Requisito de Java 17 desde a versão 6.6:
  https://dev.languagetool.org/java-api
- Início do servidor HTTP e remoção opcional de CORS:
  https://dev.languagetool.org/http-server
- Última versão com ZIP numerado e migração para snapshots:
  https://dev.languagetool.org/roadmap
- Código-fonte e licença LGPL 2.1 ou posterior:
  https://github.com/languagetool-org/languagetool

A versão 6.6 foi escolhida para manter um pacote fixo e verificável. As regras
do serviço comercial e as versões diárias atuais podem diferir dessa versão.
