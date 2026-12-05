#!/bin/bash
set -euo pipefail
package_dir="$(cd "$(dirname "$0")" && pwd)"

echo "artt • Corretor de Português"
echo "Este instalador cria o aplicativo no seu Mac e instala o motor local."
echo "Requisitos: macOS 13+, ferramentas de linha de comando da Apple e Java 17+."

if [ "$(uname -s)" != "Darwin" ]; then
  echo "Execute este arquivo no macOS. A extensão está na pasta extension."
  exit 1
fi
if [ "$(id -u)" = "0" ]; then
  echo "Abra este instalador na sua conta normal do Mac, sem sudo."
  exit 1
fi

# Build first: no engine download occurs if the Apple toolchain is missing.
/bin/bash "$package_dir/macos/Instalar-App.command" --noninteractive
/bin/bash "$package_dir/engine/install.sh"

echo ""
echo "Aplicativo e motor preparados. A extensão precisa ser carregada no navegador."
echo "Abra chrome://extensions, ative o Modo do desenvolvedor e escolha Carregar sem compactação."
echo "Selecione a pasta extension deste pacote. Consulte README.md."

if [ -d "$HOME/Applications/artt Corretor.app" ]; then
  /usr/bin/open "$HOME/Applications/artt Corretor.app"
fi
