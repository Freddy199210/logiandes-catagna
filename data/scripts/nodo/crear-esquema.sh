#!/bin/bash
# Crea el rol app, la base pedidos y las tablas de prueba en el primario, inicializa el stanza de
# pgBackRest y toma el respaldo completo inicial. Se ejecuta una vez, en el líder, como root:
#   sudo /opt/logiandes/crear-esquema.sh /tmp/01-esquema.sql
set -euo pipefail
SQL=$1
cd /tmp
sudo -u postgres psql -v ON_ERROR_STOP=1 -f "$SQL"
# Contraseña de app desde el archivo de secretos (no aparece en la línea de órdenes ni en el historial)
sudo -u postgres psql -v ON_ERROR_STOP=1 -q <<SQL
\set clave \`cat /etc/logiandes/app.pass\`
ALTER ROLE app PASSWORD :'clave';
SQL
sudo -u postgres pgbackrest --stanza=logiandes stanza-create
sudo -u postgres pgbackrest --stanza=logiandes check
sudo -u postgres pgbackrest --stanza=logiandes --type=full backup
sudo -u postgres pgbackrest --stanza=logiandes info
