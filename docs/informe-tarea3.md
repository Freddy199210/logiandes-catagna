# Informe técnico · Tarea 3

Capa de datos transaccional de LogiAndes · Entregable 3 del proyecto integrador · Autor: Freddy Catagña · Repositorio: https://github.com/Freddy199210/logiandes-catagna (etiqueta `entregable-3`)

<!-- docx:start -->

## 1. Ruta elegida y capa de datos desplegada

Se eligió la **Ruta A: Patroni + etcd en tres máquinas virtuales** de la subred de datos de la Tarea 2 (AWS us-east-2). Es la continuación natural del trabajo anterior: el clúster se crea con los mismos módulos de OpenTofu (`network` y `compute`), el mismo estado remoto cifrado y el mismo bastión, y es lo que el ADR-0002 y el riesgo R-05 de la Tarea 1 ya preveían («Patroni con etcd en 3 nodos»). Todo se desplegó en instancias **t3.micro de la capa gratuita** y sin NAT Gateway; se destruyó al terminar (Anexo A).

**Figura 1.** Capa de datos desplegada y su relación con la red de la Tarea 2

![Capa de datos](diagramas/capa-datos.png){width=16.5}

*Fuente:* elaboración propia (`docs/diagramas/capa_datos.py`).

**Tabla 1.** Cambios sobre la red de la Tarea 2

<!-- tablefont: 8.5 -->
<!-- widths: 3.4,12.6 -->
| Elemento | Cambio y justificación |
|---|---|
| Subredes de datos | Se añadió **us-east-2c** (10.0.22.0/24) con una nueva variable `zonas_datos` del módulo `network`: con tres miembros en tres zonas, etcd conserva el quórum (2 de 3) si cae cualquier zona. Las subredes de aplicación siguen en dos zonas. |
| Salida a S3 | **Endpoint de puerta de enlace de S3** (sin costo) asociado a la tabla de rutas de datos, y regla de salida 443 solo hacia la lista de prefijos de S3. La subred de datos sigue sin ruta a Internet. |
| Instalación de paquetes | Sin NAT Gateway (no es gratuito): con `salida_temporal = true` el **bastión actúa como instancia NAT** (reenvío IP + enmascaramiento con nftables) y las rutas privadas apuntan a su interfaz. Terminada la instalación se aplicó `salida_temporal = false`: se eliminaron 16 recursos (2 rutas y 14 reglas) y se verificó que la subred de datos no alcanza Internet (Anexo B). |
| Grupos de seguridad | `sg-datos`: 5432, 2379-2380 y 8008 solo entre miembros; 5432 solo desde las subredes de aplicación; 8008 desde `sg-app` (health checks de HAProxy); 22 solo desde el bastión. El nodo de restauración tiene su propio grupo, sin acceso al 5432 de los miembros. |

*Fuente:* `infra/modules/network`, `infra/modules/datos` e `infra/envs/dev/salida-temporal.tf`.

## 2. Configuración y decisiones

**Clúster.** PostgreSQL 17.12, Patroni 4.1.5 y pgBackRest 2.60.1 del repositorio oficial PGDG, y etcd 3.4.30 de Ubuntu 24.04. Cada miembro (`pg-a`, `pg-b`, `pg-c`) tiene IP fija (.10 de su subred) para que la configuración de etcd, los certificados y HAProxy sean deterministas. La configuración vive en `data/` (`patroni.yml.tftpl`, `etcd.env.tftpl`, `pgbackrest.conf.tftpl`) y el módulo `infra/modules/datos` la entrega por cloud-init. Parámetros de Patroni: `ttl` 30 s, `loop_wait` 10 s, `maximum_lag_on_failover` 1 MiB, `use_pg_rewind` y `use_slots`; PostgreSQL con `data-checksums`, `wal_log_hints` (requisito de pg_rewind) y `archive_timeout` 60 s.

