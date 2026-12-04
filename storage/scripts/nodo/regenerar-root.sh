#!/bin/bash
# Regenera un token root TEMPORAL de Vault a partir de los fragmentos de desellado (quórum 2 de 3),
# lo usa para emitir un token de operador huérfano (no depende del root) y lo revoca al terminar.
# Es el procedimiento documentado para cuando no existe ningún token root (se revoca tras el arranque).
#   sudo ./regenerar-root.sh <archivo_fragmentos>   (un fragmento por línea, 0600; se destruye)
# Imprime en la salida estándar SOLO el token de operador.
set -euo pipefail
export VAULT_ADDR=https://127.0.0.1:8200 VAULT_CACERT=/etc/logiandes/ca.crt
FRAG=$1
vault operator generate-root -cancel >/dev/null 2>&1 || true
INIT=$(vault operator generate-root -init -format=json)
NONCE=$(echo "$INIT" | jq -r .nonce); OTP=$(echo "$INIT" | jq -r .otp)
echo "generate-root iniciado (requiere $(echo "$INIT" | jq -r .required) fragmentos)" >&2
ENC=""
while read -r k; do
  [ -z "$k" ] && continue
  R=$(echo "$k" | vault operator generate-root -nonce="$NONCE" -format=json -)
  echo "  fragmento aportado: progreso $(echo "$R" | jq -r .progress)/$(echo "$R" | jq -r .required)" >&2
  ENC=$(echo "$R" | jq -r '.encoded_token // .encoded_root_token // empty')
done < "$FRAG"
shred -u "$FRAG"
VAULT_TOKEN=$(vault operator generate-root -decode="$ENC" -otp="$OTP" -format=json | jq -r .token)
export VAULT_TOKEN
echo "token root temporal regenerado" >&2
# token de operador HUÉRFANO: no se revoca al revocar el root
vault token create -orphan -policy=operador -ttl=24h -renewable=true -display-name=operador -field=token
vault token revoke -self >/dev/null
echo "token root temporal revocado" >&2
