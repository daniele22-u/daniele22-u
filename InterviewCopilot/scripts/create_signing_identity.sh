#!/usr/bin/env bash
# Crea (una sola volta) un certificato di firma locale "Interview Copilot Dev" nel
# portachiavi di login. Con una firma stabile macOS riconosce l'app come la stessa
# anche dopo ogni ricompilazione, quindi i permessi (registrazione schermo, microfono)
# restano validi. Con la firma ad-hoc invece ogni build e' un'app "nuova".
#
# Il certificato e' valido solo su questo Mac e serve solo per firmare la tua copia.
set -euo pipefail

NAME="Interview Copilot Dev"
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"

if security find-identity -v -p codesigning | grep -q "$NAME"; then
  echo "Il certificato \"$NAME\" esiste già. Niente da fare."
  exit 0
fi

# Si usa l'openssl di sistema (LibreSSL): quello di conda/Homebrew crea file .p12
# che il portachiavi di macOS non riesce a importare.
OPENSSL=/usr/bin/openssl
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

cat > "$TMP/cert.cnf" <<CNF
[ req ]
distinguished_name = dn
x509_extensions = ext
prompt = no
[ dn ]
CN = $NAME
[ ext ]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
CNF

echo "==> Creazione del certificato"
"$OPENSSL" req -x509 -newkey rsa:2048 -nodes -days 3650 \
  -keyout "$TMP/key.pem" -out "$TMP/cert.pem" -config "$TMP/cert.cnf" >/dev/null 2>&1
"$OPENSSL" pkcs12 -export -inkey "$TMP/key.pem" -in "$TMP/cert.pem" \
  -name "$NAME" -out "$TMP/identity.p12" -passout pass:interviewcopilot

echo "==> Importazione nel portachiavi di login"
security import "$TMP/identity.p12" -k "$KEYCHAIN" -P interviewcopilot -T /usr/bin/codesign >/dev/null

echo "==> Autorizzazione del certificato per la firma del codice (macOS chiederà la password)"
security add-trusted-cert -r trustRoot -p codeSign -k "$KEYCHAIN" "$TMP/cert.pem"

if security find-identity -v -p codesigning | grep -q "$NAME"; then
  echo ""
  echo "Fatto. Ora ricompila con ./scripts/build_app.sh: userà automaticamente \"$NAME\"."
else
  echo "Il certificato è stato importato ma non risulta valido per la firma." >&2
  echo "Apri Accesso Portachiavi, cerca \"$NAME\" e in Fiducia imposta \"Firma codice\" su \"Fidati sempre\"." >&2
  exit 1
fi
