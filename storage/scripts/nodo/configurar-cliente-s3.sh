#!/bin/bash
# Prepara un nodo como cliente del almacenamiento de objetos (como root):
#   app   : añade el listener s3 al HAProxy existente, instala mc (verificado con SHA-256) y crea un
#           alias de mc por cuenta de servicio para el usuario deploy (credenciales 0600).
#   datos : HAProxy solo con el listener s3 (lo usa pgBackRest para el repo2).
#   sudo ./configurar-cliente-s3.sh <app|datos> <dir> [archivo_cuentas]
set -euo pipefail
ROL=$1; DIR=$2; CUENTAS=${3:-}
MC_VERSION=RELEASE.2025-08-13T08-35-41Z

if [ "$ROL" = "app" ]; then
  grep -q '^listen s3' /etc/haproxy/haproxy.cfg || { echo; cat "$DIR/s3.cfg"; } >> /etc/haproxy/haproxy.cfg
else
  cat > /etc/haproxy/haproxy.cfg <<'EOF'
global
    log /dev/log local0
    maxconn 200
    user haproxy
    group haproxy
    daemon

defaults
    log     global
    mode    tcp
    retries 2
    timeout connect 3s
    timeout client  10m
    timeout server  10m
    timeout check   2s

EOF
  cat "$DIR/s3.cfg" >> /etc/haproxy/haproxy.cfg
fi
haproxy -c -f /etc/haproxy/haproxy.cfg
systemctl enable haproxy >/dev/null 2>&1
systemctl restart haproxy

if [ "$ROL" = "app" ]; then
  if [ ! -x /usr/local/bin/mc ]; then
    B=https://github.com/minio/mc/releases/download/$MC_VERSION
    SUMA=$(curl -fsSL "$B/mc.linux-amd64.$MC_VERSION.sha256sum" | awk '{print $1}')
    curl -fsSL --retry 5 -o /usr/local/bin/mc "$B/mc.linux-amd64.$MC_VERSION"
    echo "$SUMA  /usr/local/bin/mc" | sha256sum -c -
    chmod 0755 /usr/local/bin/mc
  fi
  if [ -n "$CUENTAS" ]; then
    sudo -u deploy bash -c "install -d -m 0700 ~/.mc ~/.mc/certs ~/.mc/certs/CAs && cp /etc/logiandes/ca.crt ~/.mc/certs/CAs/"
    while read -r usuario clave; do
      [ -z "$usuario" ] && continue
      sudo -u deploy /usr/local/bin/mc alias set "$usuario" https://localhost:9000 "$usuario" "$clave" --api s3v4 >/dev/null
      echo "alias de mc: $usuario"
    done < "$CUENTAS"
    shred -u "$CUENTAS"
  fi
fi
echo "cliente S3 listo ($ROL): $(haproxy -v | head -1)"
