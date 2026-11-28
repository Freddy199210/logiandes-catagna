# ADR-0001: Adoptar una arquitectura basada en servicios

Estado: Aceptado      Fecha: 2026-11-28

## Contexto

LogiAndes tiene cuatro dominios bien delimitados: pedidos, rastreo, facturación y portal. Las características prioritarias son la disponibilidad (SLO-01: 99,9 %), la recuperabilidad y la elasticidad del rastreo; la gerencia exige además desplegabilidad: al menos un despliegue semanal por servicio. Los perfiles de carga son muy distintos: el rastreo recibe un flujo continuo de escrituras pequeñas (≈ 12 mensajes/s hoy, ≈ 170 en pico), mientras que pedidos y facturación son transaccionales y de menor volumen. El equipo es pequeño y el curso exige una solución implementable con herramientas de código abierto o con la capa gratuita.

## Alternativas consideradas

1. **Monolito modular.** Ventajas: el más simple de construir, probar y operar; transacciones locales; un solo despliegue. Desventajas: todo se despliega junto, lo que frena la frecuencia de entregas, y el rastreo no puede escalar sin escalar también los pedidos; un fallo de memoria en un módulo afecta a todos.
2. **Microservicios con una base de datos por servicio.** Ventajas: máxima independencia de despliegue y escalado; aislamiento fuerte de fallos. Desventajas: muchas bases y canalizaciones que operar, consistencia distribuida (sagas), observabilidad compleja y un costo que el equipo y el presupuesto no sostienen hoy.
3. **Arquitectura basada en servicios.** Cuatro servicios de dominio de grano grueso, desplegables por separado, que comparten la base transaccional con un esquema por servicio; el rastreo tiene un almacén propio. Ventajas: despliegue y escalado independientes donde importan, sin el costo operativo de los microservicios. Desventajas: la base compartida acopla los esquemas y es un dominio de fallo común para pedidos y facturación.

## Decisión

Adoptaremos una arquitectura basada en servicios con cuatro servicios: Pedidos, Rastreo, Facturación y el Portal (aplicación de una sola página). Pedidos y Facturación compartirán un clúster PostgreSQL con esquemas separados (`pedidos`, `facturacion`) y credenciales distintas; ningún servicio leerá el esquema de otro. Rastreo tendrá su propia base (PostgreSQL + TimescaleDB). Los servicios se comunicarán mediante API REST síncronas en las consultas y mediante colas en la ingesta de posiciones y en la facturación (ADR-0004). Cada servicio tendrá su propio repositorio de código o módulo, su canalización y su imagen Docker.

## Consecuencias

(+) Cada servicio se despliega sin coordinar con los demás, lo que habilita la meta de despliegues semanales.
(+) El rastreo escala de 2 a 6 nodos sin tocar pedidos ni facturación.
(+) Transacciones locales dentro de cada servicio; menos consistencia distribuida que en microservicios.
(−) La base transaccional es un dominio de fallo compartido por pedidos y facturación; se mitiga con la réplica (ADR-0002).
(−) Un cambio de esquema mal coordinado puede afectar a otro servicio; se exige que las migraciones sean compatibles hacia atrás (expandir y luego contraer).
(−) Si un dominio crece mucho, podría necesitar dividirse más adelante; se registrará en un nuevo ADR.

## Cumplimiento

- Función de aptitud con ArchUnit en el pipeline: falla si la capa web accede directamente a los repositorios o si un servicio importa clases de otro.
- Verificación en la base: cada servicio se conecta con un rol que solo tiene permisos sobre su esquema; una prueba de integración comprueba que el acceso cruzado es rechazado.
- Métricas DORA de la canalización: frecuencia de despliegue por servicio ≥ 1 por semana y tasa de fallo de cambios ≤ 15 %.
