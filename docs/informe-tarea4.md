# Informe técnico · Tarea 4

Almacenamiento de objetos seguro y gestión de claves de LogiAndes · Entregable 4 del proyecto integrador · Autor: Freddy Catagña · Repositorio: https://github.com/Freddy199210/logiandes-catagna (etiqueta `entregable-4`)

<!-- docx:start -->

## 1. Clúster de almacenamiento, gestión de claves y ubicación en la red

El almacenamiento se desplegó con OpenTofu sobre la red de la Tarea 2 (AWS us-east-2) con dos módulos nuevos: `pki`, la CA propia del laboratorio que comparten la capa de datos y la de almacenamiento, y `almacen` (MinIO, KES, Vault, unidades EBS, grupos de seguridad, IAM y secretos). La configuración está en `storage/`. Todos los nodos están en la **subred de datos, sin salida a Internet**; los paquetes se instalaron con el bastión como NAT temporal (Tarea 3), que se retiró antes de las pruebas. Todo corrió en instancias t3.micro de la capa gratuita y se destruyó al terminar (169 recursos).

**Figura 1.** Almacenamiento de objetos y gestión de claves en la red del proyecto

![Almacenamiento](diagramas/almacenamiento.png){width=16.5}

*Fuente:* elaboración propia (`docs/diagramas/almacenamiento.py`).

**Tabla 1.** Componentes y decisiones

<!-- tablefont: 8.5 -->
<!-- widths: 3.0,13.0 -->
| Componente | Decisión y justificación |
|---|---|
| MinIO RELEASE.2025-09-07 | `dl.min.io` responde *410 Gone* y no hay imágenes en Docker Hub (la restricción de 2025 que advierte el enunciado). Se usa la última publicación con binarios oficiales en GitHub y el script de instalación verifica su SHA-256. Se mantiene MinIO porque es la única opción evaluada con SSE-KMS sobre Vault mediante KES; Ceph RGW también lo admite, pero no cabe en nodos de 1 GiB (ADR-0006, R-19). |
| Topología 2 nodos × 2 unidades | La cuenta tiene un límite de **16 vCPU** y su «plan gratuito» solo admite tipos de 2 vCPU (se intentó t2.micro y AWS lo rechazó como no elegible): el máximo son 8 instancias. Con bastión, 2 nodos de aplicación, PostgreSQL, el nodo de restauración y el de claves, quedan 2 nodos MinIO. Se usa la opción «dos nodos con dos unidades» que admite el enunciado. El módulo es parametrizable (`nodos_minio`, `unidades_nodo`). |
| Unidades | 4 volúmenes EBS gp3 cifrados de 10 GiB (`/data1`, `/data2` en cada nodo), un conjunto de borrado de 4 unidades con paridad **EC:2**: cada objeto se divide en 2 fragmentos de datos y 2 de paridad. Capacidad útil: 20 GiB. |
| Claves | `kms` (10.0.21.40): **Vault 2.2.2** con almacenamiento raft persistente, TLS y desellado Shamir (3 fragmentos, umbral 2), y **KES** 2025-03-12 con Vault como almacén (motor KV v1, prefijo `kes`, cada clave cifrada con `transit/kes-raiz`). |
| Acceso | Cada cliente (nodos de aplicación y de datos) usa un HAProxy local en `127.0.0.1:9000` que reparte entre los nodos MinIO sanos (`/minio/health/live`). El TLS es de extremo a extremo y el certificado de MinIO incluye `localhost` en su SAN. |
| Secretos | Contraseña de administración de MinIO, claves privadas TLS, cuentas de servicio y clave del repo2 en **Parameter Store** (SecureString). Cada tipo de nodo solo lee su rama por su rol de IAM. Las claves privadas nunca entran en el repositorio (gitleaks sin hallazgos). |

*Fuente:* `infra/modules/almacen`, `infra/modules/pki` y `storage/`.

## 2. Modo distribuido, TLS y tolerancia a fallas

