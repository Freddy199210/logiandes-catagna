#!/bin/bash
# Aprovisiona un nodo de la capa de datos de LogiAndes (lo ejecuta cloud-init en el primer arranque).
#   instalar-nodo.sh <miembro|restauracion> <nodo> <prefijo_ssm> <region>
# 1) espera la salida temporal (NAT en el bastión), 2) instala PostgreSQL 17, Patroni, pgBackRest
# y etcd desde los repositorios oficiales (PGDG y Ubuntu), 3) obtiene los secretos de Parameter
# Store y 4) arranca etcd y Patroni. Idempotente: puede volver a ejecutarse.
set -euo pipefail
ROL=$1; NODO=$2; PREFIJO=$3; REGION=$4
VERSION_PG=17
exec > >(tee -a /var/log/logiandes-instalar.log) 2>&1
log() { echo "$(date -u +%FT%TZ) [$NODO] $*"; }

log "inicio (rol $ROL)"

# Memoria de intercambio: t3.micro tiene 1 GiB
if [ ! -f /swapfile ]; then
  fallocate -l 1G /swapfile && chmod 600 /swapfile && mkswap /swapfile && swapon /swapfile
  echo '/swapfile none swap sw 0 0' >> /etc/fstab
fi

# Esperar la salida temporal a Internet (ruta 0.0.0.0/0 hacia el bastión mientras dure el aprovisionamiento)
for i in $(seq 1 120); do
  if curl -fsS -m 5 -o /dev/null https://apt.postgresql.org/pub/repos/apt/; then break; fi
  log "sin salida a Internet todavía (intento $i)"; sleep 10
done

# No crear el clúster por defecto del paquete ni arrancar servicios durante la instalación
mkdir -p /etc/postgresql-common/createcluster.d
echo 'create_main_cluster = false' > /etc/postgresql-common/createcluster.d/00-logiandes.conf
printf '#!/bin/sh\nexit 101\n' > /usr/sbin/policy-rc.d && chmod +x /usr/sbin/policy-rc.d

export DEBIAN_FRONTEND=noninteractive
apt_r() { for i in 1 2 3 4 5 6; do apt-get -o Dpkg::Options::=--force-confold "$@" && return 0; sleep 15; done; return 1; }
apt_r update
apt_r install -y postgresql-common ca-certificates curl gnupg
/usr/share/postgresql-common/pgdg/apt.postgresql.org.sh -y
# haproxy: punto de acceso local al almacenamiento de objetos MinIO (Tarea 4), se configura después
PAQUETES="postgresql-$VERSION_PG pgbackrest python3-boto3 haproxy"
if [ "$ROL" = "miembro" ]; then PAQUETES="$PAQUETES patroni etcd-server etcd-client"; fi
apt_r install -y $PAQUETES
rm -f /usr/sbin/policy-rc.d
systemctl disable --now haproxy.service 2>/dev/null || true
log "paquetes: $(dpkg-query -W -f='${Package} ${Version}; ' postgresql-$VERSION_PG pgbackrest 2>/dev/null) $( [ "$ROL" = miembro ] && dpkg-query -W -f='${Package} ${Version}; ' patroni etcd-server)"

# Directorios con dueño y permisos mínimos
install -d -o postgres -g postgres -m 0750 /var/lib/postgresql/$VERSION_PG /var/spool/pgbackrest /var/log/pgbackrest
install -d -o root -g postgres -m 0750 /etc/pgbackrest/conf.d
install -d -o root -g root -m 0755 /etc/logiandes

# Secretos desde Parameter Store (rol de IAM de la instancia; nada en user_data ni en Git)
AWS_REGION=$REGION python3 /opt/logiandes/obtener-secretos.py "$PREFIJO" "$NODO" "$ROL"

if [ "$ROL" = "miembro" ]; then
  install -d -o postgres -g postgres -m 0750 /var/log/patroni
  # Los paquetes traen unidades propias: se usan las de LogiAndes
  systemctl disable --now patroni.service etcd.service 2>/dev/null || true
  rm -rf /var/lib/etcd/default /var/lib/etcd/member
  install -d -o etcd -g etcd -m 0700 /var/lib/etcd/logiandes
  systemctl daemon-reload
  systemctl enable etcd.service logiandes-patroni.service \
    logiandes-respaldo-completo.timer logiandes-respaldo-diferencial.timer
  systemctl start --no-block etcd.service
  systemctl start --no-block logiandes-respaldo-completo.timer logiandes-respaldo-diferencial.timer
  # Patroni espera a que etcd tenga quórum (reintenta solo)
  systemctl start --no-block logiandes-patroni.service
fi

log "fin del aprovisionamiento"
touch /var/lib/logiandes-listo
