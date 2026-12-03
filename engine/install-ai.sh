#!/bin/bash
set -euo pipefail
umask 077
ARTT_SCRIPT_DIR="$(cd -- "$(dirname -- "$0")" && pwd)"
. "${ARTT_SCRIPT_DIR}/common.sh"
artt_require_macos
artt_require_managed

# Where the Ollama copy and the models live, in order of precedence:
#   1. ARTT_AI_DIR, when set (e.g. a folder on an external volume);
#   2. the locations of an existing artt installation (its LaunchAgent);
#   3. ~/Library/Application Support/artt.
ARTT_AI_PLIST_EXISTING="${HOME}/Library/LaunchAgents/com.artt.ollama.plist"
ARTT_MODELS=""
ARTT_OLLAMA_BIN=""
if [ -n "${ARTT_AI_DIR:-}" ]; then
  case "$ARTT_AI_DIR" in
    /*) ;;
    *) artt_fail "ARTT_AI_DIR precisa ser um caminho absoluto."; exit 1 ;;
  esac
  ARTT_MODELS="${ARTT_AI_DIR%/}/ollama-models"
  ARTT_OLLAMA_BIN="${ARTT_AI_DIR%/}/ollama/bin/ollama"
elif [ -f "$ARTT_AI_PLIST_EXISTING" ]; then
  ARTT_MODELS="$(/usr/libexec/PlistBuddy -c 'Print :EnvironmentVariables:OLLAMA_MODELS' "$ARTT_AI_PLIST_EXISTING" 2>/dev/null || true)"
  ARTT_OLLAMA_BIN="$(/usr/libexec/PlistBuddy -c 'Print :ProgramArguments:0' "$ARTT_AI_PLIST_EXISTING" 2>/dev/null || true)"
fi
case "$ARTT_MODELS" in /*) ;; *) ARTT_MODELS="" ;; esac
case "$ARTT_OLLAMA_BIN" in /*/bin/ollama) ;; *) ARTT_OLLAMA_BIN="" ;; esac
if [ -z "$ARTT_MODELS" ] || [ -z "$ARTT_OLLAMA_BIN" ]; then
  ARTT_MODELS="${HOME}/Library/Application Support/artt/ollama-models"
  ARTT_OLLAMA_BIN="${HOME}/Library/Application Support/artt/ollama/bin/ollama"
