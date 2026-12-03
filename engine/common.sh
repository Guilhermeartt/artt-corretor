#!/bin/bash
# Shared installation functions. Compatible with macOS' Bash 3.2.

ARTT_ENGINE_VERSION="6.6"
ARTT_ENGINE_SHA256="53600506b399bb5ffe1e4c8dec794fd378212f14aaf38ccef9b6f89314d11631"
ARTT_ENGINE_URL="https://languagetool.org/download/LanguageTool-6.6.zip"
ARTT_ENGINE_ROOT="${HOME}/Library/Application Support/artt/engine"
ARTT_LT_ROOT="${ARTT_ENGINE_ROOT}/LanguageTool"
ARTT_WRAPPER_JAR="${ARTT_ENGINE_ROOT}/artt-engine.jar"
ARTT_AGENT_LABEL="com.artt.languagetool"
ARTT_AGENT_PLIST="${HOME}/Library/LaunchAgents/${ARTT_AGENT_LABEL}.plist"
ARTT_AGENT_SERVICE="gui/$(id -u)/${ARTT_AGENT_LABEL}"
ARTT_API="http://127.0.0.1:8081/v2"
ARTT_ENGINE_MARKER="artt-language-engine-v1"

artt_fail() {
  printf '\nartt: %s\n' "$*" >&2
  return 1
}

artt_require_macos() {
  [ "$(uname -s)" = "Darwin" ] || artt_fail "Este instalador do motor é para macOS."
  [ "$(id -u)" != "0" ] || artt_fail "Abra este instalador na sua conta normal do Mac, sem sudo."
}

artt_java_major() {
  "$1" -version 2>&1 | sed -n 's/.*version "\([0-9][0-9]*\).*/\1/p' | head -n 1
}

artt_find_java() {
  local artt_candidate="" artt_major="" artt_registered=""
  if [ -n "${JAVA_HOME:-}" ]; then
    artt_registered="${JAVA_HOME}/bin/java"
  elif [ -x /usr/libexec/java_home ]; then
    artt_registered="$(/usr/libexec/java_home -v '17+' 2>/dev/null || true)/bin/java"
  fi
  # Homebrew's versioned OpenJDK is keg-only and may be absent from PATH and
  # java_home even when it is already installed on this Mac.
  for artt_candidate in "$artt_registered" "$(command -v java || true)" \
    /opt/homebrew/opt/openjdk@17/bin/java /usr/local/opt/openjdk@17/bin/java; do
    [ -n "$artt_candidate" ] && [ -x "$artt_candidate" ] || continue
    artt_major="$(artt_java_major "$artt_candidate" || true)"
    case "$artt_major" in
      ''|*[!0-9]*) continue ;;
    esac
    if [ "$artt_major" -ge 17 ]; then
      ARTT_JAVA_BIN="$artt_candidate"
      return 0
    fi
  done
  artt_fail "É necessário Java 17 ou posterior. Instale Eclipse Temurin para macOS em https://adoptium.net/temurin/releases/?version=17 e execute o instalador artt novamente. Nenhum Java será instalado automaticamente."
}

artt_is_managed() {
  [ -f "${ARTT_ENGINE_ROOT}/.artt-engine-owned" ] &&
    [ "$(cat "${ARTT_ENGINE_ROOT}/.artt-engine-owned")" = "$ARTT_ENGINE_MARKER" ]
}

artt_require_managed() {
  [ ! -L "$ARTT_ENGINE_ROOT" ] || artt_fail "A pasta do motor é um link simbólico. Verifique ${ARTT_ENGINE_ROOT} antes de continuar."
  artt_is_managed || artt_fail "Não foi encontrada uma instalação artt reconhecida em ${ARTT_ENGINE_ROOT}. Execute Instalar-Motor.command primeiro."
}

artt_agent_loaded() {
  /bin/launchctl print "$ARTT_AGENT_SERVICE" >/dev/null 2>&1
}

artt_bootout_agent() {
  if artt_agent_loaded; then
    if ! /bin/launchctl bootout "$ARTT_AGENT_SERVICE" >/dev/null 2>&1; then
      # launchd can report a missing service while an earlier stop finishes.
      local artt_wait=0
      while [ "$artt_wait" -lt 5 ]; do
        if ! artt_agent_loaded; then return 0; fi
        sleep 1
        artt_wait=$((artt_wait + 1))
      done
      artt_fail "O serviço antigo não foi encerrado pelo macOS."
      return 1
    fi
  fi
  return 0
}

