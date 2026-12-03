# Capa de datos transaccional (Tarea 3)

**Ruta elegida: Ruta A — Patroni + etcd en tres máquinas virtuales** de la subred de datos creada con los módulos de la Tarea 2 (AWS us-east-2), una por zona (us-east-2a, 2b y 2c). Se eligió la Ruta A porque continúa la infraestructura como código de la Tarea 2 (mismos módulos `network` y `compute`, mismo estado remoto) y porque el ADR-0002 y el riesgo R-05 ya preveían Patroni con etcd en 3 nodos. Todo se despliega con instancias t3.micro de la capa gratuita y sin NAT Gateway.

| Componente | Versión | Dónde |
|---|---|---|
| PostgreSQL | 17.12 (PGDG) | `pg-a` 10.0.20.10, `pg-b` 10.0.21.10, `pg-c` 10.0.22.10 |
| Patroni | 4.1.5 (PGDG) | los tres miembros; DCS en etcd v3 |
| etcd | 3.4.30 (Ubuntu) | los tres miembros (quórum 2 de 3) |
| pgBackRest | 2.60.1 (PGDG) | los tres miembros + `pg-restauracion` 10.0.21.20 (aislado) |
| HAProxy | 2.8 (Ubuntu) | cada nodo de aplicación: `127.0.0.1:5000` (rw) y `:5001` (ro) |
| Repositorio | S3 `logiandes-catagna-pgbackrest-<cuenta>` | provisional; la Tarea 4 lo migra a MinIO + Vault |

## Contenido

```
data/
├── patroni/patroni.yml.tftpl          # configuración de Patroni (sin secretos), renderizada por OpenTofu
├── etcd/etcd.env.tftpl                # /etc/default/etcd de cada miembro
├── pgbackrest/pgbackrest.conf.tftpl   # repositorio S3 cifrado, archivado asíncrono y retención (sin secretos)
├── haproxy/haproxy.cfg                # puntos de acceso rw/ro con health checks a la API de Patroni
├── systemd/                           # unidad de Patroni y timers de respaldo (completo semanal, diferencial diario)
├── sql/                               # esquema (pedidos, prueba_failover) y consultas de control de PITR
├── scripts/
│   ├── nodo/                          # se ejecutan en los nodos: instalar, secretos, respaldo, esquema, PITR
│   ├── generador_carga.py             # generador de carga (id secuencial, registro de ACK)
│   ├── medir_rpo.py                   # escrituras confirmadas perdidas tras la conmutación
│   ├── comun.ps1 / desplegar.ps1      # ssh por el bastión y despliegue posterior a tofu apply
│   ├── pruebas-acceso-datos.ps1       # TLS, SCRAM, pg_hba, grupos de seguridad, sin Internet
│   ├── experimento-failover.ps1       # caída del primario bajo carga (async / sync)
│   ├── pitr.ps1                       # borrado accidental y restauración PITR aislada
│   └── analizar.py                    # métricas y gráficas de las corridas
└── evidencias/                        # salidas de plan/apply, estado del clúster, pruebas y corridas
```

La infraestructura está en `infra/modules/datos` (miembros, nodo de restauración, bucket, IAM, PKI y Parameter Store) e `infra/envs/dev/salida-temporal.tf` (bastión como NAT temporal).

## Secretos

Ningún secreto está en Git ni en `user_data`. OpenTofu genera las contraseñas (`random_password`), la clave de cifrado del repositorio y la PKI (`tls`), y las guarda en **Parameter Store** (SecureString, nivel estándar, sin costo) bajo `/logiandes/dev/datos/`. Cada nodo las lee al arrancar con su **rol de IAM** (`obtener-secretos.py`) y las escribe con permisos 0600/0640. pgBackRest usa credenciales temporales del rol (`repo1-s3-key-type=auto`). El estado de OpenTofu, que también las contiene, está cifrado (AES-GCM).

## Reproducir

```powershell
aws login --region us-east-2
. .\infra\scripts\sesion.ps1
cd infra\envs\dev
# terraform.tfvars: salida_temporal = true (solo para instalar paquetes)
tofu plan -out=tfplan; tofu apply tfplan
cd ..\..\..
.\data\scripts\desplegar.ps1                       # HAProxy, esquema, stanza y respaldo completo
# terraform.tfvars: salida_temporal = false, y otra vez tofu plan/apply
.\data\scripts\pruebas-acceso-datos.ps1
.\data\scripts\experimento-failover.ps1 -Modo async -Corrida async-1
.\data\scripts\experimento-failover.ps1 -Modo sync  -Corrida sync-1
.\data\scripts\pitr.ps1
python data\scripts\analizar.py
cd infra\envs\dev; tofu destroy
```