`mc admin info` muestra los dos nodos en línea, **4 unidades en línea, 0 fuera, EC:2, 1 conjunto de borrado de 4 unidades** (Anexo A). Todas las comunicaciones usan TLS y la Tabla 2 lo verifica.

**Tabla 2.** Verificación de TLS en todas las comunicaciones

<!-- tablefont: 8.5 -->
<!-- widths: 6.2,9.8 -->
| Prueba | Resultado |
|---|---|
| Certificado de MinIO (`openssl s_client` contra la CA) | `TLSv1.3`, `Verify return code: 0 (ok)`; SAN: `minio1.datos.logiandes.local`, `localhost`, 10.0.20.30, 127.0.0.1 |
| Petición HTTP en claro al 9000 | `400` (MinIO solo acepta TLS) |
| KES sin certificado cliente / con el de MinIO | `tlsv13 alert certificate required` / `status` correcto (mTLS, identidad 06a5…ef1c) |
| Vault | Solo escucha en `127.0.0.1:8200` (TLS); desde un nodo MinIO: «sin conexión (filtrado)» |
| Entre nodos MinIO y desde los clientes | `https://` con la CA del laboratorio (HAProxy verifica el certificado en sus health checks) |

*Fuente:* `storage/evidencias/03-distribuido-tls.log`.

**Tolerancia a fallas** (`prueba-tolerancia.ps1`). Con EC:2 y 4 unidades, MinIO necesita 2 unidades para leer y 3 para escribir. En cada etapa se leyeron los objetos de prueba y se escribieron 10 nuevos con la cuenta `svc-pedidos`. La falla de unidad se provocó **desconectando en caliente un volumen EBS con la API de EC2** (`detach-volume --force`); la falla de nodo, deteniendo MinIO en `minio2`.

**Tabla 3.** Resultados de la prueba de tolerancia

<!-- tablefont: 8.5 -->
<!-- widths: 5.2,2.6,3.0,3.0,2.2 -->
| Etapa | Unidades en línea | Lecturas correctas | Escrituras correctas | ¿Esperado? |
|---|---|---|---|---|
| Línea base | 4/4 | 40/40 | 20/20 | Sí |
| Falla de una unidad (`minio2-d2` desconectada) | 3/4 | 40/40 | 10/10 | Sí |
| Unidad reconectada; autocuración (10 objetos curados) | 4/4 | 40/40 | 10/10 | Sí |
| Falla de un nodo (`minio2`, 2 unidades) | 2/4 | **40/40** | **0/10** («*unwritable*») | Sí |
| Nodo de vuelta | 4/4 | 40/40 | 10/10 | Sí |

*Fuente:* `storage/evidencias/05-tolerancia.log`.

El resultado confirma la teoría: con EC:2 sobre 4 unidades el clúster sigue leyendo con hasta dos unidades fuera y escribiendo con una. Con 2 nodos × 2 unidades, la caída de un **nodo** equivale a perder dos unidades y deja el clúster en solo lectura. Con 4 nodos × 1 unidad (la topología recomendada), la caída de un nodo no detendría las escrituras.

## 3. Buckets, versionado, cuotas y políticas de mínimo privilegio

**Tabla 4.** Buckets

<!-- tablefont: 8.5 -->
<!-- widths: 2.4,2.0,2.4,3.4,5.8 -->
| Bucket | Versionado | Cuota (lab) | Cifrado por defecto | Cuota de producción estimada |
|---|---|---|---|---|
| `pg-backups` | Sí (+ versiones no actuales expiran a 7 días) | 8 GiB | SSE-KMS `clave-respaldos` | 250 GiB: base de ≈ 50 GB (supuesto), 2 completos comprimidos + 7 diferenciales + WAL |
| `documentos` | Sí | 4 GiB | SSE-KMS `clave-documentos` → `-2` | 1 TiB: 75 000 comprobantes/mes × ≈ 100 KB ≈ 7,5 GB/mes × 7 años (≈ 630 GB) + versiones |
| `evidencias` | No | 4 GiB | SSE-KMS `clave-evidencias` | 1,5 TiB: ≈ 75 000 entregas/mes × ≈ 650 KB (2 fotos y firma) × 2 años |

