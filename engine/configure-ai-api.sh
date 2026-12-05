#!/bin/bash
# Optional: lets "Melhorar com IA" use an OpenAI-compatible API with the user's own key.
# The key goes to the macOS Keychain. It is never written to a file, passed as a
# command-line argument, shown on screen or sent anywhere except the API it belongs to.
set -euo pipefail
umask 077
ARTT_SCRIPT_DIR="$(cd -- "$(dirname -- "$0")" && pwd)"
. "${ARTT_SCRIPT_DIR}/common.sh"
artt_require_macos
artt_require_managed

ARTT_DEFAULT_BASE="https://api.openai.com/v1"
ARTT_LOCAL_MODEL="$(artt_ai_value 'model')"
[ -n "$ARTT_LOCAL_MODEL" ] || ARTT_LOCAL_MODEL="qwen3:4b"
ARTT_BASE=""
ARTT_ACCOUNT=""
ARTT_KEY=""
ARTT_MODEL=""
ARTT_TMP=""
trap 'ARTT_KEY=""; [ -z "$ARTT_TMP" ] || rm -f -- "$ARTT_TMP"' EXIT

# ASCII-only match, whatever the Terminal's language is.
artt_matches() {
  local LC_ALL=C
  [[ "$1" =~ $2 ]]
}

artt_ask() {
  local artt_reply=""
  printf '%s' "$1" >&2
  IFS= read -r artt_reply || true
  printf '%s' "$artt_reply"
}

artt_key_saved() {
  /usr/bin/security find-generic-password -s "$ARTT_KEY_SERVICE" -a "$1" >/dev/null 2>&1
}

artt_account_of() {
  local artt_rest="${1#*://}"
  printf '%s' "${artt_rest%%/*}"
}

artt_show_status() {
  local artt_enabled artt_provider artt_base artt_model
  artt_enabled="$(artt_ai_value 'enabled')"
  artt_provider="$(artt_ai_value 'provider')"
  artt_base="$(artt_ai_value 'api\.base_url')"
  artt_model="$(artt_ai_value 'api\.model')"
  printf '\nSituação atual: '
  if [ "$artt_enabled" != "true" ]; then
    printf 'a IA está desativada. A revisão normal funciona sem ela.\n'
  elif [ "$artt_provider" = "api" ]; then
    [ -n "$artt_base" ] || artt_base="$ARTT_DEFAULT_BASE"
    printf 'IA por API em %s, modelo %s' "$(artt_account_of "$artt_base")" "${artt_model:-não definido}"
    if artt_key_saved "$(artt_account_of "$artt_base")"; then printf ' (chave salva no Keychain).\n'
    else printf ' (SEM chave salva: escolha a opção 1).\n'; fi
  else
    printf 'IA local neste computador (%s). Nenhum texto sai do Mac.\n' "$ARTT_LOCAL_MODEL"
  fi
}

# Lists the models the key can use. Prints the HTTP status; the names go to $ARTT_TMP.
artt_fetch_models() {
  printf 'Authorization: Bearer %s\n' "$ARTT_KEY" |
    /usr/bin/curl -sS --noproxy '*' --proto "=${ARTT_BASE%%:*}" --max-redirs 0 \
      --connect-timeout 8 --max-time 25 -H @- -o "$ARTT_TMP" -w '%{http_code}' \
      "${ARTT_BASE}/models" 2>/dev/null || true
}

