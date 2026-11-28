# ADR-0004: Desacoplar la ingesta de rastreo y la facturación mediante colas

Estado: Aceptado      Fecha: 2026-11-28

## Contexto

Hoy la ingesta de posiciones escribe directamente en la base y escalarla requiere un ticket de 2 h. Con la flota triplicada se esperan ≈ 35 mensajes/s y ráfagas de ≈ 170 mensajes/s cuando muchos vehículos recuperan cobertura. La facturación depende del servicio web del SRI, que no ofrece un SLA, y cada comprobante debe autorizarse una sola vez. Los objetivos aplicables son SLO-02 (ingesta 99,5 %), SLO-03 (posición con ≤ 60 s de antigüedad) y SLO-04 (98 % de comprobantes autorizados en ≤ 30 min), además de la meta de elasticidad: escalar de 2 a 6 nodos en ≤ 5 min.

## Alternativas consideradas

1. **Llamadas síncronas** (la app escribe en la base; pedidos llama al SRI en línea). Ventajas: simple y con consistencia inmediata. Desventajas: las ráfagas llegan directamente a la base; un corte del SRI bloquea la confirmación de entregas; no hay una señal natural para escalar.
2. **Apache Kafka (Amazon MSK).** Ventajas: alto rendimiento, orden por partición y reproducción de eventos. Desventajas: costo mínimo elevado y operación compleja para ≈ 170 mensajes/s; no entra en la capa gratuita.
3. **RabbitMQ autoadministrado.** Ventajas: código abierto, flexible y portable. Desventajas: un clúster de tres nodos que operar; si se usa un solo nodo, se convierte en punto único de falla.
4. **Amazon SQS** (la elegida): cola estándar para posiciones y cola FIFO con deduplicación para facturación.

## Decisión

Adoptaremos Amazon SQS. La API de ingesta del servicio de Rastreo validará cada lote de posiciones, lo publicará en la cola estándar `posiciones-gps` y responderá HTTP 202. Un consumidor del mismo servicio escribirá por lotes en la base de rastreo. El grupo de autoescalado del consumidor escalará entre 2 y 6 instancias según la antigüedad del mensaje más viejo y la profundidad de la cola. El servicio de Pedidos publicará el evento «pedido entregado» en la cola FIFO `comprobantes.fifo`, con el identificador del pedido como clave de deduplicación. El servicio de Facturación la consumirá con reintentos idempotentes hacia el SRI. Ambas colas tendrán una cola de mensajes fallidos (DLQ) tras cinco intentos y alertas sobre ella. La aplicación móvil reintentará con espera exponencial y jitter.

## Consecuencias

(+) Las ráfagas se convierten en trabajo pendiente en lugar de errores; la base de rastreo recibe escrituras por lotes a ritmo constante.
(+) La profundidad de la cola es la señal de escalado: elasticidad sin intervención humana.
(+) Un corte del SRI no impide confirmar entregas; los comprobantes se autorizan al restablecerse el servicio.
(−) Consistencia eventual: el portal muestra posiciones con hasta 60 s de retraso.
(−) La cola estándar puede entregar duplicados y desordenar mensajes; el consumidor descarta duplicados por (vehículo, marca de tiempo).
(−) La cola FIFO limita el rendimiento por grupo de mensajes, lo que es suficiente para ≈ 2.500 comprobantes/día.
(−) Dependencia de un servicio propietario; la interfaz de mensajería se abstrae para poder migrar a RabbitMQ si fuera necesario.

## Cumplimiento

- Prueba de carga k6 que triplica la tasa nominal y genera una ráfaga de 170 mensajes/s: el grupo pasa de 2 a 6 nodos en ≤ 5 min, la antigüedad del mensaje más viejo vuelve a < 60 s y luego regresa a 2 nodos.
- Prueba de idempotencia contra el ambiente de pruebas del SRI: el mismo evento enviado dos veces produce un solo comprobante autorizado.
- Alerta si la DLQ tiene mensajes o si la antigüedad del mensaje más viejo supera 5 min.