**Puntos de acceso.** Cada nodo de aplicación ejecuta un HAProxy local en modo TCP: `127.0.0.1:5000` (lectura-escritura) solo envía tráfico al miembro que responde 200 en `GET /primary` de la API de Patroni, y `127.0.0.1:5001` (solo lectura) reparte entre los que responden 200 en `/replica`. Revisión cada 2 s, dos fallos para retirar y `on-marked-down shutdown-sessions`, que corta las sesiones con el primario caído para que los clientes reconecten de inmediato. HAProxy no termina el TLS: el cifrado es de extremo a extremo.

**TLS y autenticación.** OpenTofu genera una CA propia y un certificado por miembro (SAN: su IP, su nombre DNS interno, `localhost` y 127.0.0.1). `ssl = on`, TLS ≥ 1.2 y `password_encryption = scram-sha-256`. Los clientes usan `sslmode=verify-full` con la CA; la replicación y pg_rewind también. El `pg_hba.conf` que administra Patroni (Tabla 2) solo admite TLS + SCRAM, limita cada rol a su base y a su red, y termina con dos reglas de rechazo explícito.

**Tabla 2.** Reglas de `pg_hba.conf` efectivas en el primario

<!-- tablefont: 8.5 -->
<!-- widths: 2.2,2.6,2.6,3.6,5.0 -->
| Tipo | Base | Usuario | Origen | Método y motivo |
|---|---|---|---|---|
| local | all | postgres | socket | peer: Patroni y tareas de respaldo en el propio nodo |
| hostssl | replication | replicador | 10.0.20-22.0/24 y 127.0.0.1/32 | scram-sha-256: replicación entre miembros (la regla local la exige Patroni 4 en modo quórum, ver Sección 4) |
| hostssl | postgres | rewind | 10.0.20-22.0/24 | scram-sha-256: pg_rewind al reincorporar un antiguo primario |
| hostssl | pedidos | app | 10.0.10.0/24, 10.0.11.0/24 | scram-sha-256: solo las subredes de aplicación |
| hostnossl / host | all | all | 0.0.0.0/0 | reject: cualquier otra combinación |

*Fuente:* `data/patroni/patroni.yml.tftpl` y `data/evidencias/03-acceso-seguro.log`.

**Secretos.** Ninguno está en Git ni en `user_data`. OpenTofu genera las contraseñas, la clave de cifrado del repositorio y las claves TLS, y las guarda en **Parameter Store** (SecureString, nivel estándar gratuito) bajo `/logiandes/dev/datos/`; cada nodo las lee al arrancar con su rol de IAM y las escribe con permisos 0600/0640. Así se atiende la acción de R-07 de la Tarea 1 («Parameter Store con KMS»). El estado de OpenTofu, que también las contiene, está cifrado con AES-GCM.

**pgBackRest.** Repositorio en S3 (provisional hasta la Tarea 4), con **doble cifrado**: `aes-256-cbc` del lado del cliente y SSE-S3 en el bucket, que además bloquea el acceso público y rechaza conexiones sin TLS. Las credenciales son temporales, del rol de la instancia (`repo1-s3-key-type=auto`, IMDSv2). El WAL se archiva de forma **continua y asíncrona** (`archive-async`, cola local en `/var/spool/pgbackrest`) para que la latencia de S3 no frene los COMMIT. Retención: 2 completos y 7 diferenciales (ventana de PITR de unas dos semanas). Dos *timers* de systemd lanzan el completo semanal y el diferencial diario en los tres miembros, pero el script solo actúa en el primario vigente, así que el respaldo sigue al líder después de una conmutación. El nodo de restauración tiene un rol de **solo lectura** sobre el repositorio.

## 3. Evidencias del clúster y del repositorio

