#!/bin/bash
set -euo pipefail
umask 077
ARTT_SCRIPT_DIR="$(cd -- "$(dirname -- "$0")" && pwd)"
. "${ARTT_SCRIPT_DIR}/common.sh"
artt_require_macos
artt_require_managed

ARTT_AI_HOME="${HOME}/Library/Application Support/artt"
ARTT_AI_LOG="${ARTT_ENGINE_ROOT}/ollama.log"
ARTT_AI_MODEL="qwen3:4b"

# The program macOS starts at login always stays on the internal disk, in a folder only
# this user can change. A copy on an external volume could be swapped by whoever handles
# the disk and would then run with this user's account.
ARTT_RUNTIME_DIR="${ARTT_AI_HOME}/ollama"
ARTT_OLLAMA_BIN="${ARTT_RUNTIME_DIR}/bin/ollama"

# The models (several GB) may live elsewhere, in order of precedence:
#   1. ARTT_AI_DIR, when set (e.g. a folder on an external volume);
#   2. the folder of the existing artt installation (its LaunchAgent);
#   3. ~/Library/Application Support/artt/ollama-models.
ARTT_MODELS=""
ARTT_PREVIOUS_BIN=""
if [ -n "${ARTT_AI_DIR:-}" ]; then
  case "$ARTT_AI_DIR" in
    /*) ARTT_MODELS="${ARTT_AI_DIR%/}/ollama-models" ;;
    *) artt_fail "ARTT_AI_DIR precisa ser um caminho absoluto."; exit 1 ;;
  esac
fi
if [ -f "$ARTT_AI_PLIST" ]; then
  [ -n "$ARTT_MODELS" ] ||
    ARTT_MODELS="$(/usr/libexec/PlistBuddy -c 'Print :EnvironmentVariables:OLLAMA_MODELS' "$ARTT_AI_PLIST" 2>/dev/null || true)"
  ARTT_PREVIOUS_BIN="$(/usr/libexec/PlistBuddy -c 'Print :ProgramArguments:0' "$ARTT_AI_PLIST" 2>/dev/null || true)"
fi
case "$ARTT_MODELS" in /*) ;; *) ARTT_MODELS="${ARTT_AI_HOME}/ollama-models" ;; esac
# Never fall back to the internal disk silently when an external volume is expected.
ARTT_MODELS_EXTERNAL=0
case "$ARTT_MODELS" in
  /Volumes/*)
    ARTT_MODELS_EXTERNAL=1
    artt_volume="/Volumes/$(printf '%s' "${ARTT_MODELS#/Volumes/}" | cut -d/ -f1)"
    if ! /sbin/mount | /usr/bin/grep -Fq " on ${artt_volume} ("; then
      artt_fail "O volume ${artt_volume} precisa estar montado para instalar a IA local. Nenhum modelo será baixado em outro disco."
      exit 1
    fi ;;
esac

if /usr/sbin/lsof -nP -iTCP:11434 -sTCP:LISTEN >/dev/null 2>&1 &&
   ! /bin/launchctl print "$ARTT_AI_SERVICE" >/dev/null 2>&1; then
  artt_fail "A porta 11434 já é usada por outro Ollama. Pare esse serviço antes de instalar a instância artt; nenhum processo foi encerrado."
  exit 1
fi

# Where to copy Ollama from: the one installed on this Mac, or a previous artt copy.
ARTT_OLLAMA_SOURCE=""
for artt_candidate in "$(command -v ollama || true)" /opt/homebrew/opt/ollama/bin/ollama \
  /usr/local/opt/ollama/bin/ollama "$ARTT_OLLAMA_BIN" "$ARTT_PREVIOUS_BIN"; do
  case "$artt_candidate" in
    /*/ollama) if [ -x "$artt_candidate" ]; then ARTT_OLLAMA_SOURCE="$artt_candidate"; break; fi ;;
  esac
done
[ -n "$ARTT_OLLAMA_SOURCE" ] || {
  artt_fail "Instale Ollama para macOS antes de ativar a IA local: https://ollama.com/download/mac"
  exit 1
}
ARTT_OLLAMA_RESOLVED="$(/bin/realpath "$ARTT_OLLAMA_SOURCE")"
ARTT_SOURCE_ROOT="$(dirname "$(dirname "$ARTT_OLLAMA_RESOLVED")")"

