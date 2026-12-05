#!/bin/bash
script_dir="$(cd -- "$(dirname -- "$0")" && pwd)"
/bin/bash "$script_dir/configure-ai-api.sh"
status=$?
if [[ -t 0 ]]; then read -r -p 'Pressione Enter para fechar… ' _artt_reply; fi
exit "$status"
