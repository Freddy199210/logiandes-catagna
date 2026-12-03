#!/bin/bash
# Restauración a un punto en el tiempo en el nodo AISLADO pg-restauracion (Tarea 3, Paso 4).
#   sudo ./pitr-restaurar.sh "2026-12-03 15:04:05.123456+00"
# Restaura con pgBackRest el respaldo adecuado más el WAL hasta el instante indicado (exclusivo),
# arranca PostgreSQL solo en localhost, sin TLS de clúster y SIN archivado (no debe escribir en el
# repositorio; además su rol de IAM es de solo lectura), y espera a que termine la recuperación.
set -euo pipefail
OBJETIVO=$1
PGV=17
DATA=/var/lib/postgresql/$PGV/pedidos
BIN=/usr/lib/postgresql/$PGV/bin
LOG=/var/log/postgresql/restaurada.log
ahora() { date +%s.%N; }

if [ -f "$DATA/postmaster.pid" ]; then sudo -u postgres $BIN/pg_ctl -D "$DATA" -m immediate stop || true; fi
rm -rf "$DATA"
install -d -o postgres -g postgres -m 0700 "$DATA"
install -d -o postgres -g postgres -m 0755 /var/log/postgresql

T_INICIO=$(ahora)
sudo -u postgres pgbackrest --stanza=logiandes --type=time "--target=$OBJETIVO" --target-exclusive \
  --target-action=promote --log-level-console=info restore
T_COPIA=$(ahora)

cat > /etc/logiandes/pg_hba_restauracion.conf <<'EOF'
local all postgres peer
EOF
chmod 0644 /etc/logiandes/pg_hba_restauracion.conf
cat >> "$DATA/postgresql.auto.conf" <<'EOF'
# --- Entorno aislado de restauración (Tarea 3) ---
listen_addresses = 'localhost'
ssl = off
archive_mode = off
synchronous_standby_names = ''
hba_file = '/etc/logiandes/pg_hba_restauracion.conf'
cluster_name = 'pedidos-restaurada'
EOF
chown postgres:postgres "$DATA/postgresql.auto.conf"

sudo -u postgres $BIN/pg_ctl -D "$DATA" -l "$LOG" -t 3600 start
until [ "$(sudo -u postgres psql -h /var/run/postgresql -Atc 'select pg_is_in_recovery()' 2>/dev/null)" = "f" ]; do sleep 0.5; done
T_FIN=$(ahora)

echo "T_INICIO=$T_INICIO"
echo "T_COPIA=$T_COPIA"
echo "T_FIN=$T_FIN"
echo "TAMANO_DATOS=$(du -sb "$DATA" | cut -f1)"
sudo -u postgres psql -h /var/run/postgresql -Atc "select 'timeline', timeline_id from pg_control_checkpoint()"
grep -E "starting point-in-time recovery|recovery stopping|last completed transaction|selected new timeline|archive recovery complete|redo done" "$LOG" || true
