# ADR-0002: Elegir la estrategia de recuperación ante desastres por servicio

Estado: Aceptado      Fecha: 2026-11-28

## Contexto

En el último incidente el respaldo consistente más reciente era de las 02:00, el desastre ocurrió a las 08:00 y el servicio volvió a las 10:30: RPO efectivo de 6 h y RTO de 2 h 30 min. El negocio acepta perder, como máximo, los últimos 5 minutos de datos ante un desastre. Los objetivos fijados en la Sección 3 son:

- Base transaccional: RTO ≤ 30 min y RPO ≤ 1 min ante la falla de una zona; RTO ≤ 4 h y RPO ≤ 5 min ante un desastre regional.
- Datos de rastreo: RTO ≤ 2 h y RPO ≤ 5 min (zona); RTO ≤ 8 h y RPO ≤ 5 min (región).
- Objetos: RPO 0 ante la falla de una zona; RTO ≤ 4 h y RPO ≤ 15 min ante un desastre regional o un borrado accidental; los comprobantes se pueden regenerar desde la base y volver a descargar del SRI, así que la pérdida de datos de negocio sigue siendo ≤ 5 min.

El RTO zonal de la base transaccional debe caber en el presupuesto de error de SLO-01 (≈ 43 min/mes). El presupuesto es limitado (≤ USD 600/mes) y la solución debe implementarse en las Tareas 3 y 4.

## Alternativas consideradas

1. **Solo respaldo y restauración** (respaldo diario y restauración en otra zona). Ventajas: el más barato y simple. Desventajas: es la situación actual mejorada; el RPO seguiría en horas y el RTO superaría 30 min. No cumple los objetivos de la base transaccional.
2. **Pilot light en us-east-1**: base replicada en la segunda región y cómputo apagado, listo para encenderse. Ventajas: RTO regional < 1 h. Desventajas: réplica entre regiones permanente, con costo y complejidad de red, para un evento poco probable; además mantiene datos personales vivos fuera de la región principal.
3. **Warm standby multirregión**: una copia reducida de todo el sistema activa en la segunda región. Ventajas: RTO regional de minutos. Desventajas: casi duplica el costo y la operación.
4. **Activo-activo multirregión**. Ventajas: RTO y RPO cercanos a cero. Desventajas: exige replicación multimaestro y resolver conflictos; muy por encima de la necesidad y del presupuesto.
5. **Estrategia combinada por servicio** (la elegida): réplica en caliente dentro de la región y respaldo y restauración entre regiones.

## Decisión

Adoptaremos una estrategia diferenciada por servicio:

- **Base transaccional (pedidos y facturación):** réplica en caliente dentro de la región. Una réplica en la otra zona recibe la replicación en flujo de PostgreSQL. WAL-G archiva el WAL de forma continua (`archive_timeout = 60 s`) y toma un respaldo base diario directamente en un bucket de us-east-1, de modo que un desastre regional no pierde más de 1 a 2 minutos de datos. Al principio la conmutación será manual, mediante un runbook probado, y luego automática con Patroni (R-05).
- **Datos de rastreo:** respaldo y restauración frecuentes. Respaldo base diario más WAL cada 5 min (`archive_timeout = 300 s`) en el bucket de us-east-1. Las posiciones aún no procesadas quedan a salvo en la cola SQS (retención de 4 días) y en la aplicación móvil (24 h).
- **Objetos:** S3 con versionado, Object Lock en modo gobernanza para los comprobantes y replicación entre regiones a us-east-1 con RTC (15 min).
- **Desastre regional:** respaldo y restauración en us-east-1 a partir de los respaldos y el WAL archivados allí, con la infraestructura recreada por OpenTofu (ADR-0003).
- **Servicios sin estado y portal:** redespliegue desde las imágenes versionadas y el código de infraestructura.

## Consecuencias

(+) El RPO de la base transaccional baja de 6 h a ≤ 1 min ante la falla de una zona y a ≤ 5 min ante un desastre regional; el RTO zonal baja a ≤ 30 min.
(+) El costo adicional se limita a una réplica y al almacenamiento de respaldos; no hay cómputo activo en una segunda región.
(+) Los respaldos inmutables protegen también contra borrados accidentales y ransomware.
(−) Un desastre regional costará hasta 4 h de servicio, más que el presupuesto mensual de SLO-01; se acepta como evento excepcional.
(−) La replicación asíncrona puede perder hasta unos segundos de transacciones al conmutar; es coherente con el RPO ≤ 1 min.
(−) La conmutación manual consume cerca del 70 % del presupuesto de error de SLO-01; su automatización es prioritaria.

## Cumplimiento

- Simulacro mensual: restauración a un punto en el tiempo en un entorno aislado, midiendo el RTO y el RPO reales y registrándolos frente al objetivo.
- Prueba de caos trimestral: detener la instancia primaria (o simular la caída de una zona) y verificar la conmutación en ≤ 30 min sin romper SLO-01.
- Funciones de aptitud continuas (alertas en Prometheus): retraso de replicación < 60 s, último WAL archivado en us-east-1 hace < 2 min (base transaccional) y < 6 min (rastreo), y último respaldo base hace < 26 h.

## Actualización (Tareas 3 y 4, 2026-12-03)

- La herramienta de respaldo es **pgBackRest** en lugar de WAL-G: tiene archivado asíncrono, varios repositorios simultáneos y `verify`. La conmutación ya es automática con Patroni (ADR-0005).
- El repositorio de la región de recuperación en us-east-1 no es posible en la cuenta del curso (SCP). Los respaldos se escriben en dos repositorios: `repo1` (S3 en la región) y `repo2` (MinIO de LogiAndes), con destino final en Quito según el ADR-0006.