mkdir -p "${ARTT_RUNTIME_DIR}/bin"
chmod 700 "$ARTT_AI_HOME" "$ARTT_RUNTIME_DIR" "${ARTT_RUNTIME_DIR}/bin"
if [ "$ARTT_OLLAMA_RESOLVED" != "$ARTT_OLLAMA_BIN" ]; then
  ARTT_BIN_TEMP="$(mktemp "${ARTT_RUNTIME_DIR}/bin/.ollama.XXXXXX")"
  trap 'rm -f -- "$ARTT_BIN_TEMP"' EXIT
  /usr/bin/ditto "$ARTT_OLLAMA_RESOLVED" "$ARTT_BIN_TEMP"
  chmod 700 "$ARTT_BIN_TEMP"
  mv -f "$ARTT_BIN_TEMP" "$ARTT_OLLAMA_BIN"
  trap - EXIT
  # The model runner travels with the program and must sit in the same place relative
  # to it: in lib/ollama beside the program (Homebrew) or one folder up (other packages).
  # Without it Ollama starts but cannot load any model.
  ARTT_SOURCE_BIN_DIR="$(dirname "$ARTT_OLLAMA_RESOLVED")"
  rm -rf -- "${ARTT_RUNTIME_DIR}/bin/lib/ollama" "${ARTT_RUNTIME_DIR}/lib/ollama"
  if [ -d "${ARTT_SOURCE_BIN_DIR}/lib/ollama" ]; then
    mkdir -p "${ARTT_RUNTIME_DIR}/bin/lib"
    /usr/bin/ditto "${ARTT_SOURCE_BIN_DIR}/lib/ollama" "${ARTT_RUNTIME_DIR}/bin/lib/ollama"
  elif [ -d "${ARTT_SOURCE_ROOT}/lib/ollama" ]; then
    mkdir -p "${ARTT_RUNTIME_DIR}/lib"
    /usr/bin/ditto "${ARTT_SOURCE_ROOT}/lib/ollama" "${ARTT_RUNTIME_DIR}/lib/ollama"
  fi
  if [ -f "${ARTT_SOURCE_ROOT}/LICENSE" ]; then
    /usr/bin/ditto "${ARTT_SOURCE_ROOT}/LICENSE" "${ARTT_RUNTIME_DIR}/LICENSE"
  fi
fi

if [ ! -d "$ARTT_MODELS" ]; then
  mkdir -p "$ARTT_MODELS"
  chmod 700 "$ARTT_MODELS"
fi
# Preserve the old store as a rollback copy; only copy its missing models.
ARTT_OLD_MODELS="${ARTT_AI_HOME}/ollama-models"
if [ -d "$ARTT_OLD_MODELS" ] && [ "$ARTT_OLD_MODELS" != "$ARTT_MODELS" ]; then
  /usr/bin/rsync -a --ignore-existing -- "$ARTT_OLD_MODELS/" "$ARTT_MODELS/"
fi

mkdir -p "${HOME}/Library/LaunchAgents"
# Kept until the new service proves it can run the model, to go back to it otherwise.
ARTT_OLD_PLIST=""
if [ -f "$ARTT_AI_PLIST" ]; then
  ARTT_OLD_PLIST="$(mktemp "${ARTT_AI_HOME}/.ollama-servico.XXXXXX")"
  cp -p "$ARTT_AI_PLIST" "$ARTT_OLD_PLIST"
fi
ARTT_TMP_PLIST="$(mktemp "${HOME}/Library/LaunchAgents/.artt-ollama.XXXXXX")"
trap 'rm -f -- "$ARTT_TMP_PLIST" "$ARTT_OLD_PLIST"' EXIT
ARTT_OLLAMA_XML="$(artt_xml_escape "$ARTT_OLLAMA_BIN")"
ARTT_MODELS_XML="$(artt_xml_escape "$ARTT_MODELS")"
ARTT_LOG_XML="$(artt_xml_escape "$ARTT_AI_LOG")"
# With the models on an external volume, start again when a volume is mounted: at login
# the volume may not be there yet. The program itself is the internal copy above.
ARTT_MOUNT_XML=""
[ "$ARTT_MODELS_EXTERNAL" -eq 0 ] || ARTT_MOUNT_XML="<key>StartOnMount</key><true/>"
cat > "$ARTT_TMP_PLIST" <<ARTT_PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>${ARTT_AI_LABEL}</string>
  <key>ProgramArguments</key><array><string>${ARTT_OLLAMA_XML}</string><string>serve</string></array>
  <key>EnvironmentVariables</key><dict>
    <key>OLLAMA_HOST</key><string>127.0.0.1:11434</string>
    <key>OLLAMA_MODELS</key><string>${ARTT_MODELS_XML}</string>
    <key>OLLAMA_NO_CLOUD</key><string>true</string>
  </dict>
  <key>RunAtLoad</key><true/>
  ${ARTT_MOUNT_XML}
  <key>StandardOutPath</key><string>${ARTT_LOG_XML}</string>
  <key>StandardErrorPath</key><string>${ARTT_LOG_XML}</string>
</dict></plist>
ARTT_PLIST
/usr/bin/plutil -lint "$ARTT_TMP_PLIST" >/dev/null
chmod 600 "$ARTT_TMP_PLIST"
artt_bootout_service "$ARTT_AI_SERVICE"
mv -f "$ARTT_TMP_PLIST" "$ARTT_AI_PLIST"
trap 'rm -f -- "$ARTT_OLD_PLIST"' EXIT
/bin/launchctl enable "$ARTT_AI_SERVICE"
/bin/launchctl bootstrap "gui/$(id -u)" "$ARTT_AI_PLIST" || {
  artt_fail "O macOS não carregou o serviço da IA local. Execute este comando na sua sessão de usuário, com o Finder aberto."
  exit 1
}

