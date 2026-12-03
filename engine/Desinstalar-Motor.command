#!/bin/bash
ARTT_SCRIPT_DIR="$(cd -- "$(dirname -- "$0")" && pwd)"
exec /bin/bash "${ARTT_SCRIPT_DIR}/uninstall.sh" "$@"
