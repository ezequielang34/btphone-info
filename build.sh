#!/bin/bash
# Compila o BTPhone Info e monta "build/BTPhone Info.app"
# (o código-fonte e o identificador do bundle mantêm o nome interno FoneGlass,
# para não perder a permissão de Bluetooth já concedida)
set -euo pipefail
cd "$(dirname "$0")"

swift build -c release
BIN="$(swift build -c release --show-bin-path)/FoneGlass"

[ -f Resources/AppIcon.icns ] || swift Scripts/make_icon.swift Resources

APP="build/BTPhone Info.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/BTPhone Info"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
# Pastas de idioma: avisam ao macOS quais idiomas o app tem, para os menus do sistema.
for lang in pt-BR en es; do mkdir -p "$APP/Contents/Resources/$lang.lproj"; done

# Assinatura ad-hoc com requisito designado fixo (só o identificador).
# Sem isso o requisito vira o hash do binário, que muda a cada build, e o
# macOS esquece a permissão de Bluetooth e pede de novo toda vez.
BUNDLE_ID="app.foneglass.FoneGlass"
codesign --force --sign - --identifier "$BUNDLE_ID" \
    -r="designated => identifier \"$BUNDLE_ID\"" "$APP"
echo "Pronto: $(pwd)/$APP"
