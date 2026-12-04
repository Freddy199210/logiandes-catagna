#!/bin/bash
# Configura Vault y arranca KES en el nodo de claves (se ejecuta una vez, como root, ya desellado):
#   - motor KV v1 en kv/ (KES guarda ahí las claves KMS) y motor transit con la clave raíz kes-raiz
#     (no exportable): cada clave KMS se guarda cifrada con ella;
#   - AppRole "kes" con la política mínima storage/vault/politica-kes.hcl;
#   - auditoría de Vault en archivo;
#   - política "operador" (consulta y rotación de kes-raiz, sin leer secretos) y un token de operador;
#   - KES: identidad de MinIO (hash de su certificado cliente) y credenciales AppRole escritas en
#     /etc/kes/config.yml (0600 kes). Las credenciales nunca salen del nodo.
#   sudo ./configurar-vault-kes.sh <archivo_token_root>
# Imprime en la salida estándar SOLO el token de operador (lo guarda el operador fuera del repositorio).
set -euo pipefail
export VAULT_ADDR=https://127.0.0.1:8200 VAULT_CACERT=/etc/logiandes/ca.crt
VAULT_TOKEN=$(cat "$1"); export VAULT_TOKEN
v() { vault "$@" >&2; }

vault secrets list -format=json | jq -e '."kv/"' >/dev/null 2>&1 || v secrets enable -path=kv -version=1 kv
vault secrets list -format=json | jq -e '."transit/"' >/dev/null 2>&1 || v secrets enable transit
vault read transit/keys/kes-raiz >/dev/null 2>&1 || v write -f transit/keys/kes-raiz type=aes256-gcm96 exportable=false
vault auth list -format=json | jq -e '."approle/"' >/dev/null 2>&1 || v auth enable approle
install -d -o vault -g vault -m 0750 /var/log/vault
vault audit list -format=json 2>/dev/null | jq -e '."file/"' >/dev/null 2>&1 || v audit enable file file_path=/var/log/vault/audit.log
v policy write kes /etc/vault.d/politica-kes.hcl
v write auth/approle/role/kes token_policies=kes token_ttl=1h token_max_ttl=4h secret_id_num_uses=0 secret_id_ttl=0
cat > /etc/vault.d/politica-operador.hcl <<'EOF'
# Operador: ve el estado y el inventario de claves, rota la clave raíz de KES; no lee secretos.
path "sys/seal-status"            { capabilities = ["read"] }
path "kv/kes"                     { capabilities = ["list"] }
path "kv/kes/*"                   { capabilities = ["list"] }
path "transit/keys/kes-raiz"      { capabilities = ["read"] }
path "transit/keys/kes-raiz/rotate" { capabilities = ["update"] }
path "sys/audit"                  { capabilities = ["read", "sudo"] }
EOF
v policy write operador /etc/vault.d/politica-operador.hcl

ROLE_ID=$(vault read -field=role_id auth/approle/role/kes/role-id)
SECRET_ID=$(vault write -f -field=secret_id auth/approle/role/kes/secret-id)
IDENTIDAD=$(/usr/local/bin/kes identity of /etc/kes/tls/minio-cliente.crt | tr -d '[:space:]')
umask 077
sed -e "s/__IDENTIDAD_MINIO__/$IDENTIDAD/" -e "s/__ROLE_ID__/$ROLE_ID/" -e "s/__SECRET_ID__/$SECRET_ID/" \
  /etc/kes/config.yml.plantilla > /etc/kes/config.yml
chown kes:kes /etc/kes/config.yml && chmod 0600 /etc/kes/config.yml
unset ROLE_ID SECRET_ID
echo "identidad de MinIO ante KES: $IDENTIDAD" >&2
systemctl restart kes.service
sleep 3
systemctl is-active kes.service >&2

# Token de operador HUÉRFANO (24 h, renovable): si fuera hijo del root, se revocaría con él
# (el token root se revoca después, en desplegar-almacen.ps1)
vault token create -orphan -policy=operador -ttl=24h -renewable=true -display-name=operador -field=token
