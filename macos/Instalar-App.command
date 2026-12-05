#!/bin/bash
set -euo pipefail

ARTT_NONINTERACTIVE=0
if [[ "${1:-}" == "--noninteractive" ]]; then
  ARTT_NONINTERACTIVE=1
elif [[ $# -gt 0 ]]; then
  printf 'Uso: %s [--noninteractive]\n' "$0" >&2
  exit 2
fi

artt_fail() {
  printf '\nNão foi possível instalar o app: %s\n' "$1" >&2
  if [[ "$ARTT_NONINTERACTIVE" -eq 0 && -t 0 ]]; then
    read -r -p 'Pressione Enter para fechar… ' _artt_reply
  fi
  exit 1
}

[[ "$(/usr/bin/uname -s)" == "Darwin" ]] || artt_fail 'este instalador exige macOS 13 ou superior.'
[[ "$(/usr/bin/id -u)" != "0" ]] || artt_fail 'abra este instalador na sua conta normal do Mac, sem sudo.'
ARTT_MAC_VERSION="$(/usr/bin/sw_vers -productVersion)"
[[ "${ARTT_MAC_VERSION%%.*}" -ge 13 ]] || artt_fail 'este instalador exige macOS 13 ou superior.'
ARTT_ARCH="$(/usr/bin/uname -m)"
[[ "$ARTT_ARCH" == "arm64" || "$ARTT_ARCH" == "x86_64" ]] || artt_fail 'arquitetura não suportada.'
ARTT_SWIFTC="$(/usr/bin/xcrun --find swiftc 2>/dev/null)" || artt_fail 'instale as ferramentas Apple com xcode-select --install e execute novamente.'
[[ -x "$ARTT_SWIFTC" ]] || artt_fail 'o compilador Swift da Apple não está disponível.'
ARTT_SDK="$(/usr/bin/xcrun --sdk macosx --show-sdk-path 2>/dev/null)" || artt_fail 'o SDK macOS não está disponível. Atualize as ferramentas Apple.'

ARTT_SOURCE_DIR="$(cd -- "$(dirname -- "$0")" && pwd)"
ARTT_DESTINATION="$HOME/Applications/artt Corretor.app"
if /usr/bin/pgrep -x artt-corretor >/dev/null 2>&1; then
  artt_fail 'feche artt Corretor pelo menu artt → Sair antes de atualizar.'
fi
if [[ -e "$ARTT_DESTINATION" ]]; then
  ARTT_OLD_BUNDLE_ID="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$ARTT_DESTINATION/Contents/Info.plist" 2>/dev/null || true)"
  [[ "$ARTT_OLD_BUNDLE_ID" == 'com.artt.corretor' ]] || artt_fail 'já existe outro aplicativo com esse nome em ~/Applications; renomeie-o antes de instalar.'
fi

ARTT_BUILD_DIR="$(/usr/bin/mktemp -d "${TMPDIR:-/tmp}/artt-build.XXXXXX")"
trap '/bin/rm -rf -- "${ARTT_BUILD_DIR:?}"' EXIT
ARTT_APP="$ARTT_BUILD_DIR/artt Corretor.app"
/bin/mkdir -p "$ARTT_APP/Contents/MacOS" "$ARTT_APP/Contents/Resources" "$ARTT_BUILD_DIR/module-cache"
/bin/cp "$ARTT_SOURCE_DIR/Info.plist" "$ARTT_APP/Contents/Info.plist"
/usr/bin/plutil -lint "$ARTT_APP/Contents/Info.plist"
printf 'Compilando artt Corretor para %s…\n' "$ARTT_ARCH"
"$ARTT_SWIFTC" -swift-version 5 -O -sdk "$ARTT_SDK" -target "$ARTT_ARCH-apple-macos13.0" \
  -module-cache-path "$ARTT_BUILD_DIR/module-cache" \
  -framework Cocoa -framework Carbon -framework ApplicationServices \
  "$ARTT_SOURCE_DIR/Sources/LanguageEngine.swift" \
  "$ARTT_SOURCE_DIR/Sources/SystemHealth.swift" \
  "$ARTT_SOURCE_DIR/Sources/Accessibility.swift" \
  "$ARTT_SOURCE_DIR/Sources/AppDelegate.swift" \
  "$ARTT_SOURCE_DIR/Sources/main.swift" \
  -o "$ARTT_APP/Contents/MacOS/artt-corretor" || artt_fail 'a compilação falhou; consulte os erros acima.'
"$ARTT_SWIFTC" -swift-version 5 -sdk "$ARTT_SDK" -framework Cocoa \
  -module-cache-path "$ARTT_BUILD_DIR/module-cache" \
  "$ARTT_SOURCE_DIR/CreateIcon.swift" -o "$ARTT_BUILD_DIR/create-icon" \
  || artt_fail 'não foi possível compilar o gerador do ícone.'
"$ARTT_BUILD_DIR/create-icon" "$ARTT_BUILD_DIR/artt.iconset"
/usr/bin/iconutil -c icns "$ARTT_BUILD_DIR/artt.iconset" -o "$ARTT_APP/Contents/Resources/artt.icns"
# Hardened runtime: other processes cannot inject code into the app (and borrow its
# Accessibility permission) through DYLD_INSERT_LIBRARIES.
/usr/bin/codesign --force --options runtime --sign - --identifier com.artt.corretor "$ARTT_APP"
/usr/bin/codesign --verify --strict "$ARTT_APP"
/bin/mkdir -p "$HOME/Applications"
if [[ -e "$ARTT_DESTINATION" ]]; then
  /bin/mkdir -p "$HOME/Library/Application Support/artt/backups"
  ARTT_BACKUP="$HOME/Library/Application Support/artt/backups/artt Corretor-$(/bin/date +%Y%m%d-%H%M%S).app"
  [[ ! -e "$ARTT_BACKUP" ]] || artt_fail 'já existe um backup desta atualização; aguarde um segundo e tente novamente.'
  /bin/mv "$ARTT_DESTINATION" "$ARTT_BACKUP"
  printf 'Versão anterior preservada em: %s\n' "$ARTT_BACKUP"
fi
/usr/bin/ditto "$ARTT_APP" "$ARTT_DESTINATION"
ARTT_LSREGISTER='/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister'
if [[ -x "$ARTT_LSREGISTER" ]]; then "$ARTT_LSREGISTER" -f "$ARTT_DESTINATION"; fi
printf '\nApp instalado em: %s\n' "$ARTT_DESTINATION"
printf 'Instale também o motor: engine/Instalar-Motor.command\n'
printf 'Abra o app e habilite Acessibilidade para capturar seleções com Control + Option + R.\n'
if [[ "$ARTT_NONINTERACTIVE" -eq 0 ]]; then
  /usr/bin/open "$ARTT_DESTINATION"
  if [[ -t 0 ]]; then read -r -p 'Pressione Enter para fechar… ' _artt_reply; fi
fi