*Fuente:* `storage/evidencias/02-buckets-politicas.log`. Las cuotas de laboratorio suman 16 GiB de los 20 GiB útiles; las de producción se derivan de los volúmenes de la Tarea 1.

Se creó **una cuenta y una política por servicio** (`storage/politicas/*.json`). Ninguna aplicación usa la cuenta administradora, cuya contraseña solo está en `/etc/minio/secretos.env` (0600) y en Parameter Store. Las cuentas son: `svc-pedidos` y `svc-evidencias` (Get/Put/List solo en su bucket, sin borrado); `svc-pgbackrest` (Get/Put/List en `pg-backups`, ver abajo); `svc-pgbackrest-expira` (con borrado, solo para la retención); `svc-restauracion` (solo lectura de `pg-backups`); y `svc-auditoria` (List/Get en los tres buckets, además de leer versionado, cifrado y ciclo de vida).

**Pruebas de acceso.** `matriz-acceso.sh` probó cada cuenta contra cada bucket (listar, escribir, leer, borrar) a través de TLS: **48 de 48 resultados coinciden con lo esperado**. Cada cuenta solo accede a su bucket, ninguna cuenta de servicio puede borrar y la de auditoría solo lee. Las 8 pruebas adicionales de `svc-restauracion` y `svc-pgbackrest-expira` también coinciden (Anexo B).

**Hallazgo sobre la retención de pgBackRest.** Con la política del enunciado (Get/Put/List, sin borrado), no solo falla la expiración: **cada respaldo termina con error**, porque al final pgBackRest borra y reescribe el objeto `backup/logiandes/latest`, que apunta al último respaldo (`DELETE …/latest` → `403 AccessDenied`). La política aplicada mantiene el principio y permite `s3:DeleteObject` **únicamente sobre ese objeto**. Con ella el respaldo terminó bien, mientras que `expire` con `svc-pgbackrest` siguió fallando (`403` al borrar `backup.manifest`) y `mc rm` de cualquier otro objeto, también. La retención la ejecuta una unidad systemd aparte (`logiandes-expira`) con `svc-pgbackrest-expira`, cuyas credenciales están en un archivo 0600 de root que la cuenta de respaldos no puede leer. Esa unidad expiró el respaldo `20261203-235346F` y su WAL. Como `pg-backups` está versionado, esos borrados solo crean *delete markers* (13 al final de la prueba) y las versiones quedan recuperables hasta que la regla de ciclo de vida las purga a los 7 días. Así, ni un atacante con las credenciales de respaldo ni un error de retención pueden destruir respaldos de inmediato.

## 4. Cifrado en reposo con claves en Vault y rotación sin pérdida de acceso

**Jerarquía de claves.** Los fragmentos de desellado (Shamir, 2 de 3) reconstruyen la clave raíz de Vault, que protege el *keyring* y el cifrado de barrera del almacenamiento raft. Dentro de Vault, la clave `transit/kes-raiz` (AES-256-GCM, no exportable) cifra cada **clave KMS por dominio** que KES guarda en `kv/kes`: `clave-documentos`, `clave-evidencias`, `clave-respaldos` y `clave-minio`, que protege la configuración e IAM de MinIO. Por cada objeto, KES genera una **clave de datos** que MinIO guarda sellada en los metadatos y usa para cifrar el objeto. KES solo atiende a la identidad mTLS de MinIO, con una política limitada a `/v1/key/*/clave-*`. Vault solo admite a KES por AppRole, con una política que no puede exportar ni rotar `kes-raiz`. El token root se revoca al terminar el despliegue.

**Rotación** (`rotacion-claves.ps1`, Tabla 5). Se rotó la clave del dominio `documentos` con objetos reales y versionado activo.

**Tabla 5.** Rotación de `clave-documentos` sin pérdida de acceso