```
+ Cluster: pg-pedidos (7714894882029613793) +----+-------------+-----+------------+-----+
| Member | Host       | Role    | State     | TL | Receive LSN | Lag | Replay LSN | Lag |
| pg-a   | 10.0.20.10 | Replica | streaming |  1 |   0/F000060 |   0 |  0/F000060 |   0 |
| pg-b   | 10.0.21.10 | Replica | streaming |  1 |   0/F000060 |   0 |  0/F000060 |   0 |
| pg-c   | 10.0.22.10 | Leader  | running   |  1 |             |     |            |     |
etcd: pg-a, pg-b, pg-c started (3.4.30); líder Raft pg-a
```

```
stanza: logiandes   status: ok   cipher: aes-256-cbc
  wal archive min/max (17): 000000010000000000000001/00000005000000000000003F
  full backup: 20261203-022106F                        database size: 29.9MB   repo1: 3.6MB
  diff backup: 20261203-022106F_20261203-080348D       (lanzado por el timer diario a las 08:03 UTC)
  diff backup: 20261203-022106F_20261203-134738D       database size: 139.3MB  repo1: 21.2MB
```

El respaldo diferencial de las 08:03 UTC lo lanzó el *timer* sin intervención, lo que confirma la programación. Las pruebas de acceso (Anexo B) dieron el resultado esperado en todos los casos: TLS 1.3 con `scram-sha-256:app` por el punto rw; el punto ro llega a las réplicas y rechaza escrituras; se rechazan la conexión sin TLS, el superusuario desde la red de aplicación, el rol `app` hacia otra base y una contraseña incorrecta; el bastión no alcanza el puerto 5432, y la subred de datos no tiene salida a Internet pero sí llega a S3 por el endpoint (`pgbackrest check` correcto).

## 4. Experimentos de conmutación por error

**Método.** El script `experimento-failover.ps1` (reproducible) fija el modo en Patroni (`synchronous_mode=false` para asíncrono, `synchronous_mode=quorum` con `synchronous_node_count=1` para síncrono, que produce `synchronous_standby_names = ANY 1 ("pg-b","pg-c")`), lanza el generador en `nodo-a-1` contra el HAProxy local y, con la carga activa, **apaga abruptamente la VM primaria** con `sysrq-o` (equivale a desconectarla: sin cierre ordenado). El generador (`generador_carga.py`, especificación de la Guía 3) usa 4 hilos, inserta filas con un identificador secuencial asignado por el cliente, una transacción por fila, y anota cada confirmación (`acks.csv`) y el último identificador confirmado (`ultimo_ack.txt`). Definiciones: **RTO** = primera escritura confirmada por el nuevo primario − instante de la caída; **RPO** = identificadores confirmados al cliente que no existen en el nuevo primario (`medir_rpo.py` compara la lista exacta; la fórmula de la Guía, `ULTIMO_ACK − count(*)`, solo es exacta con un hilo porque cuenta también los identificadores «en duda»). Los relojes de los nodos están sincronizados con Amazon Time Sync (desfase < 3 µs, Anexo C). Un miembro sobreviviente registra `patronictl list` cada segundo.

**Tabla 3.** Resultados de las corridas válidas

<!-- tablefont: 8.5 -->
<!-- widths: 5.6,3.4,3.4,3.6 -->
| Métrica | async-1 | async-2 | sync-1 (ANY 1) |
|---|---|---|---|
| Primario apagado → nuevo líder | pg-b → pg-a | pg-b → pg-a | pg-a → pg-b |
| COMMIT confirmados durante la corrida | 350 242 | 352 121 | 195 624 |
| Promoción del nuevo líder (monitor, desde la caída) | 24,5 s | 24,1 s | 38,0 s |
| **RTO medido** (primera escritura aceptada) | **28,3 s** | **27,5 s** | **38,5 s** |
| **Escrituras confirmadas perdidas (RPO)** | **0** | **0** | **0** |
| Transacciones en duda (sin ACK) / confirmadas después | 4 / 0 | 4 / 0 | 4 / 0 |
| Latencia del COMMIT p50 / **p95** / p99 | 2,71 / **3,65** / 4,39 ms | 2,75 / **3,67** / 4,26 ms | 3,98 / **4,40** / 5,33 ms |
| Rendimiento estable (4 hilos) | 1 451 COMMIT/s | 1 436 COMMIT/s | 995 COMMIT/s |
| Antiguo primario al volver | réplica, **con pg_rewind** (142 s) | réplica, **con pg_rewind** (146 s) | réplica, sin divergencia (146 s) |

