# Almacenamiento de objetos y gestión de claves (Tarea 4)

MinIO distribuido con TLS y cifrado en reposo SSE-KMS; las claves las sirve **KES**, que las guarda en **HashiCorp Vault**. Todo se despliega con OpenTofu (`infra/modules/almacen`, `infra/modules/pki`) en la subred de datos de la Tarea 2 (AWS us-east-2), con instancias t3.micro de la capa gratuita.

| Componente | Versión | Dónde |
|---|---|---|
| MinIO | RELEASE.2025-09-07T16-13-09Z | `minio1` 10.0.20.30 (us-east-2a) y `minio2` 10.0.21.30 (us-east-2b), 2 unidades EBS cifradas de 10 GiB cada uno (`/data1`, `/data2`) |
| mc | RELEASE.2025-08-13T08-35-41Z | nodos MinIO y de aplicación |
| KES | 2025-03-12T09-35-18Z | `kms` 10.0.21.40, puerto 7373 (mTLS) |
| Vault | 2.2.2 | `kms`, solo en 127.0.0.1:8200 (TLS), almacenamiento raft persistente |

**Por qué 2 nodos × 2 unidades.** La cuenta del curso tiene un límite de 16 vCPU para instancias estándar, y en el plan gratuito todos los tipos permitidos tienen 2 vCPU (8 instancias como máximo). El enunciado admite «dos nodos con dos unidades». El módulo es parametrizable (`nodos_minio`, `unidades_nodo`): con cuota suficiente basta `nodos_minio = 4, unidades_nodo = 1`.

**Versión de MinIO.** `dl.min.io` responde *410 Gone* desde 2025 y no hay imágenes en Docker Hub. Se usa la última publicación con binarios oficiales en GitHub, y su SHA-256 se verifica antes de instalarla (ver ADR-0006).

## Contenido

```
storage/
├── minio/          minio.service y minio.env.tftpl (sin secretos)
├── kes/            config.yml.tmpl (sin secretos; la identidad y el AppRole se insertan en el nodo) y kes.service
├── vault/          vault.hcl.tftpl, vault.service, politica-kes.hcl
├── politicas/      una política IAM (JSON) por cuenta de servicio
├── haproxy/        s3.cfg: 127.0.0.1:9000 en cada cliente, con health check /minio/health/live
├── systemd/        expiración de pgBackRest con su propia cuenta (logiandes-expira.*)
├── scripts/        desplegar, pruebas, tolerancia, rotación, desellado, migración de pgBackRest
│   └── nodo/       scripts que se ejecutan en los nodos
└── evidencias/     salidas de cada paso
```

## Jerarquía de claves

```
Fragmentos de desellado de Vault (Shamir, 3 fragmentos, umbral 2; custodios distintos)
 └─ clave raíz de Vault → keyring → cifrado de barrera de todo el almacenamiento raft
     └─ transit/kes-raiz (AES-256-GCM, no exportable, rotable)
         └─ claves KMS por dominio, guardadas por KES en kv/kes cifradas con kes-raiz:
            clave-documentos(-2) · clave-evidencias · clave-respaldos · clave-minio (configuración e IAM de MinIO)
             └─ clave de datos por objeto (DEK) generada por KES, guardada sellada en los metadatos del objeto
                 └─ objeto cifrado (DARE, AES-256-GCM)
```

Además, pgBackRest cifra el repositorio en el cliente (`repo2-cipher-type=aes-256-cbc`) antes de que MinIO aplique SSE-KMS: son dos capas independientes.

## Procedimientos

**Desellado tras un reinicio (verificado en `evidencias/07-desellado-vault.log`).** Vault arranca sellado y MinIO deja de cifrar y descifrar: es un fallo seguro. Dos custodios, cada uno con su fragmento, ejecutan en el nodo `kms` (o con `curl` contra `https://127.0.0.1:8200/v1/sys/unseal`):

```bash
export VAULT_ADDR=https://127.0.0.1:8200 VAULT_CACERT=/etc/logiandes/ca.crt
vault operator unseal          # custodio 1: pega su fragmento (no queda en el historial)
vault operator unseal          # custodio 2
vault status                   # Sealed false; KES se reconecta solo (systemd lo reinicia hasta entonces)
```

**Regeneración del token root (verificado en `evidencias/06b-regenerar-root-operador.log`).** El token root se revoca al terminar el despliegue. Si hace falta, se regenera con dos fragmentos (`storage/scripts/nodo/regenerar-root.sh`: `vault operator generate-root -init` → fragmentos → `-decode`), se usa y se revoca. Vault 2.x exige autenticación en `sys/generate-root` por defecto, por eso `vault.hcl` declara `enable_unauthenticated_access = ["generate-root"]` (el listener solo escucha en 127.0.0.1). El token de operador para tareas rutinarias es **huérfano** (`-orphan`): si fuera hijo del root, se revocaría junto con él. Así ocurrió en la primera ejecución, y el hallazgo se corrigió.

**Rotación de la clave de un dominio, sin pérdida de acceso (verificado en `evidencias/06-rotacion-claves.log`).**

```bash
mc admin kms key create local clave-documentos-2                 # 1. nueva clave
mc encrypt set sse-kms clave-documentos-2 local/documentos        # 2. nueva clave por defecto del bucket
# 3. los objetos nuevos usan la clave nueva; los antiguos siguen legibles con la anterior
mc cp --enc-kms "local/documentos/=clave-documentos-2" local/documentos/OBJ local/documentos/OBJ   # 4. recifrado
mc rm --recursive --versions --non-current --force local/documentos/   # 5. versiones antiguas (clave vieja)
# 6. solo si ninguna versión usa la clave vieja: retirarla en KES (DELETE /v1/key/delete/clave-documentos)
```

Con versionado activo, el recifrado crea versiones nuevas y las anteriores **siguen cifradas con la clave vieja**. Retirar esa clave antes de purgarlas las dejaría ilegibles para siempre. La clave raíz `transit/kes-raiz` se rota con `vault write -f transit/keys/kes-raiz/rotate`, sin afectar las claves KMS (la versión mínima de descifrado sigue en 1).

**Expiración de pgBackRest.** `svc-pgbackrest` no puede borrar, salvo el objeto `backup/logiandes/latest`, que pgBackRest reemplaza al final de cada respaldo. La retención la ejecuta `logiandes-expira.service` con la cuenta `svc-pgbackrest-expira`; sus credenciales están en `/etc/pgbackrest/expira.env` (0600 root). En el bucket versionado los borrados dejan *delete markers*, y la regla de ciclo de vida purga las versiones no actuales a los 7 días.

## Reproducir

```powershell
aws login --region us-east-2; . .\infra\scripts\sesion.ps1
cd infra\envs\dev; tofu plan -out=tfplan; tofu apply tfplan          # salida_temporal = true
cd ..\..\..; .\data\scripts\desplegar.ps1; .\storage\scripts\desplegar-almacen.ps1
# salida_temporal = false y tofu plan/apply (comprobar que no reemplace instancias)
.\storage\scripts\pruebas-almacen.ps1; .\storage\scripts\prueba-tolerancia.ps1
.\storage\scripts\rotacion-claves.ps1; .\storage\scripts\desellado-vault.ps1; .\storage\scripts\migrar-pgbackrest.ps1
cd infra\envs\dev; tofu destroy
```

Los fragmentos de desellado y el token de operador solo existen fuera del repositorio (`~/.logiandes/`, borrados al destruir el entorno). En producción, cada fragmento se entrega cifrado con la llave PGP de su custodio (`-pgp-keys`).