<!-- tablefont: 8.5 -->
<!-- widths: 6.0,10.0 -->
| Paso | Evidencia |
|---|---|
| 1. `svc-pedidos` sube `guia-0001.pdf` | `mc stat`: `arn:aws:kms:clave-documentos`, SHA-256 `c531a6…0f8c` |
| 2. `mc admin kms key create clave-documentos-2` y `mc encrypt set sse-kms clave-documentos-2` | `Auto encryption 'sse-kms' is enabled with KeyID: clave-documentos-2` |
| 3. `guia-0002.pdf` nueva; `guia-0001` sin cambios | `guia-0002` → `clave-documentos-2`; `guia-0001` sigue en `clave-documentos` y se lee con el mismo SHA-256 |
| 4. Recifrado (`mc cp --enc-kms` sobre sí mismo) | 54 objetos actuales, todos con `clave-documentos-2`; `guia-0001` legible con el mismo SHA-256 |
| 5. Inventario por versión | **133 versiones** seguían cifradas con la clave anterior (el versionado conserva las versiones previas al recifrado); se eliminaron de forma controlada |
| 6. Retiro de la clave anterior | `DELETE /v1/key/delete/clave-documentos` → 200; ya no aparece en `mc admin kms key list` ni en `vault list kv/kes` |
| 7. Verificación | 54/54 objetos legibles; un objeto nuevo usa `clave-documentos-2` |
| 8. Rotación de `transit/kes-raiz` | versión 1 → 2 (mínima de descifrado: 1); 57/57 objetos legibles y escritura correcta |

*Fuente:* `storage/evidencias/06-rotacion-claves.log`.

El paso 5 es la lección principal: con versionado, **retirar la clave antes de purgar las versiones anteriores las habría dejado ilegibles para siempre**. El procedimiento exige ese inventario antes de borrar una clave.

**Desellado y recuperación del root.** Tras reiniciar el nodo `kms` (42 s), Vault arrancó **sellado** y MinIO rechazó tanto escrituras como lecturas de objetos cifrados: un fallo seguro. Dos custodios aportaron su fragmento (progreso 1/2 → desellado), KES se reconectó y el servicio volvió **28 s después de iniciar el desellado**, sin tocar MinIO. Durante el despliegue surgieron dos hallazgos, ya corregidos en el código: (1) el token de operador se había creado como hijo del root y se revocó junto con él, por lo que ahora se crea huérfano (`-orphan`); (2) Vault 2.x exige autenticación en `sys/generate-root`, lo que impediría regenerar el root solo con los fragmentos, por lo que se habilitó `enable_unauthenticated_access = ["generate-root"]` (el listener solo escucha en 127.0.0.1). Con ello se regeneró un root temporal con 2 de los 3 fragmentos, se emitió el token de operador y se revocó de nuevo (Anexo C).

## 5. Respaldos de la Tarea 3 en el nuevo repositorio e integridad

pgBackRest se reconfiguró con un **segundo repositorio** (`repo2`): el bucket `pg-backups` a través del HAProxy local (TLS verificado contra la CA), con la cuenta `svc-pgbackrest`, una clave de cifrado propia (`repo2-cipher-pass`, distinta de la de `repo1`) y `expire-auto=n`. `repo1` (S3 de AWS) se mantiene durante la transición. `stanza-create` y `check` confirmaron el archivado del WAL en **ambos repositorios**.

**Tabla 6.** Integración e integridad de los respaldos

<!-- tablefont: 8.5 -->
<!-- widths: 5.6,10.4 -->
| Prueba | Resultado |
|---|---|
| Respaldo completo en repo2 | `20261203-235404F`: 35,5 MB de base, 4,8 MB en el repositorio (comprimido y cifrado) |
| `pgbackrest --repo=2 verify` | `status: ok`; WAL: 5 revisados, 5 válidos; respaldo: 1 283 archivos revisados, 1 283 válidos, 0 con checksum inválido |
| Restauración de prueba en el nodo aislado con `svc-restauracion` (solo lectura) | 35,5 MB restaurados y recuperados en **6,7 s** (`--type=immediate`) |
| Consultas de control (60 000 pedidos) | **Idénticas** antes del respaldo y en la base restaurada: suma 14 956 638,61 y md5 `b1d6d025…0be8` |
| Escritura con la cuenta de restauración | Rechazada |