*Fuente:* `data/evidencias/resumen-failover.md` y carpetas `failover-*` (generado por `analizar.py`).

**Figura 2.** Escrituras confirmadas por segundo alrededor de la caída (async-1 y sync-1)

![async-1](diagramas/failover-async-1.png){width=15.5}

![sync-1](diagramas/failover-sync-1.png){width=15.5}

*Fuente:* `data/scripts/analizar.py` a partir de `acks.csv` y del monitor de Patroni.

**Figura 3.** Distribución de la latencia del COMMIT en régimen estable

![latencias](diagramas/latencia-async-sync.png){width=15.5}

*Fuente:* `data/scripts/analizar.py`; un punto marca el p95 de cada corrida.

**Análisis.** (1) **El RTO lo domina el TTL del líder, no el modo.** El primario renueva la clave de líder en etcd cada 10 s (`loop_wait`) con vida de 30 s (`ttl`); tras el apagado, la clave expira entre 20 y 30 s después, según en qué punto del ciclo ocurra la caída, y HAProxy detecta al nuevo primario en ≈ 4 s más. Los logs lo confirman: en async-2 la promoción fue a los 23,7 s y en sync-1 a los 34,5 s, que corresponde a una caída justo después de una renovación. Con una sola corrida síncrona, la diferencia de ≈ 10 s no puede atribuirse al modo de replicación; el intervalo esperable en ambos modos es de 24 a 38 s. (2) **RPO 0 en ambos modos, pero por razones distintas.** En síncrono es una garantía: Patroni solo promueve a un miembro del quórum y cada COMMIT esperó a una réplica. En asíncrono fue una coincidencia favorable: en las dos corridas **pg_rewind encontró WAL del antiguo primario que nunca llegó a las réplicas** («servers diverged at WAL location 0/33D4DB58»), es decir, hubo trabajo que el nuevo primario no tenía. Correspondía a las 4 transacciones en vuelo, que no se confirmaron al cliente; con más carga o más latencia entre zonas, esa ventana incluiría transacciones ya confirmadas. (3) **El costo del modo síncrono** es +0,75 ms en el p95 (+20 %) y −31 % de rendimiento por conexión con 4 hilos: cada COMMIT espera un viaje de ida y vuelta entre zonas. Frente al presupuesto de 400 ms de la API es despreciable (≈ 0,2 %). (4) **Reincorporación:** el antiguo primario arranca, Patroni detecta que perdió el liderazgo y, si su línea de tiempo divergió, ejecuta pg_rewind automáticamente (≈ 6 s) y vuelve como réplica en *streaming*; sin divergencia (síncrono) solo sigue al nuevo líder. Los ≈ 145 s incluyen el arranque de la VM.

**Hallazgos durante el experimento.** (a) Una primera corrida se descartó: por un error del orquestador el generador terminó antes de la caída (la conmutación ocurrió, pero sin carga; queda en la línea de tiempo 1 del historial de Patroni). Se corrigió el lanzamiento en segundo plano (`setsid … < /dev/null`) y se repitió. (b) En modo quórum, Patroni 4 abre en cada réplica una conexión de replicación a su propio PostgreSQL por 127.0.0.1; `pg_hba` no la permitía y el log creció 50 MB en 10 h sin afectar al servicio. Se añadió la regla mínima `hostssl replication replicador 127.0.0.1/32` (Tabla 2).

## 5. Restauración a un punto en el tiempo

