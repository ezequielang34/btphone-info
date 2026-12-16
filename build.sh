#!/bin/bash
# Compila o BTPhone Info e monta "build/BTPhone Info.app".
#
#   ./build.sh         uso local (release). Assinatura presa só ao identificador,
#                      para o macOS não pedir as permissões de novo a cada build.
#   ./build.sh debug   inclui os modos de diagnóstico (--dump-cc, --test-mode, --test-popup).
#   ./build.sh dist    versão para distribuir: binário universal (Apple Silicon + Intel),
#                      hardened runtime, assinatura presa ao binário exato e
#                      "build/BTPhone-Info-<versão>.zip" pronto para a release.
#
# O código-fonte e o identificador do bundle mantêm o nome interno FoneGlass,
# para não perder a permissão de Bluetooth já concedida.
set -euo pipefail
cd "$(dirname "$0")"

MODE="${1:-release}"
case "$MODE" in
    release) SWIFT_ARGS=(-c release) ;;
    debug)   SWIFT_ARGS=(-c debug) ;;
    dist)    SWIFT_ARGS=(-c release --arch arm64 --arch x86_64) ;;
    *) echo "uso: ./build.sh [release|debug|dist]"; exit 1 ;;
esac

swift build "${SWIFT_ARGS[@]}"
BIN="$(swift build "${SWIFT_ARGS[@]}" --show-bin-path)/FoneGlass"

[ -f Resources/AppIcon.icns ] || swift Scripts/make_icon.swift Resources

APP="build/BTPhone Info.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/BTPhone Info"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
# Pastas de idioma: avisam ao macOS quais idiomas o app tem, para os menus do sistema.
for lang in pt-BR en es; do mkdir -p "$APP/Contents/Resources/$lang.lproj"; done

BUNDLE_ID="app.foneglass.FoneGlass"
if [ "$MODE" = "dist" ]; then
    # Requisito designado padrão (hash do binário): as permissões de Bluetooth e
    # Acessibilidade ficam presas a este binário exato e nenhum outro app com o
    # mesmo identificador consegue herdá-las.
    codesign --force --sign - --identifier "$BUNDLE_ID" --options runtime --timestamp=none "$APP"
    codesign --verify --strict "$APP"
    VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info.plist)"
    ZIP="build/BTPhone-Info-$VERSION.zip"
    rm -f "$ZIP"
    ditto -c -k --keepParent --norsrc --noextattr "$APP" "$ZIP"
    shasum -a 256 "$ZIP"
    echo "Pronto: $(pwd)/$ZIP"
else
    # Requisito designado fixo (só o identificador). Sem isso o requisito vira o
    # hash do binário, que muda a cada build, e o macOS pede as permissões de novo.
    codesign --force --sign - --identifier "$BUNDLE_ID" \
        -r="designated => identifier \"$BUNDLE_ID\"" "$APP"
    echo "Pronto: $(pwd)/$APP"
fi