*Fuente:* `storage/evidencias/08-pgbackrest-repo2.log` y `08-control-*.txt`.

**Dos capas de cifrado.** Un objeto de `pg-backups` muestra `Encryption: SSE-KMS (arn:aws:kms:clave-respaldos)`, y aun así su contenido, leído por una cuenta autorizada, empieza con `Salted__` seguido de bytes aleatorios: es texto cifrado por pgBackRest. Las capas son independientes y protegen contra amenazas distintas. **SSE-KMS (servidor)** protege las unidades y el clúster MinIO frente al robo de discos o de volúmenes EBS, y se gobierna con las claves de Vault (rotación y retiro). **El cifrado de pgBackRest (cliente)** protege el contenido frente a quien pueda leer el bucket: un administrador de MinIO, una cuenta de auditoría o la copia replicada en otro sitio. Para restaurar se necesitan las dos claves: la de pgBackRest está en Parameter Store y la de MinIO, en Vault. Por eso cada una tiene custodios distintos.

## 6. Inventario de datos y residencia (ADR-0006)

**Tabla 7.** Inventario de datos para el ADR de residencia

<!-- tablefont: 8 -->
<!-- widths: 2.6,1.9,2.5,2.8,2.5,3.7 -->
| Dato | Bucket | Clave KMS | Datos personales | Retención | Ubicación propuesta |
|---|---|---|---|---|---|
| Guías y facturas | `documentos` | `clave-documentos-2` | Sí (nombres, RUC, direcciones) | 7 años (tributaria) | Primaria en la región de nube; copia en Quito |
| Fotos y firmas de entrega | `evidencias` | `clave-evidencias` | Sí (imagen, firma, ubicación) | 2 años (reclamos) | Primaria en la región de nube; copia en Quito |
| Respaldos de PostgreSQL | `pg-backups` | `clave-respaldos` (+ cifrado pgBackRest) | Sí (base completa) | 2 completos + WAL (≈ 2 semanas) | repo1 en la región de nube; repo2 en Quito |

*Fuente:* ADR-0006.

**Decisión: esquema mixto.** Se evaluaron tres alternativas. (1) Todo en Ecuador: soberanía total, pero cada operación de los servicios, que corren en la nube (ADR-0003), cruzaría un enlace internacional, y operar dos sitios no cabe en el presupuesto. (2) Todo en la región extranjera con S3 y AWS KMS: lo más simple, pero las claves las custodia el proveedor, todos los datos personales salen del país y la segunda región está prohibida por la SCP. (3) **Mixto (elegida):** la copia primaria vive en MinIO junto al cómputo, con baja latencia; **las claves las custodia LogiAndes** en su Vault, con fragmentos en manos de tres custodios en Ecuador, de modo que el proveedor solo guarda texto cifrado. La **copia fuera del sitio está en Quito** (MinIO con su propio KES y una réplica de Vault), con replicación asíncrona de los buckets y pgBackRest escribiendo en los dos sitios. Esto resuelve R-18, cumple la recuperación ante desastres (RPO de objetos ≤ 15 min) y mantiene bajo jurisdicción ecuatoriana una copia íntegra de los datos personales. La transferencia internacional que persiste (la primaria) se cubre con la custodia exclusiva de las claves y con cláusulas contractuales. Para mantener la coherencia, se añadieron secciones de actualización a los ADR-0002 y ADR-0003.

