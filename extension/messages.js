(function (root) {
  'use strict';
  // Texts shared by the card on the page (content.js) and the popup, so that both
  // explain the same failure with the same words.
  const CHECK_ERRORS = {
    BACKEND_UNAVAILABLE: 'O motor local está parado. Abra Iniciar-Motor.command, na pasta engine do artt.',
    ENGINE_STARTING: 'O motor local está iniciando. A revisão começa em alguns segundos.',
    TIMEOUT: 'O motor local demorou para responder. Tente novamente.',
    SERVER_ERROR: 'O motor local retornou um erro. Reinicie-o com Iniciar-Motor.command.',
    INVALID_RESPONSE: 'A resposta do motor local não pôde ser lida.',
    INVALID_TEXT: 'Revise um texto de até 20.000 caracteres.',
    INVALID_LANGUAGE: 'Selecione Português · Brasil ou Português · Portugal.',
    EXTENSION_RELOADED: 'A extensão artt foi atualizada. Recarregue esta página para continuar.'
  };
  const AI_ERRORS = {
    AI_NOT_CONFIGURED: 'A IA não está ativada. Use Instalar-IA.command (IA no seu computador) ou Configurar-IA-API.command (sua chave de API), na pasta engine do artt.',
    AI_KEY_MISSING: 'Não há chave de API guardada no Keychain. Abra Configurar-IA-API.command para cadastrá-la.',
    AI_KEY_REJECTED: 'O serviço de IA recusou a chave de API. Cadastre uma chave válida em Configurar-IA-API.command.',
    AI_PROVIDER_LIMIT: 'O serviço de IA informou limite de uso ou falta de crédito. Confira sua conta no provedor ou tente mais tarde.',
    AI_REQUEST_REJECTED: 'O serviço de IA recusou o pedido. Confira o nome do modelo em Configurar-IA-API.command.',
    AI_NETWORK: 'Não foi possível conectar ao serviço de IA. Confira sua internet.',
    AI_LIMIT: 'Limite de segurança do artt atingido: 60 envios a cada 10 minutos e 500 por dia. Tente mais tarde.',
    SUPERSEDED: 'Outro pedido de IA começou e este foi cancelado. Tente de novo.',
    UNSAFE_REWRITE: 'A IA não propôs uma correção segura. O texto original foi mantido.',
    ENGINE_STARTING: 'O motor local está iniciando. Tente de novo em alguns segundos.',
    ENGINE_UNAVAILABLE: 'O motor de regras não respondeu, e a sugestão da IA não pôde ser conferida. Tente de novo.',
    BACKEND_UNAVAILABLE: 'O motor local está parado. Abra Iniciar-Motor.command, na pasta engine do artt.',
    INVALID_TEXT: 'A IA aceita de 1 a 4.000 caracteres.',
    INVALID_RESPONSE: 'A IA enviou uma resposta que não pôde ser lida.',
    EXTENSION_RELOADED: CHECK_ERRORS.EXTENSION_RELOADED,
    PAUSED: 'A revisão está pausada neste site.'
  };
  function checkError(code) {
    return CHECK_ERRORS[code] || 'Não foi possível revisar. Verifique o motor local artt.';
  }
  // host is the API service the text was sent to, or nothing for the local model.
  function aiError(code, host) {
    if (code === 'AI_UNAVAILABLE') return host
      ? `O serviço de IA em ${host} não respondeu como esperado. Tente de novo em instantes.`
      : 'A IA local está indisponível. Confira se o Ollama está aberto e o modelo instalado. A revisão normal continua funcionando.';
    if (code === 'TIMEOUT') return host
      ? `O serviço de IA em ${host} demorou demais para responder.`
      : 'A IA local demorou demais. Tente de novo (o modelo podia estar carregando) ou use um trecho menor.';
    return AI_ERRORS[code] || 'Não foi possível melhorar o texto com IA.';
  }
  const NOTHING_TO_IMPROVE = 'A IA não encontrou nada para melhorar neste texto.';
  // Identifies one rewrite so that closing the card can cancel exactly that request.
  function newToken() {
    return Array.from(crypto.getRandomValues(new Uint8Array(16)), byte => byte.toString(16).padStart(2, '0')).join('');
  }
  const api = {checkError, aiError, newToken, NOTHING_TO_IMPROVE};
  if (typeof module !== 'undefined' && module.exports) module.exports = api;
  else root.arttMessages = api;
})(typeof globalThis !== 'undefined' ? globalThis : this);
