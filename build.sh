#!/bin/bash
# Compila o BTPhone Info e monta "build/BTPhone Info.app".
#
#   ./build.sh         uso local (release, só a arquitetura deste Mac).
#   ./build.sh debug   inclui os modos de diagnóstico (--dump-cc, --test-mode, --test-popup).
#   ./build.sh dist    versão para distribuir: binário universal (Apple Silicon + Intel)
#                      e "build/BTPhone-Info-<versão>.zip" pronto para a release.
#
# Assinatura (sempre com hardened runtime):
# - Se as Chaves tiverem o certificado "BTPhone Info Local Signing" (local, debug
#   e dist), assina com ele. O requisito fica "identificador + este certificado":
#   as permissões (Bluetooth, Acessibilidade, Gravação de Áudio do Sistema,
#   Movimento) valem para todo build novo e toda atualização, e nenhum outro app
#   consegue herdá-las sem a chave privada, que só existe aqui. Crie-o uma vez com
#   Scripts/make_signing_cert.sh e guarde um backup: sem ele, as próximas versões
#   voltariam a pedir as permissões uma vez.
# - Sem o certificado: assinatura ad-hoc padrão, presa ao binário exato (o macOS
#   pede as permissões de novo a cada build novo).
#
# O código-fonte e o identificador do bundle mantêm o nome interno FoneGlass.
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

# Ponte da mídia em reprodução (pop-up "Tocando agora"); veja Helpers/NowPlayingBridge.m.
ARCHS=(-arch "$(uname -m)")
[ "$MODE" = "dist" ] && ARCHS=(-arch arm64 -arch x86_64)
mkdir -p "$APP/Contents/Frameworks"
clang -dynamiclib -fobjc-arc -O2 "${ARCHS[@]}" -mmacosx-version-min=14.0 -framework Foundation \
    Helpers/NowPlayingBridge.m -o "$APP/Contents/Frameworks/NowPlayingBridge.dylib"

BUNDLE_ID="app.foneglass.FoneGlass"
CERT_NAME="BTPhone Info Local Signing"
IDENTITY="-"
CERT_SHA1="$(security find-certificate -c "$CERT_NAME" -Z 2>/dev/null | awk '/SHA-1/ {print $3}' | head -1)"
[ -n "$CERT_SHA1" ] && IDENTITY="$CERT_SHA1"
codesign --force --sign "$IDENTITY" --timestamp=none "$APP/Contents/Frameworks/NowPlayingBridge.dylib"
codesign --force --sign "$IDENTITY" --identifier "$BUNDLE_ID" --options runtime --timestamp=none "$APP"
if [ "$IDENTITY" = "-" ]; then echo "Assinatura: ad-hoc"; else echo "Assinatura: $CERT_NAME"; fi
codesign --verify --strict "$APP"

if [ "$MODE" = "dist" ]; then
    VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info.plist)"
    ZIP="build/BTPhone-Info-$VERSION.zip"
    rm -f "$ZIP"
    ditto -c -k --keepParent --norsrc --noextattr "$APP" "$ZIP"
    shasum -a 256 "$ZIP"
    echo "Pronto: $(pwd)/$ZIP"
else
    echo "Pronto: $(pwd)/$APP"
fi
