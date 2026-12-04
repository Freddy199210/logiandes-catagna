#!/bin/bash
# Restauración de prueba desde el repo2 (MinIO) en el nodo aislado pg-restauracion: último respaldo
# hasta el punto consistente (--type=immediate), PostgreSQL solo en localhost y sin archivado.
#   sudo ./restaurar-repo2.sh
set -euo pipefail
PGV=17
DATA=/var/lib/postgresql/$PGV/pedidos
BIN=/usr/lib/postgresql/$PGV/bin
LOG=/var/log/postgresql/restaurada-repo2.log
if [ -f "$DATA/postmaster.pid" ]; then sudo -u postgres $BIN/pg_ctl -D "$DATA" -m immediate stop || true; fi
rm -rf "$DATA"; install -d -o postgres -g postgres -m 0700 "$DATA"; install -d -o postgres -g postgres -m 0755 /var/log/postgresql
T0=$(date +%s.%N)
sudo -u postgres pgbackrest --stanza=logiandes --repo=2 --type=immediate --target-action=promote --log-level-console=info restore 2>&1 \
  | grep -E 'restore backup set|restore size|completed|ERROR'
cat > /etc/logiandes/pg_hba_restauracion.conf <<'EOF'
local all postgres peer
EOF
cat >> "$DATA/postgresql.auto.conf" <<'EOF'
listen_addresses = 'localhost'
ssl = off
archive_mode = off
synchronous_standby_names = ''
hba_file = '/etc/logiandes/pg_hba_restauracion.conf'
cluster_name = 'pedidos-restaurada-repo2'
EOF
chown postgres:postgres "$DATA/postgresql.auto.conf"
sudo -u postgres $BIN/pg_ctl -D "$DATA" -l "$LOG" -t 3600 start >/dev/null
until [ "$(sudo -u postgres psql -h /var/run/postgresql -Atc 'select pg_is_in_recovery()' 2>/dev/null)" = "f" ]; do sleep 0.5; done
T1=$(date +%s.%N)
echo "tiempo de restauración desde MinIO: $(awk "BEGIN{printf \"%.1f\", $T1 - $T0}") s"
grep -E "recovery stopping|consistent recovery|archive recovery complete" "$LOG" || true