artt_ollama_answers() {
  /usr/bin/curl -fsS --noproxy '*' --connect-timeout 1 --max-time 2 \
    'http://127.0.0.1:11434/api/tags' >/dev/null 2>&1
}

# $1 = how many seconds to wait for the service.
artt_wait_ollama() {
  local artt_try=0
  while [ "$artt_try" -lt "$1" ]; do
    artt_ollama_answers && return 0
    sleep 1
    artt_try=$((artt_try + 1))
  done
  return 1
}

# Stops with a message, after going back to the service that worked before this run.
artt_ai_abort() {
  local artt_note=""
  [ "$ARTT_MODELS_EXTERNAL" -eq 0 ] ||
    artt_note=" Os modelos ficam em ${artt_volume}: o acesso do Ollama a volumes removíveis é decidido por você em Ajustes do Sistema > Privacidade e Segurança > Arquivos e Pastas."
  if [ -n "$ARTT_OLD_PLIST" ]; then
    artt_bootout_service "$ARTT_AI_SERVICE" || true
    cp -p "$ARTT_OLD_PLIST" "$ARTT_AI_PLIST"
    /bin/launchctl bootstrap "gui/$(id -u)" "$ARTT_AI_PLIST" >/dev/null 2>&1 || true
    artt_fail "$1 O serviço anterior da IA foi restaurado.${artt_note} Registro: ${ARTT_AI_LOG}." || true
  else
    artt_fail "$1${artt_note} Registro: ${ARTT_AI_LOG}." || true
  fi
  exit 1
}

if ! artt_wait_ollama 20; then
  if [ "$ARTT_MODELS_EXTERNAL" -eq 1 ]; then
    # A program on the internal disk reading an external volume makes macOS ask the user once.
    printf 'artt: os modelos ficam em %s. Se o macOS perguntar se "ollama" pode acessar arquivos em um volume removível, responda ao aviso; a instalação continua sozinha (aguardando até 3 minutos).\n' "$artt_volume"
    artt_wait_ollama 180 || true
  fi
  artt_ollama_answers || artt_ai_abort "Ollama não respondeu em 127.0.0.1:11434."
fi

if ! OLLAMA_HOST=127.0.0.1:11434 "$ARTT_OLLAMA_BIN" show "$ARTT_AI_MODEL" >/dev/null 2>&1; then
  # The model is on disk but Ollama cannot see it: that is a permission problem, not a
  # missing download, and fetching 2,5 GB again would not solve it.
  [ ! -f "${ARTT_MODELS}/manifests/registry.ollama.ai/library/${ARTT_AI_MODEL%%:*}/${ARTT_AI_MODEL##*:}" ] ||
    artt_ai_abort "O Ollama não conseguiu ler os modelos em ${ARTT_MODELS}."
  printf 'artt: baixando o modelo %s (aproximadamente 2,5 GB).\n' "$ARTT_AI_MODEL"
  OLLAMA_HOST=127.0.0.1:11434 "$ARTT_OLLAMA_BIN" pull "$ARTT_AI_MODEL" ||
    artt_ai_abort "Não foi possível baixar o modelo ${ARTT_AI_MODEL}."
fi
# Prove that the model really answers (one word, nothing is stored): a program copied
# without its runner starts and lists models, but fails as soon as one is used.
printf 'artt: testando o modelo (a primeira carga leva alguns segundos).\n'
if ! /usr/bin/curl -fsS --noproxy '*' --connect-timeout 2 --max-time 180 \
    -H 'Content-Type: application/json' \
    --data "{\"model\":\"${ARTT_AI_MODEL}\",\"prompt\":\"Oi\",\"stream\":false,\"think\":false,\"options\":{\"num_predict\":1}}" \
    'http://127.0.0.1:11434/api/generate' 2>/dev/null | /usr/bin/grep -q '"done":true'; then
  artt_ai_abort "O Ollama iniciou, mas o modelo ${ARTT_AI_MODEL} não respondeu ao teste."
fi
# Turn the local provider on and keep an API configuration, if any, for later.
artt_write_ai_config true local "$ARTT_AI_MODEL" "$(artt_ai_value 'api\.base_url')" "$(artt_ai_value 'api\.model')"
printf 'artt: IA local pronta em 127.0.0.1:11434 com %s.\n' "$ARTT_AI_MODEL"
printf 'artt: Ollama em %s; modelos em %s.\n' "$ARTT_OLLAMA_BIN" "$ARTT_MODELS"
case "$ARTT_PREVIOUS_BIN" in
  "$ARTT_OLLAMA_BIN"|"") ;;
  *) printf 'artt: a cópia antiga do Ollama em %s não é mais usada e pode ser apagada.\n' "$(dirname "$(dirname "$ARTT_PREVIOUS_BIN")")" ;;
esac