**Procedimiento** (`pitr.ps1`). Con 50 000 pedidos en el primario y una carga de fondo de ≈ 20 escrituras/s en otra tabla, se tomaron las consultas de control (conteo, suma de totales y huella md5 de todas las filas) y se registró el instante objetivo **T = 13:45:40.506813 UTC** con el reloj de la base. A las 13:45:46.688 se ejecutó el error humano `DELETE FROM pedidos WHERE creado < now()` (faltó `AND estado = 'cancelado'`): **50 000 filas borradas**. Se forzó el cambio de segmento WAL, se esperó a que estuviera archivado y se restauró en el **nodo aislado** `pg-restauracion` con `pgbackrest restore --type=time --target=T --target-exclusive --target-action=promote`, arrancando PostgreSQL solo en localhost, sin TLS de clúster y con `archive_mode = off` (no debe escribir en el repositorio; su rol de IAM tampoco lo permite).

**Tabla 4.** Resultado de la restauración PITR

<!-- tablefont: 8.5 -->
<!-- widths: 6.0,10.0 -->
| Medida | Resultado |
|---|---|
| Conjunto restaurado | Diferencial `…080348D` (109,2 MB, 1 320 archivos) + WAL desde 08:03 hasta T |
| Tiempo de copia (pgBackRest desde S3) | 12,2 s |
| Tiempo de recuperación (reproducción del WAL y promoción) | 4,3 s (la reproducción en sí, 2,3 s) |
| **Tiempo total de restauración** | **16,5 s** |
| Punto de parada | «recovery stopping before commit of transaction 1331636, time 13:45:40.532» ; última transacción aplicada 13:45:40.480 |
| Consultas de control | **Idénticas** al estado previo al error: 50 000 pedidos, suma 12 476 852,32, md5 `af6e9102…5655`, mismos conteos por estado |
| Escrituras legítimas posteriores a T | 0 en la copia restaurada; en producción siguieron llegando 1 097 hasta el final de la prueba |

*Fuente:* `data/evidencias/pitr-20261203-084453/`.

La copia restaurada contiene exactamente los datos anteriores al error. El RPO de la restauración es el intervalo entre T y el error: **6,2 s**, que corresponde a escrituras legítimas a la tabla dañada que no están en la copia. Como la restauración se hizo en un entorno aislado y el error solo afectó a `pedidos`, el procedimiento correcto no es reemplazar la base de producción (se perderían las 1 097 escrituras posteriores de otras tablas), sino reinsertar desde la copia las filas borradas, lo que deja el RPO efectivo en cero para el resto del sistema. Para un T aún más preciso se puede usar `--type=xid` con el identificador de la transacción dañina, que se obtiene del WAL con `pg_waldump`.

## 6. Comparación con los objetivos y decisión

**Tabla 5.** Objetivos de la Tarea 1 frente a los valores medidos

<!-- tablefont: 8 -->
<!-- widths: 2.9,2.4,2.6,2.3,1.5,4.3 -->
| Prueba | Objetivo (Tarea 1) | Medido (asíncrono) | Medido (síncrono) | ¿Cumple? | Acción |
|---|---|---|---|---|---|
| RTO ante caída del primario | ≤ 30 min | 28,3 s y 27,5 s | 38,5 s | Sí (≈ 2 %) | Ninguna obligatoria. Bajar `ttl` a 20 s ahorraría ≈ 10 s con más riesgo de conmutaciones espurias; no se justifica. |
| RPO ante caída del primario | ≤ 1 min | 0 escrituras en 2 corridas, pero con WAL divergente (pérdida posible) | 0 (garantizado por diseño) | Sí | Adoptar el quórum ANY 1 (ADR-0005). |
| Latencia p95 de escritura | < 400 ms (API) | 3,65 y 3,67 ms | 4,40 ms | Sí (≈ 1 %) | Ninguna; vigilar p95 > 20 ms. |
| RTO de restauración PITR | ≤ 4 h (borrado o desastre, Tabla 4) | 16,5 s con 109 MB | — | Sí | Extrapolar con el tamaño real (ver abajo); simulacro mensual. |
| RPO de restauración PITR | ≤ 5 min | 6,2 s (T a 26 ms de la última transacción buena) | — | Sí | Reinserción selectiva desde la copia aislada; `--type=xid` cuando se conozca la transacción. |

