# ADR-0006: Residencia de los documentos, las evidencias y los respaldos

Estado: Aceptado      Fecha: 2026-12-03

> Nota de numeración: el enunciado de la Tarea 4 pide `0005-residencia-de-datos.md`, pero ADR-0005 ya registra el modo de replicación (Tarea 3). Para conservar identificadores estables se registra como ADR-0006.

## Contexto

El almacenamiento de objetos guarda tres tipos de datos con datos personales de destinatarios y clientes (nombres, RUC o cédula, direcciones, firmas). Están sujetos a la Ley Orgánica de Protección de Datos Personales (LOPDP), que permite transferencias internacionales solo hacia países con un nivel de protección adecuado o con garantías apropiadas (por ejemplo, cláusulas contractuales), bajo la responsabilidad del titular del tratamiento.

**Tabla 1.** Inventario de datos

| Dato | Bucket | Clave KMS | Datos personales | Retención | Ubicación propuesta |
|---|---|---|---|---|---|
| Guías de remisión y facturas (XML/PDF) | `documentos` (versionado) | `clave-documentos-2` (rotada desde `clave-documentos`) | Sí: nombres, RUC/cédula, direcciones | 7 años (obligación tributaria, supuesto de la Tarea 1) | Primaria en la región de nube del cómputo; copia en Ecuador |
| Fotos y firmas de entrega | `evidencias` | `clave-evidencias` | Sí: imagen, firma manuscrita, geolocalización | 2 años (plazo de reclamos, supuesto) y luego borrado | Primaria en la región de nube; copia en Ecuador |
| Respaldos de PostgreSQL (pgBackRest) | `pg-backups` (versionado) | `clave-respaldos` + cifrado del cliente pgBackRest | Sí: toda la base transaccional | 2 completos + 7 diferenciales + WAL (≈ 2 semanas) | Primaria en la región de nube; copia en Ecuador (otro dominio de fallo) |

Restricciones: el ADR-0003 fija la nube pública AWS (objetivo sa-east-1; la cuenta del curso solo permite us-east-2) con respaldos en una segunda región. La copia en us-east-1 que planteaba el ADR-0002 está prohibida por la SCP de la cuenta, así que el repositorio de respaldos hoy comparte región con la base (riesgo R-18). En AWS no hay región en Ecuador. Presupuesto ≤ USD 600/mes. Los objetivos de recuperación son: objetos con RPO ≤ 15 min y RTO ≤ 4 h ante un desastre regional; base transaccional con RPO ≤ 5 min ante un desastre regional.

## Alternativas consideradas

1. **Todo en Ecuador** (colocación en Quito con MinIO y Vault propios, y un segundo sitio en Guayaquil). Ventajas: soberanía total, sin transferencia internacional y latencia mínima para los usuarios locales. Desventajas: los servicios corren en la nube (ADR-0003), así que cada lectura y escritura de un documento cruzaría un enlace internacional (≈ 150 ms y un punto único de falla en el enlace); hay que operar dos sitios físicos, y el costo fijo de colocación y enlaces supera el presupuesto para el volumen actual.
2. **Todo en la región de nube extranjera con servicios administrados** (S3 + AWS KMS en sa-east-1, replicación a otra región). Ventajas: lo más simple y barato de operar, 11 nueves de durabilidad y RTO de minutos. Desventajas: las claves las custodia el proveedor (AWS KMS): LogiAndes no puede demostrar que solo ella puede descifrar. Todos los datos personales salen del país. La segunda región tampoco está disponible en la cuenta actual.
3. **Esquema mixto (elegido):** copia primaria en la región de nube junto al cómputo, en MinIO con claves en un Vault operado por LogiAndes, y **copia fuera del sitio en Ecuador**, en un MinIO de un proveedor local con su propio KES y una réplica de Vault.

## Decisión

Adoptaremos el **esquema mixto**:

- **Primaria:** MinIO distribuido en la VPC de la región de nube del ADR-0003 (hoy us-east-2 por la SCP; objetivo sa-east-1). Los servicios escriben y leen con baja latencia y sin depender de un enlace internacional.
- **Custodia de claves en LogiAndes:** las claves KMS viven en el Vault de LogiAndes (KES con `transit/kes-raiz` no exportable). Los fragmentos de desellado (Shamir, umbral 2 de 3) los tienen tres custodios de LogiAndes en Ecuador. El proveedor de nube solo almacena texto cifrado y nunca tiene las claves.
- **Copia en Ecuador:** replicación asíncrona de buckets de MinIO (`mc replicate`, con versionado) de `documentos`, `evidencias` y `pg-backups` hacia un MinIO en un centro de datos de Quito. Ese MinIO tiene su propio KES y una réplica de Vault (instantáneas raft cifradas y desellado por los mismos custodios). Así se obtienen la copia en otro dominio de fallo y país que la SCP impide en AWS (resuelve R-18), y una copia íntegra de los datos personales bajo jurisdicción ecuatoriana.
- **pgBackRest** escribe directamente en ambos sitios como `repo1` (región de nube) y `repo2` (Quito), con claves de cifrado de repositorio distintas, en lugar de depender de la replicación de buckets.

## Consecuencias

(+) Ninguna clave sale del control de LogiAndes: ni el proveedor de nube ni un acceso indebido al bucket pueden leer los objetos (doble cifrado en `pg-backups`).
(+) La copia en Ecuador cubre el desastre regional y el error humano (versionado), y cumple la soberanía sin penalizar la latencia de la operación diaria.
(+) Coherente con ADR-0003 (nube pública para el cómputo) y con ADR-0002 (respaldo en otro dominio de fallo), que se actualiza: la segunda ubicación pasa de us-east-1 a Quito.
(−) La primaria sigue fuera del país: es una transferencia internacional. Se mitiga con la custodia exclusiva de las claves, cláusulas contractuales con el proveedor y su registro ante el delegado de protección de datos.
(−) Hay que operar Vault en dos sitios, con un procedimiento de desellado probado (ver `storage/README.md`). La pérdida de dos de los tres fragmentos haría ilegibles todos los datos: los fragmentos se custodian por separado y se revisan cada trimestre.
(−) Costo adicional de colocación y enlace en Quito (estimado en USD 150-250/mes para ~1 TB), dentro del presupuesto.
(−) La replicación asíncrona da un RPO de minutos para los objetos (objetivo ≤ 15 min); se vigila el retraso de replicación.

## Cumplimiento

- Alerta si el retraso de replicación hacia Quito supera 15 min, o si algún bucket no tiene cifrado por defecto o versionado (cuando aplique).
- Restauración trimestral desde el sitio de Quito (`pgbackrest --repo=2 restore` y lectura de muestras de `documentos`), midiendo RTO y RPO.
- Rotación anual de las claves por dominio (procedimiento en `storage/README.md`) y revisión trimestral de los custodios de los fragmentos.
- La versión de MinIO se fija explícitamente: la edición comunitaria dejó de distribuir binarios en `dl.min.io` (410 Gone) y en Docker Hub en 2025. Se usa la última versión con binarios oficiales en GitHub (RELEASE.2025-09-07), verificada con su SHA-256. Antes del Proyecto Final se evaluará compilar desde el código fuente (AGPLv3) o migrar a una alternativa compatible con S3 con SSE-KMS y Vault (Ceph RGW).
