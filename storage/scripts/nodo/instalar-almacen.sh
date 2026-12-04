#!/bin/bash
# Aprovisiona un nodo de almacenamiento de LogiAndes (lo ejecuta cloud-init en el primer arranque).
#   instalar-almacen.sh <minio|kms> <nodo> <prefijo_ssm> <region> <parametro_ca>
# 1) espera la salida temporal, 2) descarga MinIO/mc o Vault/KES de sus publicaciones oficiales y
# verifica su SHA-256, 3) prepara la unidad de datos (MinIO), 4) obtiene secretos y certificados de
# Parameter Store. NO arranca MinIO, Vault ni KES: el orden (Vault -> desellado -> KES -> MinIO) lo
# lleva storage/scripts/desplegar-almacen.ps1. Idempotente.
set -euo pipefail
ROL=$1; NODO=$2; PREFIJO=$3; REGION=$4; CA_PARAM=$5
exec > >(tee -a /var/log/logiandes-instalar.log) 2>&1
log() { echo "$(date -u +%FT%TZ) [$NODO] $*"; }
source /etc/logiandes/versiones.env
log "inicio (rol $ROL)"

# Resolución de nombres internos (sin DNS privado de pago): minio1..4 y kms
grep -q 'logiandes-almacen' /etc/hosts || { echo '# logiandes-almacen'; cat /etc/logiandes/hosts; } >> /etc/hosts

for i in $(seq 1 120); do
  if curl -fsS -m 5 -o /dev/null https://github.com; then break; fi
  log "sin salida a Internet todavía (intento $i)"; sleep 10
done

export DEBIAN_FRONTEND=noninteractive
apt_r() { for i in 1 2 3 4 5 6; do apt-get "$@" && return 0; sleep 15; done; return 1; }
apt_r update
apt_r install -y python3-boto3 jq unzip xfsprogs ca-certificates curl

# Descarga con verificación de la suma publicada por el fabricante
descargar() {  # url destino suma_esperada
  curl -fsSL --retry 5 -o "$2" "$1"
  echo "$3  $2" | sha256sum -c -
}

if [ "$ROL" = "minio" ]; then
  B=https://github.com/minio/minio/releases/download/$MINIO_VERSION
  SUMA=$(curl -fsSL "$B/minio.linux-amd64.$MINIO_VERSION.sha256sum" | awk '{print $1}')
  descargar "$B/minio.linux-amd64.$MINIO_VERSION" /usr/local/bin/minio "$SUMA"
  B=https://github.com/minio/mc/releases/download/$MC_VERSION
  SUMA=$(curl -fsSL "$B/mc.linux-amd64.$MC_VERSION.sha256sum" | awk '{print $1}')
  descargar "$B/mc.linux-amd64.$MC_VERSION" /usr/local/bin/mc "$SUMA"
  chmod 0755 /usr/local/bin/minio /usr/local/bin/mc
  id minio-user >/dev/null 2>&1 || useradd -r -s /usr/sbin/nologin -d /nonexistent minio-user

  # Unidades de datos: los volúmenes EBS adjuntos (/dev/sdf, /dev/sdg, ...) aparecen como discos NVMe
  # sin particiones. Se formatean con etiqueta MINIO1, MINIO2, ... y se montan en /data1, /data2, ...
  RAIZ=$(lsblk -no PKNAME "$(findmnt -no SOURCE /)")
  ESPERADAS=${UNIDADES:-2}
  for i in $(seq 1 60); do
    DISCOS=$(lsblk -dpno NAME,TYPE | awk '$2=="disk"{print $1}' | grep -v "/dev/$RAIZ" | sort || true)
    [ "$(echo "$DISCOS" | grep -c . || true)" -ge "$ESPERADAS" ] && break; log "esperando unidades de datos ($i)"; sleep 5
  done
  n=0
  for d in $DISCOS; do
    n=$((n+1))
    blkid "$d" >/dev/null 2>&1 || mkfs.xfs -L "MINIO$n" "$d"
    ETIQ=$(blkid -s LABEL -o value "$d")
    m=/data${ETIQ#MINIO}
    mkdir -p "$m"
    grep -q "LABEL=$ETIQ " /etc/fstab || echo "LABEL=$ETIQ $m xfs defaults,noatime,nofail 0 2" >> /etc/fstab
  done
  mount -a
  chown minio-user:minio-user /data[0-9]*
  install -d -o minio-user -g minio-user -m 0750 /etc/minio /etc/minio/certs /etc/minio/certs/CAs /etc/minio/kes
  log "binarios: $(/usr/local/bin/minio --version | head -1); $(/usr/local/bin/mc --version | head -1); unidades: $(findmnt -rno TARGET,SOURCE | grep /data | tr '\n' ' ')"
else
  B=https://github.com/minio/kes/releases/download/$KES_VERSION
  SUMA=$(curl -fsSL "$B/kes_${KES_VERSION}_checksums.txt" | awk '$2=="kes-linux-amd64"{print $1}')
  descargar "$B/kes-linux-amd64" /usr/local/bin/kes "$SUMA"
  B=https://releases.hashicorp.com/vault/$VAULT_VERSION
  SUMA=$(curl -fsSL "$B/vault_${VAULT_VERSION}_SHA256SUMS" | awk -v f="vault_${VAULT_VERSION}_linux_amd64.zip" '$2==f{print $1}')
  descargar "$B/vault_${VAULT_VERSION}_linux_amd64.zip" /tmp/vault.zip "$SUMA"
  unzip -o -q /tmp/vault.zip -d /usr/local/bin && rm -f /tmp/vault.zip
  chmod 0755 /usr/local/bin/kes /usr/local/bin/vault
  id vault >/dev/null 2>&1 || useradd -r -s /usr/sbin/nologin -d /opt/vault vault
  id kes >/dev/null 2>&1 || useradd -r -s /usr/sbin/nologin -d /nonexistent kes
  install -d -o vault -g vault -m 0750 /opt/vault /opt/vault/data /opt/vault/tls
  install -d -o kes -g kes -m 0750 /etc/kes /etc/kes/tls
  chown root:vault /etc/vault.d && chmod 0750 /etc/vault.d
  log "binarios: $(/usr/local/bin/vault version); kes $KES_VERSION"
fi

AWS_REGION=$REGION python3 /opt/logiandes/obtener-secretos-almacen.py "$PREFIJO" "$NODO" "$ROL" "$CA_PARAM"
systemctl daemon-reload
if [ "$ROL" = "minio" ]; then systemctl enable minio.service; else systemctl enable vault.service kes.service; fi

log "fin del aprovisionamiento"
touch /var/lib/logiandes-listo
