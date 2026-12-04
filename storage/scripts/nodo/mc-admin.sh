#!/bin/bash
# Ejecuta comandos mc con el alias "local" del administrador de MinIO, sin exponer la contraseña en la
# línea de órdenes ni en el historial: la lee de /etc/minio/secretos.env (0600). Solo root.
#   sudo mc-admin 'mc admin info local'
set -euo pipefail
set -a; source /etc/minio/secretos.env; set +a
export MC_CONFIG_DIR=/root/.mc
install -d -m 0700 "$MC_CONFIG_DIR/certs/CAs" && cp -u /etc/logiandes/ca.crt "$MC_CONFIG_DIR/certs/CAs/"
mc alias set local https://localhost:9000 "$MINIO_ROOT_USER" "$MINIO_ROOT_PASSWORD" --api s3v4 >/dev/null
unset MINIO_ROOT_PASSWORD MINIO_ROOT_USER
exec bash -c "$*"
