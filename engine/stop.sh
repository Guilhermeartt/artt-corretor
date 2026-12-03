#!/bin/bash
set -euo pipefail
ARTT_SCRIPT_DIR="$(cd -- "$(dirname -- "$0")" && pwd)"
. "${ARTT_SCRIPT_DIR}/common.sh"
artt_require_macos
if artt_agent_loaded; then
  /bin/launchctl bootout "$ARTT_AGENT_SERVICE"
  printf 'artt: motor encerrado. Voltará a iniciar no próximo login no Mac.\n'
else
  printf 'artt: o motor já está parado.\n'
fi
