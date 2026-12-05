#!/bin/bash
set -euo pipefail
umask 077
ARTT_SCRIPT_DIR="$(cd -- "$(dirname -- "$0")" && pwd)"
. "${ARTT_SCRIPT_DIR}/common.sh"
artt_require_macos
artt_require_managed
artt_find_java
[ -f "${ARTT_LT_ROOT}/languagetool-server.jar" ] || artt_fail "O motor está incompleto. Execute Instalar-Motor.command novamente."
[ -f "$ARTT_WRAPPER_JAR" ] && [ -f "${ARTT_LT_ROOT}/libs/gson.jar" ] || artt_fail "O motor artt está incompleto. Execute Instalar-Motor.command novamente."
if ! artt_agent_loaded; then
  artt_write_agent
fi
artt_start_agent
artt_start_ai_service
printf 'artt: motor de português pronto em %s.\n' "$ARTT_API"
