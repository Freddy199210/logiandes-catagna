#!/usr/bin/env bash
# Monitor de disponibilidad: consulta el balanceador cada segundo y registra
# hora, código HTTP de /healthz, tiempo de respuesta y nodo que atiende.
# Uso: LB=<dns-del-balanceador> ./monitor.sh [archivo.log]
set -u
LB="${LB:?Defina LB con el DNS del balanceador}"
LOG="${1:-evidencia-failover.log}"

while true; do
  printf '%s ' "$(date +%T)"
  curl -s -m 2 -o /dev/null -w '%{http_code} %{time_total}s ' "http://$LB/healthz"
  curl -s -m 2 "http://$LB/" | grep -o 'nodo-[a-z0-9-]*' || echo 'sin-respuesta'
  sleep 1
done | tee "$LOG"