artt_configure() {
  printf '\nCom a IA por API, o botão "Melhorar com IA" envia o texto do campo ao serviço que você\n'
  printf 'indicar, usando a sua chave e a sua conta nesse serviço (pode haver cobrança por uso).\n'
  printf 'O envio só acontece quando você clica e confirma. A revisão normal continua local.\n\n'

  ARTT_BASE="$(artt_ask "Endereço da API [Enter = ${ARTT_DEFAULT_BASE}]: ")"
  [ -n "$ARTT_BASE" ] || ARTT_BASE="$ARTT_DEFAULT_BASE"
  while [ "${ARTT_BASE%/}" != "$ARTT_BASE" ]; do ARTT_BASE="${ARTT_BASE%/}"; done
  if ! artt_matches "$ARTT_BASE" '^https://([a-z0-9]([a-z0-9-]*[a-z0-9])?\.)+[a-z][a-z0-9-]*[a-z0-9](:[0-9]{1,5})?(/[A-Za-z0-9._~%/-]*)?$' &&
     ! artt_matches "$ARTT_BASE" '^http://(127\.0\.0\.1|\[::1\]):[0-9]{1,5}(/[A-Za-z0-9._~%/-]*)?$'; then
    printf 'Endereço não aceito. Use https://nome.do.servico/v1 (em minúsculas), ou http://127.0.0.1:porta/v1 para um servidor neste Mac.\n'
    return 0
  fi
  ARTT_ACCOUNT="$(artt_account_of "$ARTT_BASE")"

  printf 'Cole a chave de API e pressione Enter (ela não aparece na tela): ' >&2
  IFS= read -r -s ARTT_KEY || true
  printf '\n' >&2
  ARTT_KEY="${ARTT_KEY//[[:space:]]/}"
  # The length is checked apart: macOS regular expressions refuse a repeat count above 255.
  if [ "${#ARTT_KEY}" -lt 8 ] || [ "${#ARTT_KEY}" -gt 512 ] || ! artt_matches "$ARTT_KEY" '^[A-Za-z0-9._:/+=@~-]+$'; then
    ARTT_KEY=""
    printf 'A chave parece incompleta ou tem caracteres inesperados. Nada foi salvo.\n'
    return 0
  fi

  local artt_test artt_status="" artt_names=""
  artt_test="$(artt_ask "Testar a chave agora em ${ARTT_ACCOUNT}? Isso só consulta a lista de modelos. [S/n]: ")"
  case "$artt_test" in
    n|N|nao|não|Nao|Não) ;;
    *)
      ARTT_TMP="$(mktemp "${ARTT_ENGINE_ROOT}/.models.XXXXXX")"
      artt_status="$(artt_fetch_models)"
      case "$artt_status" in
        200)
          printf 'Chave aceita.\n'
          artt_names="$(/usr/bin/grep -o '"id"[[:space:]]*:[[:space:]]*"[^"]*"' "$ARTT_TMP" | /usr/bin/sed 's/.*"\([^"]*\)"$/\1/' |
            /usr/bin/grep -Eiv 'embed|whisper|tts|audio|image|dall|moderation|realtime|transcri|speech|sora|rerank|guard' | /usr/bin/sort -u | /usr/bin/head -n 40 || true)"
          if [ -n "$artt_names" ]; then
            printf '\nModelos de texto disponíveis para a sua chave:\n%s\n' "$artt_names"
          fi ;;
        401|403)
          ARTT_KEY=""
          printf 'O serviço recusou a chave (HTTP %s). Confira a chave no painel do serviço. Nada foi salvo.\n' "$artt_status"
          rm -f -- "$ARTT_TMP"; ARTT_TMP=""
          return 0 ;;
        *)
          printf 'Não foi possível consultar %s agora (resposta: %s). A chave será salva sem teste.\n' "$ARTT_ACCOUNT" "${artt_status:-sem conexão}" ;;
      esac
      rm -f -- "$ARTT_TMP"; ARTT_TMP="" ;;
  esac

  printf '\nEscolha um modelo de texto pequeno e rápido: corrigir um parágrafo é uma tarefa simples.\n'
  ARTT_MODEL="$(artt_ask 'Nome exato do modelo: ')"
  if ! artt_matches "$ARTT_MODEL" '^[A-Za-z0-9._:/-]{1,100}$'; then
    ARTT_KEY=""
    printf 'Nome de modelo não aceito. Nada foi salvo.\n'
    return 0
  fi

  # The key reaches the Keychain through the standard input of "security": it never
  # appears in a process list, in the shell history or in a file.
  /usr/bin/security delete-generic-password -s "$ARTT_KEY_SERVICE" -a "$ARTT_ACCOUNT" >/dev/null 2>&1 || true
  printf 'add-generic-password -s %s -a %s -l %s -w %s\n' \
    "$ARTT_KEY_SERVICE" "$ARTT_ACCOUNT" "artt-corretor-chave-de-API" "$ARTT_KEY" |
    /usr/bin/security -i >/dev/null 2>&1 || true
  ARTT_KEY=""
  if ! artt_key_saved "$ARTT_ACCOUNT"; then
    printf 'O Keychain do macOS não aceitou a chave. Desbloqueie o Keychain de login e tente de novo. Nada mudou na configuração.\n'
    return 0
  fi
  artt_write_ai_config true api "$ARTT_LOCAL_MODEL" "$ARTT_BASE" "$ARTT_MODEL"
  printf '\nPronto: chave salva no Keychain do macOS e IA por API ativada (%s, modelo %s).\n' "$ARTT_ACCOUNT" "$ARTT_MODEL"
  printf 'Na extensão e no app, o botão passa a dizer para onde o texto vai e pede confirmação.\n'

  local artt_sample artt_answer
  artt_sample="$(artt_ask 'Enviar uma frase de exemplo ("Eu vai para a escola amanha.") para conferir? [S/n]: ')"
  case "$artt_sample" in
    n|N|nao|não|Nao|Não) return 0 ;;
  esac
  artt_answer="$(/usr/bin/curl -sS --noproxy '*' --connect-timeout 2 --max-time 60 \
    -H 'Content-Type: application/json' \
    --data "{\"text\":\"Eu vai para a escola amanha.\",\"language\":\"pt-BR\",\"remote\":true,\"remoteHost\":\"${ARTT_ACCOUNT}\"}" \
    'http://127.0.0.1:8081/v1/rewrite' 2>/dev/null || true)"
  case "$artt_answer" in
    *'"text"'*) printf 'Resposta recebida: %s\n' "$(printf '%s' "$artt_answer" | /usr/bin/sed -n 's/.*"text":"\([^"]*\)".*/\1/p')" ;;
    *AI_KEY_REJECTED*) printf 'O serviço recusou a chave. Rode esta opção de novo com uma chave válida.\n' ;;
    *AI_REQUEST_REJECTED*) printf 'O serviço recusou o pedido: confira se o nome do modelo existe e se a sua conta tem acesso a ele.\n' ;;
    *AI_PROVIDER_LIMIT*) printf 'O serviço respondeu que o limite ou o crédito da conta foi atingido.\n' ;;
    *AI_NETWORK*) printf 'Sem conexão com %s neste momento.\n' "$ARTT_ACCOUNT" ;;
    *UNSAFE_REWRITE*) printf 'O serviço respondeu, mas a correção proposta foi descartada pela checagem de segurança do artt. A configuração está funcionando.\n' ;;
    *TIMEOUT*) printf 'O serviço demorou demais para responder. Tente de novo mais tarde ou escolha um modelo mais rápido.\n' ;;
    "") printf 'O motor artt não respondeu em 127.0.0.1:8081. Abra Iniciar-Motor.command e teste pelo app ou pela extensão.\n' ;;
    *) printf 'O teste não funcionou (%s). Confira o modelo e tente de novo.\n' "$(printf '%s' "$artt_answer" | /usr/bin/sed -n 's/.*"error":"\([A-Z_]*\)".*/\1/p')" ;;
  esac
}

