#!/bin/bash
# Configura el almacenamiento de objetos de LogiAndes (se ejecuta una vez, como root, en minio1):
#   claves KMS por dominio, buckets con versionado, cuotas, cifrado por defecto (SSE-KMS), ciclo de
#   vida, políticas por servicio y una cuenta por servicio.
#   sudo ./configurar-buckets.sh <dir_politicas> <archivo_cuentas>
# <archivo_cuentas>: una línea "usuario clave" por cuenta (viene de Parameter Store, 0600, se borra).
set -euo pipefail
POL=$1; CUENTAS=$2
set -a; source /etc/minio/secretos.env; set +a
export MC_CONFIG_DIR=/root/.mc
install -d -m 0700 "$MC_CONFIG_DIR/certs/CAs" && cp /etc/logiandes/ca.crt "$MC_CONFIG_DIR/certs/CAs/"
mc alias set logiandes https://localhost:9000 "$MINIO_ROOT_USER" "$MINIO_ROOT_PASSWORD" --api s3v4 >/dev/null
unset MINIO_ROOT_PASSWORD

echo "== Claves KMS por dominio (KES -> Vault)"
for k in clave-documentos clave-evidencias clave-respaldos; do
  mc admin kms key create logiandes "$k" 2>&1 || echo "  ($k ya existía)"
done
mc admin kms key list logiandes

echo "== Buckets, versionado, cuotas y cifrado por defecto"
mc mb --ignore-existing logiandes/pg-backups logiandes/documentos logiandes/evidencias
mc version enable logiandes/pg-backups
mc version enable logiandes/documentos
mc quota set logiandes/pg-backups --size 8GiB
mc quota set logiandes/documentos --size 4GiB
mc quota set logiandes/evidencias --size 4GiB
mc encrypt set sse-kms clave-respaldos logiandes/pg-backups
mc encrypt set sse-kms clave-documentos logiandes/documentos
mc encrypt set sse-kms clave-evidencias logiandes/evidencias
# pgBackRest "borra" respaldos expirados; con versionado eso deja versiones no actuales: expiran a 7 días
mc ilm rule add logiandes/pg-backups --noncurrent-expire-days 7 2>&1 || true

echo "== Políticas y cuentas de servicio (una por servicio)"
for f in "$POL"/*.json; do
  mc admin policy create logiandes "$(basename "$f" .json)" "$f"
done
while read -r usuario clave; do
  [ -z "$usuario" ] && continue
  mc admin user add logiandes "$usuario" "$clave" >/dev/null
  mc admin policy attach logiandes "$usuario" --user "$usuario" 2>&1 | grep -v 'already' || true
  echo "  cuenta $usuario -> política $usuario"
done < "$CUENTAS"
shred -u "$CUENTAS"

echo "== Resumen"
for b in pg-backups documentos evidencias; do
  echo "-- $b"; mc version info "logiandes/$b"; mc quota info "logiandes/$b"; mc encrypt info "logiandes/$b"
done
mc ilm rule ls logiandes/pg-backups
mc admin user list logiandes