fi
# Never fall back to the internal disk silently when an external volume is expected.
for artt_location in "$ARTT_MODELS" "$ARTT_OLLAMA_BIN"; do
  case "$artt_location" in
    /Volumes/*)
      artt_volume="/Volumes/$(printf '%s' "${artt_location#/Volumes/}" | cut -d/ -f1)"
      if ! /sbin/mount | /usr/bin/grep -Fq " on ${artt_volume} ("; then
        artt_fail "O volume ${artt_volume} precisa estar montado para iniciar a IA local. Nenhum modelo será baixado em outro disco."
        exit 1
      fi ;;
  esac
done
ARTT_OLLAMA_DIR="$(dirname "$ARTT_OLLAMA_BIN")"
ARTT_RUNTIME_DIR="$(dirname "$ARTT_OLLAMA_DIR")"

ARTT_OLLAMA_SOURCE="$(command -v ollama || true)"
if [ ! -x "$ARTT_OLLAMA_SOURCE" ]; then
  for artt_candidate in /opt/homebrew/opt/ollama/bin/ollama /usr/local/opt/ollama/bin/ollama "$ARTT_OLLAMA_BIN"; do
    if [ -x "$artt_candidate" ]; then ARTT_OLLAMA_SOURCE="$artt_candidate"; break; fi
  done
fi
[ -x "$ARTT_OLLAMA_SOURCE" ] || {
  artt_fail "Instale Ollama para macOS antes de ativar a IA local: https://ollama.com/download/mac"
  exit 1
}

ARTT_OLLAMA_RESOLVED="$(/bin/realpath "$ARTT_OLLAMA_SOURCE")"
ARTT_RUNNERS_SOURCE="$(dirname "$ARTT_OLLAMA_RESOLVED")/lib/ollama"
if [ ! -x "${ARTT_RUNNERS_SOURCE}/llama-server" ] && [ "$ARTT_OLLAMA_RESOLVED" = "$ARTT_OLLAMA_BIN" ]; then
  ARTT_RUNNERS_SOURCE="${ARTT_RUNTIME_DIR}/lib/ollama"
fi
[ -x "${ARTT_RUNNERS_SOURCE}/llama-server" ] || {
  artt_fail "Ollama instalado não inclui o llama-server em ${ARTT_RUNNERS_SOURCE}."
  exit 1
}
mkdir -p "$ARTT_MODELS" "$ARTT_OLLAMA_DIR" "${ARTT_RUNTIME_DIR}/lib/ollama"
chmod 700 "$ARTT_MODELS" "$ARTT_OLLAMA_DIR"
if [ "$ARTT_OLLAMA_RESOLVED" != "$ARTT_OLLAMA_BIN" ]; then
  ARTT_BIN_TEMP="$(mktemp "${ARTT_OLLAMA_DIR}/.ollama.XXXXXX")"
  trap 'rm -f -- "$ARTT_BIN_TEMP"' EXIT
  /usr/bin/ditto "$ARTT_OLLAMA_RESOLVED" "$ARTT_BIN_TEMP"
  chmod 700 "$ARTT_BIN_TEMP"
  mv -f "$ARTT_BIN_TEMP" "$ARTT_OLLAMA_BIN"
  trap - EXIT
fi
if [ "$ARTT_RUNNERS_SOURCE" != "${ARTT_RUNTIME_DIR}/lib/ollama" ]; then
  /usr/bin/ditto "$ARTT_RUNNERS_SOURCE" "${ARTT_RUNTIME_DIR}/lib/ollama"
fi
if [ "$ARTT_OLLAMA_RESOLVED" != "$ARTT_OLLAMA_BIN" ] &&
   [ -f "$(dirname "$(dirname "$ARTT_OLLAMA_RESOLVED")")/LICENSE" ]; then
  /usr/bin/ditto "$(dirname "$(dirname "$ARTT_OLLAMA_RESOLVED")")/LICENSE" "${ARTT_RUNTIME_DIR}/LICENSE"
fi

# Preserve the old store as a rollback copy; only copy its missing models.
ARTT_OLD_MODELS="${HOME}/Library/Application Support/artt/ollama-models"
if [ -d "$ARTT_OLD_MODELS" ] && [ "$ARTT_OLD_MODELS" != "$ARTT_MODELS" ]; then
  /usr/bin/rsync -a --ignore-existing -- "$ARTT_OLD_MODELS/" "$ARTT_MODELS/"
fi

ARTT_AI_LABEL="com.artt.ollama"
ARTT_AI_SERVICE="gui/$(id -u)/${ARTT_AI_LABEL}"
ARTT_AI_PLIST="${HOME}/Library/LaunchAgents/${ARTT_AI_LABEL}.plist"
ARTT_AI_LOG="${ARTT_ENGINE_ROOT}/ollama.log"
if /usr/sbin/lsof -nP -iTCP:11434 -sTCP:LISTEN >/dev/null 2>&1 &&
   ! /bin/launchctl print "$ARTT_AI_SERVICE" >/dev/null 2>&1; then
  artt_fail "A porta 11434 já é usada por outro Ollama. Pare esse serviço antes de instalar a instância artt; nenhum processo foi encerrado."
  exit 1
fi

mkdir -p "$ARTT_MODELS" "${HOME}/Library/LaunchAgents"
chmod 700 "$ARTT_MODELS"
ARTT_TMP_PLIST="$(mktemp "${HOME}/Library/LaunchAgents/.artt-ollama.XXXXXX")"
trap 'rm -f -- "$ARTT_TMP_PLIST"' EXIT
ARTT_OLLAMA_XML="$(artt_xml_escape "$ARTT_OLLAMA_BIN")"
ARTT_MODELS_XML="$(artt_xml_escape "$ARTT_MODELS")"
ARTT_LOG_XML="$(artt_xml_escape "$ARTT_AI_LOG")"
cat > "$ARTT_TMP_PLIST" <<EOF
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
  <key>StartOnMount</key><true/>
  <key>StandardOutPath</key><string>${ARTT_LOG_XML}</string>
  <key>StandardErrorPath</key><string>${ARTT_LOG_XML}</string>
</dict></plist>
EOF
/usr/bin/plutil -lint "$ARTT_TMP_PLIST" >/dev/null
chmod 600 "$ARTT_TMP_PLIST"
if /bin/launchctl print "$ARTT_AI_SERVICE" >/dev/null 2>&1; then
  /bin/launchctl bootout "$ARTT_AI_SERVICE"
fi
mv -f "$ARTT_TMP_PLIST" "$ARTT_AI_PLIST"
/bin/launchctl enable "$ARTT_AI_SERVICE"
/bin/launchctl bootstrap "gui/$(id -u)" "$ARTT_AI_PLIST"

ARTT_READY=0
for _artt_try in $(seq 1 30); do
  if /usr/bin/curl -fsS --noproxy '*' --connect-timeout 1 --max-time 2 \
      'http://127.0.0.1:11434/api/tags' >/dev/null 2>&1; then
    ARTT_READY=1; break
  fi
  sleep 1
done
[ "$ARTT_READY" -eq 1 ] || {
  artt_fail "Ollama não respondeu em 127.0.0.1:11434. Consulte ${ARTT_AI_LOG}."
  exit 1
}

if ! OLLAMA_HOST=127.0.0.1:11434 "$ARTT_OLLAMA_BIN" show qwen3:4b >/dev/null 2>&1; then
  OLLAMA_HOST=127.0.0.1:11434 "$ARTT_OLLAMA_BIN" pull qwen3:4b
fi
ARTT_AI_CONFIG="${ARTT_ENGINE_ROOT}/ai.properties"
if [ -f "$ARTT_AI_CONFIG" ]; then
  cp -p "$ARTT_AI_CONFIG" "${ARTT_AI_CONFIG}.backup-$(date +%Y%m%d-%H%M%S)"
fi
printf 'enabled=true\nmodel=qwen3:4b\n' > "$ARTT_AI_CONFIG"
chmod 600 "$ARTT_AI_CONFIG"
printf 'artt: IA local pronta em 127.0.0.1:11434 com qwen3:4b.\n'
printf 'artt: Ollama em %s; modelos em %s.\n' "$ARTT_OLLAMA_BIN" "$ARTT_MODELS"
