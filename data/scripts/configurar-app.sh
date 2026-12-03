#!/bin/bash
# Prepara un nodo de aplicación como cliente de la capa de datos (se ejecuta como root, una vez,
# mientras dura la salida temporal): HAProxy local con los puntos de acceso rw/ro, cliente psql,
# psycopg para el generador de carga y la CA del clúster para sslmode=verify-full.
#   sudo ./configurar-app.sh /tmp/logiandes
set -euo pipefail
ORIGEN=$1
export DEBIAN_FRONTEND=noninteractive
for i in $(seq 1 60); do curl -fsS -m 5 -o /dev/null http://archive.ubuntu.com/ubuntu/ && break; sleep 5; done
apt-get update
apt-get install -y haproxy postgresql-client python3-psycopg
install -d -m 0755 /etc/logiandes
install -m 0644 "$ORIGEN/ca.crt" /etc/logiandes/ca.crt
install -m 0644 "$ORIGEN/haproxy.cfg" /etc/haproxy/haproxy.cfg
haproxy -c -f /etc/haproxy/haproxy.cfg
systemctl enable haproxy
systemctl restart haproxy
install -d -o deploy -g deploy -m 0750 /home/deploy/logiandes /home/deploy/corridas
install -o deploy -g deploy -m 0644 "$ORIGEN"/*.py /home/deploy/logiandes/
echo "nodo de aplicación listo: $(haproxy -v | head -1); $(psql --version)"
