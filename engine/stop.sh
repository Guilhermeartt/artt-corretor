#!/bin/bash
set -euo pipefail
ARTT_SCRIPT_DIR="$(cd -- "$(dirname -- "$0")" && pwd)"
. "${ARTT_SCRIPT_DIR}/common.sh"
artt_require_macos
if artt_agent_loaded; then
  artt_bootout_agent
  printf 'artt: motor encerrado. Voltará a iniciar no próximo login no Mac.\n'
else
  printf 'artt: o motor já está parado.\n'
fi
# The local AI service, when installed, stops with the motor and frees its memory.
if /bin/launchctl print "$ARTT_AI_SERVICE" >/dev/null 2>&1; then
  artt_bootout_service "$ARTT_AI_SERVICE"
  printf 'artt: serviço da IA local encerrado.\n'
fi