artt_api_ready() {
  local artt_response
  artt_response="$(/usr/bin/curl -fsS --noproxy '*' --connect-timeout 1 --max-time 1 "${ARTT_API}/languages" 2>/dev/null)" || return 1
  printf '%s' "$artt_response" | /usr/bin/grep -Eq '"longCode"[[:space:]]*:[[:space:]]*"pt-BR"'
}

artt_assert_free_port() {
  local artt_port
  for artt_port in 8081 8082; do
    if /usr/sbin/lsof -nP -iTCP:"$artt_port" -sTCP:LISTEN >/dev/null 2>&1; then
      artt_fail "A porta local ${artt_port} já está em uso por outro processo. Feche esse servidor e execute Iniciar-Motor.command. O instalador não encerra processos de outros aplicativos."
      return 1
    fi
  done
}

artt_wait_ready() {
  local artt_attempt=0
  while [ "$artt_attempt" -lt 30 ]; do
    if artt_api_ready; then
      return 0
    fi
    artt_attempt=$((artt_attempt + 1))
    sleep 1
  done
  artt_fail "O motor não respondeu em ${ARTT_API}/languages. Veja ${ARTT_ENGINE_ROOT}/stderr.log e stdout.log. Confirme Java 17+ e que a porta 8081 está livre."
}

artt_xml_escape() {
  printf '%s' "$1" | sed -e 's/\&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g' -e 's/"/\&quot;/g' -e "s/'/\&apos;/g"
}

artt_write_agent() {
  local artt_java_xml artt_lt_xml artt_root_xml artt_classpath_xml artt_tmp_plist
  artt_java_xml="$(artt_xml_escape "$ARTT_JAVA_BIN")"
  artt_lt_xml="$(artt_xml_escape "$ARTT_LT_ROOT")"
  artt_root_xml="$(artt_xml_escape "$ARTT_ENGINE_ROOT")"
  artt_classpath_xml="$(artt_xml_escape "${ARTT_WRAPPER_JAR}:${ARTT_LT_ROOT}/libs/gson.jar")"
  mkdir -p "${HOME}/Library/LaunchAgents"
  artt_tmp_plist="$(mktemp "${HOME}/Library/LaunchAgents/.artt-motor.XXXXXX")"
  cat > "$artt_tmp_plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>${ARTT_AGENT_LABEL}</string>
  <key>ProgramArguments</key><array>
    <string>${artt_java_xml}</string>
    <string>-Xms32m</string><string>-Xmx128m</string>
    <string>-Djava.awt.headless=true</string>
    <string>-Djava.net.preferIPv4Stack=true</string>
    <string>-cp</string><string>${artt_classpath_xml}</string>
    <string>ArttEngine</string>
    <string>${artt_root_xml}</string><string>${artt_lt_xml}</string><string>${artt_java_xml}</string>
  </array>
  <key>WorkingDirectory</key><string>${artt_root_xml}</string>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><dict><key>SuccessfulExit</key><false/></dict>
  <key>ThrottleInterval</key><integer>30</integer>
  <key>ProcessType</key><string>Background</string>
  <key>StandardOutPath</key><string>${artt_root_xml}/stdout.log</string>
  <key>StandardErrorPath</key><string>${artt_root_xml}/stderr.log</string>
</dict></plist>
EOF
  if ! /usr/bin/plutil -lint "$artt_tmp_plist" >/dev/null; then
    rm -f "$artt_tmp_plist"
    artt_fail "Não foi possível criar o serviço de início automático do motor."
    return 1
  fi
  chmod 600 "$artt_tmp_plist"
  mv -f "$artt_tmp_plist" "$ARTT_AGENT_PLIST"
}

artt_start_agent() {
  if artt_agent_loaded; then
    if artt_api_ready; then
      return 0
    fi
    if /bin/launchctl kickstart -k "$ARTT_AGENT_SERVICE" >/dev/null 2>&1; then
      artt_wait_ready
      return $?
    fi
    # A previous bootout may still be draining while print reports loaded.
    local artt_wait=0
    while artt_agent_loaded && [ "$artt_wait" -lt 5 ]; do
      sleep 1
      artt_wait=$((artt_wait + 1))
    done
    artt_agent_loaded && return 1
  fi
  artt_assert_free_port || return 1
  /bin/launchctl enable "$ARTT_AGENT_SERVICE"
  /bin/launchctl bootstrap "gui/$(id -u)" "$ARTT_AGENT_PLIST" || {
    artt_fail "O macOS não carregou o serviço. Execute este comando na sua sessão de usuário, com o Finder aberto."
    return 1
  }
  artt_wait_ready
}
