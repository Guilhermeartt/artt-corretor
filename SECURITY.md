# Segurança

## Como relatar uma falha

Use **Security → Report a vulnerability** neste repositório do GitHub (relato privado). Não abra uma issue pública para falhas de segurança. Diga a versão, o que acontece e como reproduzir.

## Como o artt protege o texto

- **Só loopback.** A extensão e o aplicativo falam apenas com `127.0.0.1:8081`. O motor recusa pedidos com `Host` ou `Origin` de fora (403), não usa CORS aberto e não segue redirecionamentos. O LanguageTool interno usa uma porta sorteada a cada início.
- **Nada em disco.** O conteúdo das revisões não é registrado. A memória de frases fica só na RAM e expira em minutos.
- **Campos sensíveis ficam de fora.** Senhas (mesmo com "mostrar senha"), cartões, códigos, documentos e campos de identificação não são lidos; no Mac, gerenciadores de senha e janelas de credenciais são sempre ignorados.
- **Nenhuma correção sem clique.** A extensão só aceita cliques reais do usuário e desenha sua interface em um Shadow DOM fechado, fora do alcance da página.
- **IA por API é opcional e explícita.** O destino vem só de `ai.properties`; cada envio exige o clique e a confirmação do endereço; a chave fica no Keychain do macOS, nunca em arquivo, e só vai ao serviço a que pertence. Há limite de 60 envios por 10 minutos e 500 por dia.
- **Instalação conferida.** O LanguageTool é baixado do domínio oficial e seu SHA-256 é verificado. Os instaladores não usam `sudo`.

## Limites conhecidos

- O motor confia em quem roda na sua conta do Mac: outro programa local, ou outra extensão do navegador, pode chamar `127.0.0.1:8081`. No modo API isso significa que tal programa poderia pedir uma reescrita declarando o consentimento; o limite de envios reduz o dano, mas não o impede.
- A chave no Keychain é protegida em repouso, mas um programa malicioso rodando na sua conta pode pedi-la ao Keychain, como o motor faz.
- A exclusão de campos sensíveis depende do que a página ou o aplicativo declaram sobre o campo. Use a pausa por site onde não quiser revisão.
- No modo API, o texto enviado passa a seguir a política de dados do provedor que você escolheu.
