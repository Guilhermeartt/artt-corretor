#!/bin/bash
set -euo pipefail
ARTT_SCRIPT_DIR="$(cd -- "$(dirname -- "$0")" && pwd)"
. "${ARTT_SCRIPT_DIR}/common.sh"
artt_require_macos
artt_require_managed
artt_bootout_service "$ARTT_AI_SERVICE"
rm -f -- "$ARTT_AI_PLIST"
artt_bootout_agent
rm -f -- "$ARTT_AGENT_PLIST"
# A saved API key is a credential: it does not stay behind after the motor is gone.
ARTT_KEYS_REMOVED=0
while /usr/bin/security delete-generic-password -s "$ARTT_KEY_SERVICE" >/dev/null 2>&1; do
  ARTT_KEYS_REMOVED=$((ARTT_KEYS_REMOVED + 1))
  [ "$ARTT_KEYS_REMOVED" -lt 20 ] || break
done
# Remove only files owned by this motor; leave Java, the app and the AI models.
rm -rf -- "$ARTT_LT_ROOT"
rm -f -- "${ARTT_ENGINE_ROOT}/server.properties" \
  "$ARTT_WRAPPER_JAR" \
  "${ARTT_ENGINE_ROOT}/installed-version" "${ARTT_ENGINE_ROOT}/download-sha256" \
  "${ARTT_ENGINE_ROOT}/THIRD-PARTY.md" "${ARTT_ENGINE_ROOT}/stdout.log" \
  "${ARTT_ENGINE_ROOT}/stderr.log" "${ARTT_ENGINE_ROOT}/lt-stdout.log" \
  "${ARTT_ENGINE_ROOT}/lt-stderr.log" "${ARTT_ENGINE_ROOT}/ollama.log" \
  "${ARTT_ENGINE_ROOT}/ai.properties" "${ARTT_ENGINE_ROOT}"/ai.properties.backup-* \
  "${ARTT_ENGINE_ROOT}/.artt-engine-owned"
rmdir "$ARTT_ENGINE_ROOT" 2>/dev/null || true
printf 'artt: motor, serviços automáticos e configuração da IA removidos.\n'
[ "$ARTT_KEYS_REMOVED" -eq 0 ] || printf 'artt: a chave de API salva no Keychain foi apagada.\n'
printf 'artt: Java, o app e a IA local (Ollama e modelos) foram preservados. A cópia do Ollama fica em %s; apague essa pasta se não for usar mais.\n' \
  "${HOME}/Library/Application Support/artt"