*Fuente:* Secciones 4 y 5; objetivos de la Tabla 4 del documento de arquitectura y SLO-01.

**Análisis de las diferencias.** Todos los objetivos se cumplen con un margen de dos órdenes de magnitud, lo que obliga a una lectura crítica en tres puntos. Primero, el RTO medido es el de la **conmutación automática**; el objetivo de 30 min se fijó en la Tarea 1 pensando en un *runbook* manual (R-05), que Patroni vuelve innecesario: el RTO de 30-40 s consume menos del 2 % del presupuesto de error mensual de SLO-01 (≈ 43 min). Segundo, el RPO 0 asíncrono **no es una propiedad del sistema**: el pg_rewind de ambas corridas muestra que el antiguo primario tenía WAL que nadie más había recibido; por eso la decisión no se basa en el resultado observado sino en la garantía. Tercero, el RTO de restauración depende linealmente del tamaño: con el rendimiento medido en una t3.micro (≈ 9 MB/s de copia desde S3, `process-max=2`), una base de 50 GB (supuesto) tardaría ≈ 1 h 35 min más la reproducción del WAL desde el último diferencial, todavía dentro de 4 h; con una instancia de producción y `process-max=8` se estima por debajo de 20 min. Este supuesto debe verificarse en el simulacro mensual con el tamaño real. Queda **sin cumplir el diseño original de copia fuera de la región** (ADR-0002, bucket en us-east-1), porque la cuenta del curso solo permite us-east-2: un desastre regional hoy perdería el repositorio. Se registra como riesgo y se atiende en la Tarea 4.

**ADR-0005 (modo de replicación).** Se adopta la **replicación síncrona por quórum ANY 1** como modo por defecto, con `synchronous_commit = local` solo para roles que escriben datos reconstruibles o ya protegidos por una cola, y `synchronous_mode_strict = false` para priorizar la disponibilidad si caen las dos réplicas (con alerta). La compensación medida es asimétrica: +0,75 ms de p95 frente a la garantía de no perder pedidos confirmados. El enunciado pedía el nombre `0004-modo-de-replicacion.md`, pero ADR-0004 ya existía desde la Tarea 1; para mantener identificadores estables se registró como `docs/adr/0005-modo-de-replicacion.md` (Anexo D).

**Tabla 6.** Actualización de la revisión Well-Architected

<!-- tablefont: 8.5 -->
<!-- widths: 1.4,4.6,2.2,7.8 -->
| ID | Riesgo | Estado | Evidencia o acción pendiente |
|---|---|---|---|
| R-01 | Sin réplica ni copia fuera del sitio | Alto → **Medio** | Réplicas en 3 zonas, WAL continuo y respaldos cifrados en S3; falta la copia fuera de la región (Tarea 4). |
| R-04 | Restauración nunca probada | Alto → **Medio** | PITR medido y verificado; falta el simulacro mensual automatizado (PF). |
| R-05 | Conmutación manual | Medio → **Cerrado** | Patroni conmuta solo en 27-38 s y reincorpora con pg_rewind. |
| R-08 | Cifrado no verificado | Medio → **Bajo** | TLS `verify-full` + SCRAM, EBS cifrado, repositorio cifrado en cliente y en S3; falta la política como código. |
| R-17 (nuevo) | etcd y la API REST de Patroni sin TLS dentro de `sg-datos` | **Medio** | Habilitar TLS en etcd y en la API de Patroni (Tarea 4, con Vault). |
| R-18 (nuevo) | Repositorio de respaldos en la misma región | **Medio** | La SCP impide us-east-1; copiar a MinIO en otro dominio de fallo (Tarea 4). |

*Fuente:* `docs/revision-well-architected.md` (sección de actualización de la Tarea 3).

## Referencias

