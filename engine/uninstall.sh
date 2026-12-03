#!/bin/bash
set -euo pipefail
ARTT_SCRIPT_DIR="$(cd -- "$(dirname -- "$0")" && pwd)"
. "${ARTT_SCRIPT_DIR}/common.sh"
artt_require_macos
artt_require_managed
ARTT_AI_SERVICE="gui/$(id -u)/com.artt.ollama"
ARTT_AI_PLIST="${HOME}/Library/LaunchAgents/com.artt.ollama.plist"
if [ -f "$ARTT_AI_PLIST" ] && /bin/launchctl print "$ARTT_AI_SERVICE" >/dev/null 2>&1; then
  /bin/launchctl bootout "$ARTT_AI_SERVICE"
fi
rm -f -- "$ARTT_AI_PLIST"
if artt_agent_loaded; then
  /bin/launchctl bootout "$ARTT_AGENT_SERVICE"
fi
rm -f "$ARTT_AGENT_PLIST"
# Remove only files owned by this motor; leave Java, the app and personal data.
rm -rf -- "$ARTT_LT_ROOT"
rm -f -- "${ARTT_ENGINE_ROOT}/server.properties" \
  "$ARTT_WRAPPER_JAR" \
  "${ARTT_ENGINE_ROOT}/installed-version" "${ARTT_ENGINE_ROOT}/download-sha256" \
  "${ARTT_ENGINE_ROOT}/THIRD-PARTY.md" "${ARTT_ENGINE_ROOT}/stdout.log" \
  "${ARTT_ENGINE_ROOT}/stderr.log" "${ARTT_ENGINE_ROOT}/lt-stdout.log" \
  "${ARTT_ENGINE_ROOT}/lt-stderr.log"
rmdir "$ARTT_ENGINE_ROOT" 2>/dev/null || true
printf 'artt: motor e serviços automáticos removidos. Java, app, configuração e modelos de IA foram preservados.\n'
