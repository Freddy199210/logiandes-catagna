# ADR-0005: Modo de replicación de la base transaccional

Estado: Aceptado      Fecha: 2026-12-03

> Nota de numeración: el enunciado de la Tarea 3 pide registrar este ADR como `0004-modo-de-replicacion.md`, pero el identificador ADR-0004 ya estaba asignado desde la Tarea 1 (integración asíncrona con colas). Para conservar identificadores estables entre entregas (convención del repositorio) se registra como ADR-0005.

## Contexto

La base transaccional (pedidos y facturación) corre en un clúster PostgreSQL 17 de tres miembros gestionado por Patroni 4.1 con etcd, uno por zona de us-east-2 (ADR-0002, R-05). Sus objetivos ante la falla de una zona son RTO ≤ 30 min y RPO ≤ 1 min (Tabla 4 del documento de arquitectura), y la API de pedidos debe mantener p95 < 400 ms (SLO-01). El ADR-0002 aceptó la replicación asíncrona y advirtió que «puede perder hasta unos segundos de transacciones al conmutar».

En la Tarea 3 se midió, bajo carga (4 hilos, ≈ 1 000-1 500 COMMIT/s) y con apagado abrupto de la VM primaria, cada modo de replicación (`informe-tarea3.md`, Sección 4):

| Medida | Asíncrono (2 corridas) | Síncrono, quórum ANY 1 |
|---|---|---|
| RTO visto por el cliente | 28,3 s y 27,5 s | 38,5 s |
| Escrituras confirmadas perdidas | 0 y 0 | 0 |
| Latencia p95 del COMMIT | 3,65 ms y 3,67 ms | 4,40 ms |
| Rendimiento en régimen estable | 1 451 y 1 436 COMMIT/s | 995 COMMIT/s (−31 %) |
| Reincorporación del antiguo primario | pg_rewind (WAL divergente) | sin divergencia |

Aunque el modo asíncrono no perdió escrituras confirmadas en estas corridas, `pg_rewind` encontró WAL del antiguo primario que nunca llegó a las réplicas: la pérdida es posible y depende del instante de la caída; con más carga o con un retraso de red entre zonas, crece. Que no se observe pérdida en dos corridas no prueba que no exista.

## Alternativas consideradas

1. **Asíncrono en todo el clúster** (situación del ADR-0002). Ventajas: la menor latencia y el mayor rendimiento; una réplica caída no afecta al primario. Desventajas: RPO > 0 no acotado por diseño (solo por `maximum_lag_on_failover` = 1 MiB); un pedido confirmado al cliente puede desaparecer tras la conmutación.
2. **Síncrono con una réplica fija** (`synchronous_mode: true`, FIRST 1). Ventajas: RPO 0. Desventajas: si esa réplica concreta falla, las escrituras esperan hasta que Patroni elige otra; liga la latencia a una sola zona.
3. **Síncrono por quórum ANY 1 entre dos réplicas** (`synchronous_mode: quorum`, `synchronous_node_count: 1`). Ventajas: RPO 0 para toda transacción confirmada; tolera la caída de cualquiera de las dos réplicas sin bloquear (confirma la que responda primero); Patroni solo promueve un miembro del quórum. Desventajas: +0,75 ms de p95 y −31 % de rendimiento por conexión medidos; si caen las dos réplicas, con `synchronous_mode_strict: false` el primario sigue aceptando escrituras en modo degradado (RPO > 0 temporal).
4. **Mixto por tipo de transacción** (`synchronous_commit` por sesión o por rol): quórum para pedidos y facturación, `local` para datos reconstruibles (bitácoras, eventos de rastreo ya protegidos por la cola SQS).

## Decisión

Se adopta la **replicación síncrona por quórum ANY 1** (alternativa 3) como modo por defecto del clúster, con la **excepción por tipo de transacción** de la alternativa 4: el rol de los procesos que escriben datos reconstruibles o idempotentes (auditoría, réplicas de eventos que ya están en una cola) usa `SET synchronous_commit = local`. Los pedidos y los comprobantes electrónicos siempre se confirman con quórum. Se mantiene `synchronous_mode_strict: false`: ante la pérdida simultánea de las dos réplicas se prioriza la disponibilidad (SLO-01) y se alerta de inmediato.

La razón es la asimetría de la compensación medida: el costo del modo síncrono es de décimas de milisegundo frente a un presupuesto de 400 ms (0,2 %), y el beneficio es eliminar la pérdida de pedidos ya confirmados al cliente, que el negocio identificó como el impacto principal (PN-2). El rendimiento por conexión baja un 31 %, pero se compensa con más conexiones concurrentes (el cuello de botella es la espera de red entre zonas, no la CPU).

## Consecuencias

(+) RPO 0 para pedidos y facturación ante la caída del primario o de su zona; el RPO ≤ 1 min de la Tarea 1 se cumple con holgura.
(+) El RTO medido (≈ 30-40 s) está muy por debajo de 30 min y consume menos del 2 % del presupuesto de error mensual de SLO-01 (≈ 43 min).
(−) El RTO de 27-38 s lo determina sobre todo el TTL del líder (expira entre 20 y 30 s después de su última renovación) más la detección de HAProxy, no el modo: la corrida síncrona coincidió con una renovación reciente (promoción a los 34,5 s contra 23,7 s). Bajarlo exige reducir `ttl`/`loop_wait`, con riesgo de conmutaciones espurias; se repetirán más corridas síncronas en el Proyecto Final para estimar su variabilidad.
(−) Si una de las tres zonas cae, el clúster queda con una réplica: un segundo fallo deja al primario en modo degradado sin réplica síncrona. Se vigila con una alerta.
(−) Las transacciones con `synchronous_commit = local` pueden perderse en una conmutación; solo se permite para datos reconstruibles y debe declararse en el código del servicio.

## Cumplimiento

- Función de aptitud: `experimento-failover.ps1` en el Proyecto Final y trimestralmente; criterio: 0 escrituras confirmadas perdidas con `synchronous_mode=quorum`, RTO < 60 s.
- Alertas: `pg_stat_replication` con < 1 réplica en estado `quorum`/`sync` durante > 60 s; retraso de replicación > 1 MiB; latencia p95 del COMMIT > 20 ms.
- Revisión de código: toda sentencia `SET synchronous_commit` fuera de los roles autorizados falla la revisión.
