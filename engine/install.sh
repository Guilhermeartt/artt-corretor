#!/bin/bash
set -euo pipefail
umask 077
ARTT_SCRIPT_DIR="$(cd -- "$(dirname -- "$0")" && pwd)"
. "${ARTT_SCRIPT_DIR}/common.sh"

artt_require_macos
artt_find_java
ARTT_JAVA_DIR="$(dirname "$ARTT_JAVA_BIN")"
ARTT_JAVAC_BIN="${ARTT_JAVA_DIR}/javac"
ARTT_JAR_BIN="${ARTT_JAVA_DIR}/jar"
[ -x "$ARTT_JAVAC_BIN" ] && [ -x "$ARTT_JAR_BIN" ] || {
  artt_fail "A instalação do motor próprio exige um JDK 17+ (javac e jar), não somente o runtime Java."
  exit 1
}

if [ -e "$ARTT_ENGINE_ROOT" ]; then
  [ ! -L "$ARTT_ENGINE_ROOT" ] || artt_fail "A pasta do motor é um link simbólico. Verifique ${ARTT_ENGINE_ROOT}."
  [ -d "$ARTT_ENGINE_ROOT" ] || artt_fail "O destino do motor existe e não é uma pasta: ${ARTT_ENGINE_ROOT}."
  if ! artt_is_managed && [ -n "$(ls -A "$ARTT_ENGINE_ROOT")" ]; then
    artt_fail "A pasta ${ARTT_ENGINE_ROOT} contém arquivos não reconhecidos. Nenhum arquivo foi substituído."
    exit 1
  fi
fi
mkdir -p "$ARTT_ENGINE_ROOT"
chmod 700 "$ARTT_ENGINE_ROOT"
printf '%s\n' "$ARTT_ENGINE_MARKER" > "${ARTT_ENGINE_ROOT}/.artt-engine-owned"

ARTT_STAGING=""
ARTT_BUILD_STAGING=""
artt_install_cleanup() {
  if [ -n "$ARTT_STAGING" ] && [ -d "$ARTT_STAGING" ]; then
    rm -rf -- "$ARTT_STAGING"
  fi
  if [ -n "$ARTT_BUILD_STAGING" ] && [ -d "$ARTT_BUILD_STAGING" ]; then
    rm -rf -- "$ARTT_BUILD_STAGING"
  fi
}
trap artt_install_cleanup EXIT
trap 'exit 130' INT TERM

if [ -f "${ARTT_LT_ROOT}/languagetool-server.jar" ] &&
   [ -f "${ARTT_ENGINE_ROOT}/installed-version" ] &&
   [ "$(cat "${ARTT_ENGINE_ROOT}/installed-version")" = "$ARTT_ENGINE_VERSION" ]; then
  printf 'artt: motor LanguageTool %s já instalado.\n' "$ARTT_ENGINE_VERSION"