artt_remove_keys() {
  local artt_removed=0
  while /usr/bin/security delete-generic-password -s "$ARTT_KEY_SERVICE" >/dev/null 2>&1; do
    artt_removed=$((artt_removed + 1))
    [ "$artt_removed" -lt 20 ] || break
  done
  if [ "$(artt_ai_value 'provider')" = "api" ]; then
    artt_write_ai_config false local "$ARTT_LOCAL_MODEL" "" ""
  fi
  if [ "$artt_removed" -gt 0 ]; then printf 'Chave de API apagada do Keychain deste Mac. A IA por API foi desativada.\n'
  else printf 'Não havia chave de API salva.\n'; fi
  printf 'Para invalidar a chave de vez, apague-a também no painel do serviço que a emitiu.\n'
}

printf 'artt • IA por API (opcional)\n'
while :; do
  artt_show_status
  printf '\n  1) Configurar ou trocar a chave de API\n'
  printf '  2) Voltar para a IA local (Ollama neste computador)\n'
  printf '  3) Desativar a IA\n'
  printf '  4) Apagar a chave de API deste Mac\n'
  printf '  5) Sair\n'
  case "$(artt_ask 'Escolha uma opção: ')" in
    1) artt_configure ;;
    2)
      artt_write_ai_config true local "$ARTT_LOCAL_MODEL" "$(artt_ai_value 'api\.base_url')" "$(artt_ai_value 'api\.model')"
      printf 'IA local ativada. Se ainda não instalou o modelo, abra Instalar-IA.command.\n' ;;
    3)
      artt_write_ai_config false "$( [ "$(artt_ai_value 'provider')" = "api" ] && printf api || printf local )" \
        "$ARTT_LOCAL_MODEL" "$(artt_ai_value 'api\.base_url')" "$(artt_ai_value 'api\.model')"
      printf 'IA desativada. A revisão normal continua funcionando.\n' ;;
    4) artt_remove_keys ;;
    5|q|Q|"") break ;;
    *) printf 'Opção não reconhecida.\n' ;;
  esac
done
