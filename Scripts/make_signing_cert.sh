#!/bin/bash
# Cria, uma única vez, o certificado de assinatura "BTPhone Info Local Signing" nas
# Chaves (login). Com ele, o build.sh assina todo build com a mesma identidade e o
# macOS mantém as permissões do app depois de cada atualização.
#
# É um certificado autoassinado, só para assinar código: não vale para mais nada e
# não precisa ser marcado como confiável. Válido por 10 anos.
# Guarde um backup (Acesso às Chaves › Exportar, em .p12): se ele se perder, as
# próximas versões assinadas com um certificado novo pedem as permissões uma vez.
set -euo pipefail

NAME="BTPhone Info Local Signing"
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"

if security find-certificate -c "$NAME" "$KEYCHAIN" >/dev/null 2>&1; then
    echo "O certificado \"$NAME\" já existe nas Chaves."
    exit 0
fi

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

cat > "$TMP/cert.cnf" <<EOF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $NAME
[ext]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
subjectKeyIdentifier = hash
EOF

/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -sha256 \
    -keyout "$TMP/key.pem" -out "$TMP/cert.pem" -config "$TMP/cert.cnf" 2>/dev/null

# Senha só para o arquivo temporário de importação; a chave fica protegida pelas Chaves.
PASS="$(/usr/bin/openssl rand -hex 16)"
/usr/bin/openssl pkcs12 -export -inkey "$TMP/key.pem" -in "$TMP/cert.pem" \
    -name "$NAME" -out "$TMP/identity.p12" -passout "pass:$PASS"

# -T: o codesign pode usar a chave sem perguntar a cada build.
security import "$TMP/identity.p12" -k "$KEYCHAIN" -P "$PASS" -T /usr/bin/codesign >/dev/null

security find-certificate -c "$NAME" -Z "$KEYCHAIN" | awk '/SHA-1/ {print "Criado: \"'"$NAME"'\", SHA-1 " $3}'