else
  printf 'artt: baixando LanguageTool %s (aproximadamente 252 MB).\n' "$ARTT_ENGINE_VERSION"
  ARTT_STAGING="$(mktemp -d "${ARTT_ENGINE_ROOT}/.install.XXXXXX")"
  /usr/bin/curl --fail --location --show-error --progress-bar \
    --proto '=https' --proto-redir '=https' --connect-timeout 15 --max-time 900 \
    --retry 2 --output "${ARTT_STAGING}/LanguageTool.zip" "$ARTT_ENGINE_URL"
  ARTT_ACTUAL_SHA="$(/usr/bin/shasum -a 256 "${ARTT_STAGING}/LanguageTool.zip" | awk '{print $1}')"
  if [ "$ARTT_ACTUAL_SHA" != "$ARTT_ENGINE_SHA256" ]; then
    artt_fail "O arquivo baixado não corresponde ao SHA-256 esperado. A instalação foi interrompida; baixe novamente ou revise a versão oficial antes de continuar."
    exit 1
  fi
  /usr/bin/unzip -Z1 "${ARTT_STAGING}/LanguageTool.zip" > "${ARTT_STAGING}/zip-entries.txt"
  if ! awk '
    /^\// || /(^|\/)\.\.(\/|$)/ || /\\/ { bad=1 }
    $0 !~ /^LanguageTool-6\.6\// { bad=1 }
    END { exit bad ? 1 : 0 }
  ' "${ARTT_STAGING}/zip-entries.txt"; then
    artt_fail "O pacote contém caminhos inesperados e não será extraído."
    exit 1
  fi
  if /usr/bin/unzip -Z -l "${ARTT_STAGING}/LanguageTool.zip" | awk '$1 ~ /^l/ { found=1 } END { exit found ? 0 : 1 }'; then
    artt_fail "O pacote contém links simbólicos e não será extraído."
    exit 1
  fi
  /usr/bin/unzip -q "${ARTT_STAGING}/LanguageTool.zip" -d "${ARTT_STAGING}/unpacked"
  ARTT_NEW_LT="${ARTT_STAGING}/unpacked/LanguageTool-${ARTT_ENGINE_VERSION}"
  [ -f "${ARTT_NEW_LT}/languagetool-server.jar" ] &&
    [ -f "${ARTT_NEW_LT}/COPYING.txt" ] &&
    [ -d "${ARTT_NEW_LT}/libs" ] &&
    [ -d "${ARTT_NEW_LT}/third-party-licenses" ] || {
      artt_fail "O pacote não contém o motor ou suas licenças."
      exit 1
    }
  if artt_agent_loaded; then
    artt_bootout_agent
  else
    artt_assert_free_port
  fi
  if [ -e "$ARTT_LT_ROOT" ]; then
    [ ! -L "$ARTT_LT_ROOT" ] || artt_fail "O diretório LanguageTool é um link simbólico; não será substituído."
    mv "$ARTT_LT_ROOT" "${ARTT_STAGING}/previous-LanguageTool"
  fi
  mv "$ARTT_NEW_LT" "$ARTT_LT_ROOT"
  printf '%s\n' "$ARTT_ENGINE_VERSION" > "${ARTT_ENGINE_ROOT}/installed-version"
  printf '%s\n' "$ARTT_ENGINE_SHA256" > "${ARTT_ENGINE_ROOT}/download-sha256"
fi

# This is the artt-managed configuration, rebuilt when reinstalling the motor.
cp "${ARTT_SCRIPT_DIR}/server.properties" "${ARTT_ENGINE_ROOT}/server.properties"
cp "${ARTT_SCRIPT_DIR}/THIRD-PARTY.md" "${ARTT_ENGINE_ROOT}/THIRD-PARTY.md"
[ -f "${ARTT_LT_ROOT}/libs/gson.jar" ] || {
  artt_fail "O pacote LanguageTool não contém Gson, exigido pelo motor artt."
  exit 1
}
ARTT_BUILD_STAGING="$(mktemp -d "${ARTT_ENGINE_ROOT}/.build.XXXXXX")"
mkdir -p "${ARTT_BUILD_STAGING}/classes"
"$ARTT_JAVAC_BIN" -encoding UTF-8 -source 17 -target 17 \
  -cp "${ARTT_LT_ROOT}/libs/gson.jar" \
  -d "${ARTT_BUILD_STAGING}/classes" "${ARTT_SCRIPT_DIR}/src/ArttEngine.java"
"$ARTT_JAR_BIN" --create --file "${ARTT_BUILD_STAGING}/artt-engine.jar" \
  -C "${ARTT_BUILD_STAGING}/classes" .
mv -f "${ARTT_BUILD_STAGING}/artt-engine.jar" "$ARTT_WRAPPER_JAR"
if [ ! -e "${ARTT_ENGINE_ROOT}/ai.properties" ]; then
  cp "${ARTT_SCRIPT_DIR}/ai.properties.example" "${ARTT_ENGINE_ROOT}/ai.properties"
  chmod 600 "${ARTT_ENGINE_ROOT}/ai.properties"
fi
artt_bootout_agent
artt_write_agent
artt_start_agent

ARTT_TEST_RESPONSE="$(/usr/bin/curl -fsS --noproxy '*' --connect-timeout 2 --max-time 45 \
  --data-urlencode 'language=pt-BR' --data-urlencode 'text=Olá, este é um teste.' \
  "${ARTT_API}/check")"
if ! printf '%s' "$ARTT_TEST_RESPONSE" | /usr/bin/grep -q '"matches"'; then
  artt_fail "O motor iniciou, mas não confirmou a revisão em português. Verifique os logs em ${ARTT_ENGINE_ROOT}."
  exit 1
fi
printf '\nartt: motor pronto em %s.\n' "$ARTT_API"
printf 'A revisão funciona localmente, e o motor inicia ao entrar no Mac.\n'
