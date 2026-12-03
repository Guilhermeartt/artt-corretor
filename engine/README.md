# Motor local artt

Este componente fornece revisão em **português brasileiro (`pt-BR`)** e português
de Portugal (`pt-PT`). O serviço Java próprio artt atende em `127.0.0.1:8081`,
encaminha `/v2/check` e `/v2/languages` ao LanguageTool 6.6 local em
`127.0.0.1:8082` e mantém um cache exato de resultados. A extensão e o app
continuam usando a API `/v2/check`, com os mesmos offsets UTF-16 e regras.

`/v1/rewrite` oferece reescrita opcional por um modelo Ollama também local.
Essa função só é chamada após uma ação explícita do usuário; o LanguageTool
continua sendo o mecanismo de revisão automática.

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

- `Iniciar-Motor.command`: inicia o motor ou confirma que ele já está pronto.
- `Parar-Motor.command`: encerra o serviço agora; ele volta no próximo login.
- `Desinstalar-Motor.command`: remove apenas o motor e seu LaunchAgent. Preserva
  o Java, o aplicativo artt e outros arquivos da marca.
- Se outra aplicação usar a porta 8081, o instalador informa o conflito e não
  encerra o processo dessa aplicação.

O processo Java do proxy usa até 128 MB de heap; o LanguageTool interno usa até
768 MB, além da memória da própria JVM. Ambos atendem somente no loopback:
o modo público `--public` não é usado,
e `-Djava.net.preferIPv4Stack=true` seleciona IPv4. Não há CORS com origem `*`.
Os clientes se comunicam pelo processo de fundo da extensão ou pelo app nativo.
Revisões são limitadas a 20.000 caracteres UTF-16 por chamada e a 20 segundos
de processamento no LanguageTool. O cache do proxy guarda até 128 respostas
completas, totalizando até 4 MiB, por 60 segundos; chamadas idênticas em
andamento compartilham o mesmo resultado. Textos diferentes continuam passando
pelas regras completas. O cache de textos interno do LanguageTool está
desativado. O motor não registra o conteúdo das revisões.

## IA local opcional

Para ativar reescrita, instale e inicie [Ollama](https://docs.ollama.com/), baixe
um modelo e edite `~/Library/Application Support/artt/engine/ai.properties`.
No Mac, `Instalar-IA.command` copia o executável instalado do Ollama para
`~/Library/Application Support/artt/ollama/` e guarda os modelos em
`~/Library/Application Support/artt/ollama-models`. Para usar outro disco,
defina `ARTT_AI_DIR` antes de instalar, por exemplo
`ARTT_AI_DIR="/Volumes/MeuDisco/artt" bash engine/install-ai.sh`; se o caminho
estiver em um volume externo, ele precisa estar montado. Reinstalações mantêm
os locais já configurados. O acervo existente em `~/.ollama/models` fica intacto.
O script usa o `qwen3:4b` já presente; só baixa esse modelo se estiver ausente.
O volume precisa estar montado na instalação e no uso. Se estiver ausente, a IA
local fica indisponível; o instalador não baixa modelos no disco interno. O
serviço inicia com `OLLAMA_NO_CLOUD=true`. Se outro serviço ocupar a porta
11434, o script avisa e não encerra esse processo. A configuração produzida é:

```properties
enabled=true
model=qwen3:4b
```

O modelo [Qwen3 4B](https://ollama.com/library/qwen3:4b) ocupa cerca de
2,5 GB no download. O instalador guarda cópia da configuração de IA anterior
antes de ativar esse modelo; reinstalar o motor preserva a configuração ativa.
Sem modelo ou sem
Ollama em `127.0.0.1:11434`, `/v1/rewrite` responde `503 AI_UNAVAILABLE`;
o app ainda pode usar `/v2/check`. A reescrita aceita até 4.000 unidades UTF-16,
uma chamada por vez e prazo de 17 segundos para inferência. O motor solicita
edições mínimas e valida a sugestão contra alterações suspeitas de sentido e
novos erros do LanguageTool. Quando não consegue validá-la, devolve HTTP 422
`UNSAFE_REWRITE` e preserva o texto original. Algumas correções válidas podem
ser recusadas; nenhum verificador automático garante preservar todo sentido.
As respostas aceitas aparecem para revisão
antes de qualquer aplicação.

Não há endereço remoto configurável para IA: o proxy consulta somente o Ollama
local. O processo não envia textos para serviços externos. O resultado de IA
não é guardado no cache nem nos logs do artt.

O download do LanguageTool é necessário apenas na instalação. Depois disso, as revisões
funcionam sem conexão externa. Não estão incluídas regras Premium nem os modelos
opcionais de n-gramas/fastText. O idioma é explícito, então
não dependemos da identificação automática por fastText.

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