Kleppmann, M. (2017). *Designing data-intensive applications* (caps. 5 y 7). O'Reilly Media.

Patroni. (s.f.). *Replication modes* y *YAML configuration settings*. Recuperado el 2 de diciembre de 2026, de https://patroni.readthedocs.io/en/latest/

pgBackRest. (s.f.). *User guide* y *Configuration reference*. Recuperado el 2 de diciembre de 2026, de https://pgbackrest.org/

PostgreSQL Global Development Group. (s.f.). *PostgreSQL 17 documentation: High availability, load balancing, and replication; Continuous archiving and point-in-time recovery*. Recuperado el 2 de diciembre de 2026, de https://www.postgresql.org/docs/17/

<!-- pagebreak -->

## Anexo A. Despliegue, salida temporal y destrucción

```
tofu plan  -> Plan: 120 to add, 0 to change, 0 to destroy.
tofu apply -> Apply complete! Resources: 120 added, 0 changed, 0 destroyed.
Retiro de la salida temporal -> Plan: 0 to add, 1 to change, 16 to destroy.  (rutas y reglas temporales; source_dest_check)
tofu fmt -check / tofu validate / tflint --recursive  -> sin hallazgos
tofu destroy -> Destroy complete! Resources: 104 destroyed.
Después: 0 instancias, 0 volúmenes, 0 balanceadores, 0 IP elásticas, 0 parámetros; solo queda el bucket del estado.
Paquetes: postgresql-17 17.12; patroni 4.1.5; pgbackrest 2.60.1; etcd-server 3.4.30
```

## Anexo B. Pruebas de acceso (extracto de `03-acceso-seguro.log`)

```
rw 127.0.0.1:5000  -> 10.0.22.10|f|scram-sha-256:app|TLSv1.3 TLS_AES_256_GCM_SHA384
ro 127.0.0.1:5001  -> 10.0.20.10|t   10.0.21.10|t
INSERT por ro      -> ERROR: cannot execute INSERT in a read-only transaction
sslmode=disable    -> FATAL: pg_hba.conf rejects connection ... "app", database "pedidos", no encryption
postgres remoto    -> FATAL: pg_hba.conf rejects connection ... user "postgres", database "postgres", SSL encryption
app -> base postgres -> FATAL: pg_hba.conf rejects connection ... user "app", database "postgres", SSL encryption
clave incorrecta   -> FATAL: password authentication failed for user "app"
bastión -> 5432    -> sin conexión (filtrado por grupos de seguridad)
datos -> Internet  -> curl: (28) Connection timed out  (sin salida a Internet)
datos -> S3        -> pgbackrest check: WAL segment ... successfully archived ... check command end: completed successfully
Rutas de datos     -> 10.0.0.0/16 local; pl-7ba54012 (S3) por vpce-08e77d08d8f5555e0
```

## Anexo C. Registros de la conmutación (async-2 y sync-1)

```
reloj cliente: System time 0.000001338 seconds slow of NTP time (169.254.169.123)
reloj líder:   System time 0.000002395 seconds fast of NTP time
cliente: error_escritura id=3101389 OperationalError: consuming input failed: EOF detected   (HAProxy corta la sesión)
nuevo líder: INFO: promoted self to leader by acquiring session lock
antiguo primario (async): running pg_rewind from pg-a ... servers diverged at WAL location 0/33D4DB58 on timeline 4
                          rewinding from last common checkpoint at 0/310000B8 ... pg_rewind: Done! ... starting as a secondary
sync-1 antes de la caída: pg-b, pg-c = Quorum Standby;  synchronous_standby_names = ANY 1 ("pg-b","pg-c")
Historial de Patroni: TL1 pg-c->pg-b (corrida descartada), TL2 pg-b->pg-a (async-1), TL3 pg-a->pg-b (sync-1), TL4 pg-b->pg-a (async-2)
```

## Anexo D. ADR-0005: modo de replicación de la base transaccional

<!-- adr:0005 -->
