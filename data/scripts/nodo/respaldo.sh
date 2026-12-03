#!/bin/bash
# Respaldo programado con pgBackRest (lo lanzan los timers de systemd en los tres miembros).
# Solo actúa el primario vigente: así el respaldo sigue al líder tras una conmutación.
#   respaldo.sh <full|diff|incr>
set -euo pipefail
TIPO=${1:-diff}
EN_RECUPERACION=$(psql -h /var/run/postgresql -U postgres -d postgres -Atc "select pg_is_in_recovery()" 2>/dev/null || echo "sin-conexion")
if [ "$EN_RECUPERACION" != "f" ]; then
  echo "$(hostname): no es el primario ($EN_RECUPERACION); no se respalda"
  exit 0
fi
echo "$(hostname): primario; respaldo $TIPO"
pgbackrest --stanza=logiandes --type="$TIPO" backup
pgbackrest --stanza=logiandes info