**Hallazgos de la implementación.** Además de los anteriores: (a) el primer `apply` superó la cuota de 16 vCPU y obligó a rediseñar la topología; (b) un cambio en un script que se entrega por `user_data` **reemplazó los nodos MinIO y KMS**, porque los nodos tienen `user_data_replace_on_change`. Esto destruyó el Vault inicial y obligó a reconstruir el almacenamiento. Desde entonces, cada `plan` posterior se revisa para que no reemplace instancias antes de aplicarlo. En producción, el estado de Vault y de MinIO debe vivir en volúmenes separados de la instancia, con instantáneas raft cifradas; (c) el health check de HAProxy enviaba HTTP/1.0 sin cabecera `Host` y MinIO respondía 400; se corrigió a HTTP/1.1.

## Referencias

Carpenter, J., & McFadin, P. (2022). *Managing cloud native data on Kubernetes* (caps. 1-3). O'Reilly Media.

HashiCorp. (s.f.). *Vault documentation: Seal/Unseal, generate-root, Transit secrets engine, Raft storage*. Recuperado el 3 de diciembre de 2026, de https://developer.hashicorp.com/vault/docs

MinIO. (s.f.). *Server-side encryption with KES* y *Erasure coding*. Recuperado el 3 de diciembre de 2026, de https://github.com/minio/minio y https://github.com/minio/kes

pgBackRest. (s.f.). *User guide: multiple repositories, verify, S3-compatible object stores*. Recuperado el 3 de diciembre de 2026, de https://pgbackrest.org/

<!-- pagebreak -->

## Anexo A. Modo distribuido y estado final

```
minio1.datos.logiandes.local:9000  Network: 2/2 OK  Drives: 2/2 OK  Pool: 1
minio2.datos.logiandes.local:9000  Network: 2/2 OK  Drives: 2/2 OK  Pool: 1
Pool 1st: Drives Usage 2.2% (total: 20 GiB) · Erasure stripe size 4 · Erasure sets 1
4 drives online, 0 drives offline, EC:2
{"backendType":"Erasure","onlineDisks":4,"offlineDisks":0,"standardSCParity":2,"totalSets":[1],"totalDrivesPerSet":[4]}
Estado final: 28 MiB Used, 3 Buckets, 91 Objects, 105 Versions, 13 Delete Markers
KMS Keys: clave-documentos-2, clave-evidencias, clave-minio, clave-respaldos
Vault: Sealed false · Total Shares 3 · Threshold 2 · Version 2.2.2 · Storage Type raft
```

## Anexo B. Matriz de accesos (resumen de `04-matriz-acceso.txt`)

```
cuenta          documentos            evidencias            pg-backups            borrar
svc-pedidos     listar/escribir/leer  -                     -                     no
svc-evidencias  -                     listar/escribir/leer  -                     no
svc-pgbackrest  -                     -                     listar/escribir/leer  solo .../latest
svc-auditoria   listar/leer           listar/leer           listar/leer           no
svc-restauracion -                    -                     listar/leer           no
svc-pgbackrest-expira -               -                     listar/escribir/leer  sí (retención)
48/48 pruebas de la matriz principal + 8/8 de las cuentas de respaldo coinciden con lo esperado.
```

## Anexo C. Vault: desellado y regeneración del root

```
18:48:03 antes del reinicio | escritura=OK lectura=OK | vault={"sealed":false}
18:48:45 kms de nuevo arriba tras 42 s
18:49:22 Vault sellado | escritura=FALLA lectura=FALLA | vault={"sealed":true,"progress":0,"t":2}
18:49:37 custodio 1 aporta su fragmento: {"sealed":true,"progress":1,"t":2}
18:49:47 custodio 2 aporta su fragmento: {"sealed":false,"progress":0,"t":2}
18:49:54 servicio de cifrado recuperado 28 s después de iniciar el desellado
generate-root iniciado (requiere 2 fragmentos) · progreso 1/2 · progreso 2/2
token root temporal regenerado → token de operador huérfano emitido → token root temporal revocado
operador: vault list kv/kes = clave-documentos-2, clave-evidencias, clave-minio, clave-respaldos
operador: vault read kv/kes/clave-documentos-2 → Code: 403 permission denied
```

## Anexo D. ADR-0006: residencia de los documentos, las evidencias y los respaldos

<!-- adr:0006 -->
