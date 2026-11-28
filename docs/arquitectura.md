# Documento de arquitectura de LogiAndes

Arquitectura inicial de la plataforma en la nube y evaluación con el marco Well-Architected · Entregable 1 del proyecto integrador · Autor: Freddy Catagña · Versión 1.0 (2026-11-28)

<!-- docx:start -->

## 1. Resumen del caso y alcance

LogiAndes es un operador logístico de distribución B2B y de última milla con sede en Quito. Su plataforma digital sostiene cuatro servicios: el registro de **pedidos** por parte de clientes corporativos, el **rastreo** de la flota, la **facturación** electrónica ante el SRI y un **portal** web para clientes y operadores. La arquitectura actual presenta tres síntomas que motivan el rediseño. Primero, el servicio de rastreo es escalable pero no elástico: triplicar su capacidad exige que un operador añada dos nodos mediante un ticket que tarda unas dos horas. Segundo, en un incidente reciente el último respaldo consistente era de las 02:00, el desastre ocurrió a las 08:00 y el servicio volvió a las 10:30, es decir, se perdieron 6 horas de datos (RPO efectivo) y el servicio estuvo caído 2 h 30 min (RTO efectivo). Tercero, la gerencia exige lanzar funcionalidades antes que la competencia, algo que hoy impiden los despliegues manuales y mensuales.

**Objetivo.** Diseñar una arquitectura inicial sencilla e implementable que (a) mantenga los pedidos disponibles 24/7, (b) reduzca la pérdida de datos de horas a minutos, (c) escale el rastreo sin intervención humana y (d) permita despliegues frecuentes e independientes por servicio.

**Requisito de recuperación del caso.** LogiAndes acepta perder, como máximo, los últimos 5 minutos de datos ante un desastre. Por tanto, el RPO de los datos de negocio debe ser ≤ 5 min en cualquier escenario, incluido un desastre regional.

**Supuestos.** Como el material de la Sesión 1 no detalla todas las cifras, se adoptan estos supuestos, que deberán validarse con el negocio:

- Flota de 350 vehículos que crecerá a unos 1.000 (×3) en 18 meses; cada vehículo envía una posición GPS cada 30 s (≈ 12 mensajes/s hoy, ≈ 35 mensajes/s con la flota triplicada y picos de ≈ 170 mensajes/s cuando muchos vehículos recuperan cobertura a la vez).
- 120 clientes corporativos, unos 4.000 pedidos y 2.500 comprobantes electrónicos al día, y hasta 300 usuarios concurrentes en el portal.
- Proveedor de nube pública AWS (región São Paulo); en el curso se implementará una versión reducida con OpenTofu, herramientas de código abierto y la capa gratuita.
- Marco regulatorio: Ley Orgánica de Protección de Datos Personales (LOPDP) y normativa de comprobantes electrónicos del SRI.
- Plan del curso: Tarea 2, infraestructura redundante; Tarea 3, capa de datos replicada; Tarea 4, respaldo, recuperación y operación; Proyecto Final, versión actualizada con los riesgos mitigados.

**Alcance.** Incluye los cuatro servicios, sus tres almacenes de datos (base transaccional, datos de rastreo y documentos) y su operación. Quedan fuera la optimización de rutas, la gestión de almacenes (WMS) y los sistemas administrativos internos.

## 2. Requisitos y características arquitectónicas

Los requisitos funcionales principales son: RF-01, registrar y consultar pedidos por portal y API (incluida la integración con el ERP del cliente); RF-02, recibir posiciones GPS y eventos de entrega desde la aplicación del conductor; RF-03, mostrar la posición y el estado de cada envío casi en tiempo real; RF-04, emitir, firmar y enviar al SRI el comprobante electrónico de cada entrega; RF-05, almacenar la prueba de entrega (foto y firma) y los comprobantes; y RF-06, notificar al cliente por correo los cambios de estado.

Las preocupaciones de negocio que guían la arquitectura son: PN-1, los clientes registran pedidos a cualquier hora; PN-2, no perder más de 5 minutos de datos ante un desastre (hoy se perdieron 6 h); PN-3, la flota se triplicará y hay picos estacionales; PN-4, lanzar funcionalidades antes que la competencia; PN-5, proteger los datos personales de los destinatarios y el certificado de firma electrónica; y PN-6, un presupuesto limitado. Siguiendo a Richards y Ford (2025), cada preocupación se tradujo en características medibles y se priorizaron pocas, porque cada característica adicional agrega complejidad y compite con las demás. La Tabla 1 recoge el resultado.

**Tabla 1.** Características arquitectónicas priorizadas

<!-- widths: 1.4,2.6,3.0,1.7,3.3,3.0 -->
| Prioridad | Característica | Origen (necesidad de negocio) | Explícita / implícita | Métrica | Objetivo |
|---|---|---|---|---|---|
| 1 | Disponibilidad | PN-1: registro de pedidos 24/7 por portal, API y app | Implícita | Solicitudes exitosas / solicitudes válidas (SLO-01) | ≥ 99,9 % mensual en la API de pedidos |
| 2 | Recuperabilidad | PN-2: pérdida máxima aceptada de 5 min; el incidente perdió 6 h y tardó 2 h 30 min en recuperarse | Explícita | RTO y RPO medidos en simulacros de restauración | Base transaccional: RTO ≤ 30 min; RPO ≤ 1 min (zona) y ≤ 5 min (región) |
| 3 | Elasticidad | PN-3: hoy escalar el rastreo toma 2 h y depende de un ticket | Explícita | Tiempo desde que la carga supera el umbral hasta que la nueva capacidad atiende, sin intervención humana | ≤ 5 min para pasar de 2 a 6 nodos; retorno automático a 2 |
| 4 | Desplegabilidad (agilidad) | PN-4: llegar al mercado antes que la competencia | Explícita | Frecuencia de despliegue, tiempo de entrega y tasa de fallo de cambios | ≥ 1 despliegue semanal por servicio; ≤ 1 día; ≤ 15 % |
| 5 | Rendimiento | PN-1 y PN-4: experiencia de clientes y operadores | Implícita | Latencia p95 en el balanceador (k6 y producción) | p95 < 400 ms en pedidos con 3× la carga nominal |
| 6 | Seguridad | PN-5: datos personales (LOPDP) y firma electrónica | Implícita | % de datos cifrados; vulnerabilidades críticas abiertas | 100 % cifrado en tránsito (TLS 1.2+) y en reposo (KMS); 0 críticas abiertas > 7 días |
| 7 | Testeabilidad | PN-4: validar cambios con rapidez y confianza | Implícita | Duración del pipeline; cobertura del dominio; reglas ArchUnit | Pipeline ≤ 15 min; cobertura ≥ 70 %; 0 violaciones |
| 8 | Interoperabilidad | RF-01 y RF-04: ERP de clientes y SRI | Explícita | Comprobantes autorizados a tiempo (SLO-04) | ≥ 98 % autorizados en ≤ 30 min |
| 9 | Costo (viabilidad) | PN-6: presupuesto limitado; implementable en capa gratuita | Explícita | Costo mensual de producción (Cost Explorer) | ≤ USD 600/mes en producción inicial; alertas al 80 % |

*Fuente:* elaboración propia a partir de Richards y Ford (2025) y Kleppmann (2024).

Las tres características prioritarias son **disponibilidad, recuperabilidad y elasticidad**, porque responden directamente a los tres fallos observados: pedidos que no pueden esperar, datos perdidos y capacidad que no sigue a la demanda. La desplegabilidad no figura entre las tres primeras, pero condiciona el estilo arquitectónico (ADR-0001). Siguiendo a Kleppmann (2024), la carga se describe con parámetros concretos: posiciones por segundo, pedidos por hora pico y usuarios concurrentes del portal. Además, el rendimiento se mide con percentiles y no con promedios, que ocultan la experiencia de los usuarios más afectados.

Hay compensaciones reconocidas: la recuperabilidad exige una réplica y respaldos continuos que elevan el costo, y la elasticidad obliga a que los servicios no guarden estado. Por eso las réplicas se limitan a la base transaccional y el rastreo se desacopla con una cola (ADR-0004).

## 3. Objetivos de servicio y recuperación

La Tabla 2 define, para cada servicio, el indicador (SLI), el objetivo (SLO) en una ventana móvil de 30 días (43.200 minutos), el presupuesto de error y los objetivos de recuperación que hereda de sus almacenes.

**Tabla 2.** Objetivos de servicio y recuperación por servicio

<!-- widths: 2.2,5.2,2.4,2.6,1.6,1.6 -->
| Servicio | SLI (fórmula) | SLO y ventana | Presupuesto de error | RTO | RPO |
|---|---|---|---|---|---|
| SLO-01 · API de pedidos | Respuestas no-5xx con latencia < 400 ms / solicitudes válidas (excluye 4xx), medidas en el balanceador | 99,9 % · 30 días | ≈ 43 min/mes | ≤ 30 min | ≤ 1 min |
| SLO-02 · Rastreo (ingesta) | Posiciones aceptadas (HTTP 202) / posiciones válidas enviadas por la app | 99,5 % · 30 días | ≈ 3 h 36 min/mes | ≤ 15 min | 0 (la app guarda 24 h) |
| SLO-03 · Rastreo (consulta) | Consultas exitosas cuyo dato tiene ≤ 60 s de antigüedad / consultas válidas | 99,0 % · 30 días | ≈ 7 h 12 min/mes | ≤ 2 h | ≤ 5 min |
| SLO-04 · Facturación | Comprobantes autorizados por el SRI en ≤ 30 min desde la entrega / comprobantes emitidos (complementario: 99,9 % en ≤ 24 h) | 98 % · 30 días | 2 % (≈ 1.500 de 75.000 comprobantes/mes) | ≤ 30 min | ≤ 1 min |
| SLO-05 · Portal | Cargas de página y llamadas del portal no-5xx con p95 < 2 s / solicitudes válidas | 99,5 % · 30 días | ≈ 3 h 36 min/mes | ≤ 15 min | No aplica (sin estado) |

*Fuente:* elaboración propia con el método de Beyer et al. (2018).

**Coherencia con la disponibilidad compuesta.** Un SLO no puede superar la disponibilidad de la cadena de dependencias críticas que lo sostiene. En la Tabla 3, las dependencias en serie se multiplican; los componentes redundantes en paralelo se calculan como 1 − (1 − A)². Las cifras de los servicios administrados provienen de los acuerdos de nivel de servicio de AWS (s.f.). Para la base transaccional se supone una disponibilidad de 99,93 %: a lo sumo una conmutación manual al mes de 30 minutos, igual a su RTO. La validación de tokens de Amazon Cognito se hace localmente con las claves públicas en caché, por lo que Cognito solo forma parte de la cadena del portal (inicio de sesión).

**Tabla 3.** Verificación de la disponibilidad compuesta

<!-- widths: 2.3,6.6,2.0,1.4,3.7 -->
| Servicio | Dependencias críticas en serie | Disponibilidad compuesta | SLO | ¿Coherente? |
|---|---|---|---|---|
| API de pedidos | Balanceador 99,99 % × cómputo en 2 zonas 99,9975 % (dos instancias de 99,5 %) × base transaccional primaria + réplica 99,93 % | 99,92 % | 99,9 % | Sí (margen estrecho) |
| Rastreo (ingesta) | Balanceador 99,99 % × cómputo elástico 99,9975 % × Amazon SQS 99,9 % | 99,89 % | 99,5 % | Sí |
| Rastreo (consulta) | Balanceador 99,99 % × cómputo 99,9975 % × base de rastreo de instancia única 99,5 % | 99,49 % | 99,0 % | Sí; sube a 99,5 % con la réplica (Tarea 3) |
| Facturación | SQS 99,9 % × trabajador 99,9975 % × base transaccional 99,93 % × servicio web del SRI ≈ 99 % (supuesto, sin SLA) | 98,83 % instantánea | 98 % a tiempo | Sí; la cola absorbe cortes < 30 min |
| Portal | CloudFront 99,9 % × Cognito 99,9 % × API de pedidos 99,92 % | 99,72 % | 99,5 % | Sí |

*Fuente:* elaboración propia con datos de Amazon Web Services (s.f.).

El margen de la API de pedidos es de solo 0,02 puntos. Una conmutación manual de 30 minutos consume cerca del 70 % del presupuesto mensual de 43 minutos, así que un segundo incidente en el mes rompería el SLO. Esto convierte la conmutación automática en una mejora prioritaria (R-05). La política de presupuesto de error establece que, si se consume más del 50 % antes de la mitad de la ventana, se congelan los despliegues que no sean correcciones. Además, las alertas se disparan por tasa de consumo: 14,4× en 1 hora y 6× en 6 horas (Beyer et al., 2018).

La Tabla 4 fija los objetivos de recuperación de cada almacén según el impacto de perder sus datos, para dos escenarios: falla de una instancia o zona y desastre regional (o borrado accidental).

**Tabla 4.** Objetivos de recuperación por almacén de datos

<!-- widths: 2.4,4.8,2.3,2.3,4.0 -->
| Almacén | Impacto en el negocio | Zona: RTO / RPO | Región: RTO / RPO | Mecanismo |
|---|---|---|---|---|
| Base transaccional (PostgreSQL 16: pedidos, clientes, facturación) | Perder pedidos implica entregas no realizadas, refacturación y penalidades; el incidente de las 02:00 costó 6 h de datos | ≤ 30 min / ≤ 1 min | ≤ 4 h / ≤ 5 min | Réplica en otra zona por replicación en flujo; WAL-G archiva el WAL (archive_timeout = 60 s) y los respaldos base directamente en el bucket de us-east-1 |
| Datos de rastreo (PostgreSQL 16 + TimescaleDB) | El histórico sirve para reclamos y análisis; la posición en vivo se recupera en < 1 min cuando los vehículos vuelven a reportar | ≤ 2 h / ≤ 5 min | ≤ 8 h / ≤ 5 min | Respaldo base diario + WAL cada 5 min (archive_timeout = 300 s) en el bucket de us-east-1; la cola retiene 4 días y la app guarda 24 h de posiciones |
| Documentos y objetos (S3: XML/PDF de comprobantes, prueba de entrega) | Obligación tributaria de conservar los comprobantes (7 años, supuesto) y evidencia ante reclamos | ≈ 0 / 0 (S3 replica en ≥ 3 zonas) | ≤ 4 h / ≤ 15 min (ver nota) | Versionado, Object Lock en modo gobernanza para comprobantes y replicación entre regiones con RTC |

*Fuente:* elaboración propia. Los RTO y RPO de la Tabla 2 se derivan de esta tabla. Nota: la replicación con RTC garantiza 15 min; los comprobantes se pueden regenerar desde la base de datos y volver a descargar autorizados del SRI, por lo que la pérdida de datos de negocio sigue siendo ≤ 5 min.

Los RTO son coherentes con los presupuestos de error: el RTO zonal de la base transaccional (30 min) cabe en el presupuesto de SLO-01 (43 min), y el de rastreo (2 h) cabe en el de SLO-03 (7 h 12 min). El requisito de perder como máximo 5 minutos de datos se cumple en ambos escenarios porque el WAL se archiva directamente en otra región cada 60 s (base transaccional) y cada 300 s (rastreo). El RTO regional supera cualquier presupuesto mensual; se acepta como evento excepcional y se cubre con la estrategia de respaldo y restauración entre regiones (ADR-0002).

## 4. Vistas de arquitectura (C4)

Los diagramas se generan como código siguiendo el modelo C4 (Brown, s.f.). El modelo se define en `docs/diagramas/c4_modelo.py`, que produce el archivo `workspace.dsl` (Structurizr DSL) y las imágenes de este documento. Así, el texto, el DSL y las figuras salen de una misma fuente.

**Figura 1.** Diagrama de contexto (nivel 1) de la plataforma LogiAndes

![Diagrama de contexto](diagramas/c4-contexto.png){width=16}

*Fuente:* elaboración propia, a partir del diagrama de referencia del caso.

El diagrama de contexto completa el de referencia con cuatro tipos de usuarios y cuatro sistemas externos. El **cliente corporativo** registra pedidos por el portal o desde su **ERP** mediante la API REST. El **operador de despacho** asigna rutas y vigila la flota. El **conductor** reporta posiciones y pruebas de entrega desde la aplicación móvil. El **analista de facturación** resuelve los comprobantes rechazados. La plataforma depende del **servicio web del SRI** para autorizar comprobantes, de un **servicio de correo** (Amazon SES) para las notificaciones y de un **proveedor de mapas** (teselas de OpenStreetMap) para la visualización.

<!-- landscape -->

**Figura 2.** Diagrama de contenedores (nivel 2), con componentes redundantes y puntos únicos de falla

![Diagrama de contenedores](diagramas/c4-contenedores.png){width=21.5}

*Fuente:* elaboración propia. Verde: componente redundante; rojo discontinuo: punto único de falla que permanece.

<!-- portrait -->

El diagrama de contenedores refleja una arquitectura basada en servicios (ADR-0001) desplegada en una región de AWS con dos zonas de disponibilidad (ADR-0003). El portal es una aplicación de una sola página servida por CloudFront. Un balanceador de aplicaciones enruta por ruta (`/api/pedidos`, `/api/rastreo`) hacia los servicios de pedidos y de rastreo, que corren en contenedores Docker sobre grupos de autoescalado en dos zonas. La ingesta de posiciones responde de inmediato y publica en una cola SQS; un consumidor del mismo servicio las escribe por lotes en la base de rastreo (ADR-0004). Separar los servicios en procesos y grupos de autoescalado distintos actúa como mamparo (*bulkhead*): un rastreo lento no puede agotar los hilos ni las conexiones del servicio de pedidos, que es el modo de falla identificado en la Sesión 2. El servicio de pedidos publica el evento «pedido entregado» en una cola FIFO con deduplicación, de la que el servicio de facturación toma los comprobantes, los firma y los envía al SRI con reintentos idempotentes. La Tabla 5 resume la redundancia de cada contenedor.

**Tabla 5.** Redundancia y puntos únicos de falla por contenedor

<!-- widths: 3.4,5.4,4.0,3.0 -->
| Contenedor | Redundancia | Punto único de falla que permanece | Tratamiento |
|---|---|---|---|
| Portal (CloudFront + S3) | Servicio administrado multizona | Ninguno a nivel de contenedor | — |
| Balanceador (ALB) | Nodos en 2 zonas | Ninguno | ADR-0003 |
| Servicios de pedidos, rastreo y facturación | ≥ 2 instancias en 2 zonas; rastreo elástico de 2 a 6 | Ninguno | ADR-0001, ADR-0004 |
| Colas (SQS estándar y FIFO) | Servicio administrado multizona | Ninguno | ADR-0004 |
| Base transaccional | Primaria + réplica en otra zona | La conmutación es manual (runbook) | R-05, Tarea 3 |
| Base de rastreo | Instancia única con respaldos | **Sí**: instancia única | R-03, Tarea 3 |
| Almacén de objetos (S3) | ≥ 3 zonas y réplica en us-east-1 | Ninguno | ADR-0002 |
| Salida a Internet (NAT) | Una sola puerta NAT por costo | **Sí**: afecta la llamada al SRI | R-13; la cola absorbe el corte |
| Observabilidad (Prometheus, Grafana, Loki) | Instancia única | **Sí**, fuera de la ruta crítica | R-15, Tarea 4 |
| Región sa-east-1 | Solo respaldos en us-east-1 | **Sí**: desastre regional | ADR-0002 (respaldo y restauración) |

*Fuente:* elaboración propia.

## 5. Revisión Well-Architected

**Método.** Se aplicó la lista de verificación de la Guía de laboratorio 1, alineada con los pilares del AWS Well-Architected Framework (Amazon Web Services, 2024): fiabilidad, seguridad, eficiencia del rendimiento, optimización de costos y excelencia operativa. Se evaluó la arquitectura propuesta tal como se implementará en su primera versión, junto con las prácticas actuales que aún no cambian. Cada pregunta se respondió con evidencia del diseño (diagramas, Tablas 2 a 5 y ADR). Las respuestas completas están en el Anexo B y en `docs/revision-well-architected.md`.

**Criterio de clasificación.** Un hallazgo es de **riesgo alto (HRI)** si, sin mitigación, puede romper un SLO, un RTO o un RPO de la Sección 3, o exponer datos personales o el certificado de firma, con probabilidad razonable en los próximos tres meses. Es de **riesgo medio (MRI)** si su impacto está acotado por otro control, afecta a un servicio con un SLO menos exigente o es una compensación aceptada y documentada.

**Tabla 6.** Resumen de la revisión por pilar

<!-- widths: 4.2,2.6,2.0,2.0,5.2 -->
| Pilar | Preguntas evaluadas | HRI | MRI | Hallazgo dominante |
|---|---|---|---|---|
| Fiabilidad | 8 | 3 | 2 | Respaldo nocturno y escalado manual |
| Seguridad | 7 | 2 | 2 | Acceso SSH y secretos en texto plano |
| Eficiencia del rendimiento | 4 | 0 | 2 | Sin línea base de carga |
| Optimización de costos | 4 | 0 | 2 | Sin presupuesto ni etiquetado |
| Excelencia operativa | 6 | 2 | 1 | Infraestructura manual y sin SLI observados |
| **Total** | **29** | **7** | **9** | |

*Fuente:* elaboración propia con la lista de verificación de la Guía de laboratorio 1.

**Tabla 7.** Registro de riesgos de la revisión Well-Architected

<!-- tablefont: 8.5 -->
<!-- widths: 1.0,1.9,5.0,1.3,5.0,1.8 -->
| ID | Pilar | Hallazgo | Riesgo | Acción de mejora | Tarea |
|---|---|---|---|---|---|
| R-01 | Fiabilidad | La base transaccional solo tiene un respaldo nocturno, sin réplica ni copia fuera del sitio; el RPO real fue de 6 h | Alto | Réplica en otra zona + WAL-G continuo a un bucket en us-east-1 (RPO ≤ 5 min ante desastre) | Tareas 3 y 4 |
| R-02 | Fiabilidad | El rastreo escala a mano mediante un ticket de 2 h; la ingesta escribe directamente en la base | Alto | Grupo de autoescalado (2 a 6) según la profundidad de la cola SQS; ingesta asíncrona | Tarea 2 |
| R-03 | Fiabilidad | La base de rastreo es una instancia única (punto único de falla) | Medio | Réplica en otra zona; mientras tanto, WAL cada 5 min y RTO de 2 h | Tarea 3 |
| R-04 | Fiabilidad | Nunca se ha probado una restauración ni un simulacro de desastre | Alto | Simulacro mensual de restauración a un punto en el tiempo; prueba de caos que apague la primaria | Tarea 4 y PF |
| R-05 | Fiabilidad | La conmutación de la base transaccional es manual y consume el 70 % del presupuesto de SLO-01 | Medio | Runbook probado y luego Patroni con etcd en 3 nodos | Tarea 3 |
| R-06 | Seguridad | Servidores con SSH abierto a Internet y acceso con contraseña | Alto | SSM Session Manager, sin puerto 22 público; llaves por persona y registro de sesiones | Tarea 2 |
| R-07 | Seguridad | Credenciales de base de datos y certificado de firma del SRI en archivos de configuración; estado de IaC sin backend remoto | Alto | AWS Secrets Manager / Parameter Store con KMS; backend S3 cifrado con bloqueo | Tarea 2 |
| R-08 | Seguridad | No se verifica el cifrado en reposo ni el TLS entre servicios y bases | Medio | KMS en EBS, S3 y respaldos; `sslmode=verify-full`; política que bloquee recursos sin cifrar | Tarea 3 |
| R-09 | Seguridad | API pública sin WAF ni limitación de tasa | Medio | AWS WAF con reglas administradas y límite por IP y por cliente | PF |
| R-10 | Rendimiento | No hay línea base de carga ni medición del p95 | Medio | Prueba k6 en el pipeline con umbral p95 < 400 ms y error < 0,1 % | Tarea 2 y PF |
| R-11 | Rendimiento | La reconexión masiva de vehículos genera ráfagas de ≈ 170 mensajes/s | Medio | Cola + escritura por lotes; reintentos con espera exponencial y jitter en la app | Tarea 2 |
| R-12 | Costos | Sin etiquetas, presupuesto ni alertas de gasto | Medio | Etiquetas obligatorias (proyecto, entorno, servicio) y AWS Budgets al 50/80/100 % | Tarea 2 |
| R-13 | Costos | Una sola puerta NAT para ahorrar crea un punto único de falla en la salida | Medio | Compensación aceptada; cola con reintentos; segunda NAT si se agota el presupuesto de SLO-04 | Tarea 2 |
| R-14 | Excelencia operativa | Infraestructura creada desde la consola, sin código ni revisión de cambios | Alto | Módulos OpenTofu, `plan` revisado en *pull request* y `apply` desde el pipeline; carpetas por entorno | Tarea 2 |
| R-15 | Excelencia operativa | No se miden los SLI ni hay alertas por consumo del presupuesto de error | Alto | Métricas del balanceador y de las colas en Prometheus/Grafana; alertas por tasa de consumo | Tarea 4 |
| R-16 | Excelencia operativa | Sin runbooks ni revisiones posteriores a incidentes | Medio | Runbooks de conmutación y restauración; post mortem sin culpables | PF |

*Fuente:* elaboración propia. PF: Proyecto Final.

**Plan de mejora.** Los siete riesgos altos tienen una acción y una tarea asignadas. La **Tarea 2** atiende la base que hace posibles las demás mejoras: infraestructura como código con estado remoto (R-14, R-07), red segmentada sin SSH público (R-06), rastreo elástico desacoplado por cola (R-02, R-11), pruebas k6 (R-10) y control de costos (R-12, R-13). La **Tarea 3** elimina el riesgo de datos: réplica y WAL continuo (R-01), cifrado verificado (R-08), réplica de rastreo (R-03) y conmutación automática (R-05). La **Tarea 4** demuestra la recuperación con simulacros medidos contra el RTO y el RPO (R-04) e instala la observabilidad de los SLI (R-15). El **Proyecto Final** cierra los riesgos medios restantes (R-09, R-16) y presenta la revisión repetida, con el objetivo de no tener ningún HRI abierto.

## 6. Decisiones arquitectónicas

Cada decisión estructural del diagrama de contenedores está respaldada por un ADR en formato Nygard ampliado (Nygard, 2011). La Tabla 8 los resume; su texto completo está en el Anexo A y en `docs/adr/`.

**Tabla 8.** Resumen de los registros de decisiones arquitectónicas

<!-- tablefont: 8.5 -->
<!-- widths: 2.3,3.8,3.5,3.6,2.8 -->
| ADR | Decisión | Alternativas consideradas | Compensación aceptada | Cumplimiento |
|---|---|---|---|---|
| 0001 · Estilo arquitectónico | Arquitectura basada en servicios: cuatro servicios de dominio desplegables por separado, base transaccional compartida con un esquema por servicio y almacén propio para rastreo | Monolito modular; microservicios con base por servicio | Base compartida: un cambio de esquema puede afectar a dos servicios; sin escalado fino por función | ArchUnit en el pipeline; una canalización y un despliegue por servicio |
| 0002 · Estrategia de recuperación | Por servicio: réplica en caliente dentro de la región para la base transaccional; respaldo y restauración entre regiones para todo; respaldo frecuente para rastreo; redespliegue desde IaC para los servicios sin estado | Solo respaldo y restauración; *pilot light* en us-east-1; *warm standby* multirregión; activo-activo | Un desastre regional supera el presupuesto mensual (RTO ≤ 4 h); costo de la réplica | Simulacro mensual de restauración; prueba de caos; alerta si el último WAL tiene > 2 min |
| 0003 · Modelo de despliegue | Nube pública AWS en sa-east-1 con 2 zonas; respaldos cifrados en us-east-1; OpenTofu con carpetas por entorno y backend remoto | Centro de datos local en Quito; nube híbrida; nube pública en us-east-1 | Mayor costo de sa-east-1; transferencia internacional de datos que requiere garantías según la LOPDP; ≈ 150 ms de latencia desde Quito | Política sobre el `plan` (regiones permitidas, cifrado, sin SSH público); revisión con el delegado de protección de datos |
| 0004 · Integración asíncrona | Colas SQS: estándar para posiciones GPS y FIFO con deduplicación para facturación | Llamadas síncronas; Apache Kafka (MSK); RabbitMQ autoadministrado | Consistencia eventual (el portal muestra la posición con ≤ 60 s de retraso); mensajes duplicados en la cola estándar | Prueba de carga 3× que verifica el escalado de 2 a 6 nodos en ≤ 5 min; prueba de idempotencia |

*Fuente:* elaboración propia.

**ADR-0001.** Los microservicios dan el máximo de independencia, pero LogiAndes tiene un equipo pequeño y cuatro dominios claros; asumir la operación de muchas bases y de una malla de servicios contradice la recomendación de no sobredimensionar. El monolito modular es el más simple, pero obliga a desplegar todo junto y a escalar el rastreo junto con los pedidos. La arquitectura basada en servicios (Richards y Ford, 2025) equilibra ambos extremos: cada servicio se despliega por separado (desplegabilidad) y el rastreo escala solo (elasticidad), sin el costo de una base por servicio.

**ADR-0002.** La estrategia se elige por servicio y por costo. Mantener una segunda región en caliente o activa-activa duplicaría el costo para cubrir un evento poco probable, y el RTO regional de 4 h es aceptable para el negocio. Dentro de la región, en cambio, la réplica es imprescindible: es la única forma de pasar de un RPO de 6 h a uno de 1 min con un RTO de 30 min.

**ADR-0003.** No hay región de AWS en Ecuador. São Paulo ofrece la menor distancia dentro de una jurisdicción con una ley de protección de datos comparable (LGPD). Su mayor costo frente a us-east-1 se acepta a cambio de facilitar la evaluación de transferencia internacional exigida por la LOPDP. El centro de datos local resolvería la residencia de datos, pero no la elasticidad ni la redundancia, que son las características prioritarias.

**ADR-0004.** La cola convierte una ráfaga de posiciones en trabajo pendiente, permite escalar por la profundidad de la cola y aísla la facturación de los cortes del SRI. Kafka ofrece más capacidad y reproducción de eventos, pero su costo y su operación exceden la carga prevista (≈ 170 mensajes/s en pico).

## 7. Conclusiones y próximos pasos

La arquitectura propuesta responde a los tres fallos que motivaron el proyecto. La réplica y el WAL continuo bajan el RPO de 6 h a ≤ 1 min ante la falla de una zona y a ≤ 5 min ante un desastre regional, lo que cumple la pérdida máxima aceptada por el negocio. El rastreo desacoplado por cola pasa de un escalado manual de 2 h a uno automático en ≤ 5 min. Los despliegues independientes por servicio sostienen el objetivo de llegar al mercado antes que la competencia. Los objetivos se mantuvieron realistas: cada SLO quedó por debajo de la disponibilidad compuesta de sus dependencias, y el de rastreo se fijó en 99,0 % hasta eliminar el punto único de falla de su base. La Tabla 9 muestra la trazabilidad entre las prioridades, los objetivos, los riesgos y las decisiones.

**Tabla 9.** Trazabilidad entre características, objetivos, riesgos y decisiones

<!-- widths: 3.0,3.6,2.4,2.6,4.4 -->
| Característica | Objetivo medible | Riesgos | ADR | Función de aptitud |
|---|---|---|---|---|
| Disponibilidad | SLO-01, SLO-05 | R-05, R-13 | 0001, 0003 | Alertas por tasa de consumo; prueba de caos por zona |
| Recuperabilidad | RTO/RPO de la Tabla 4 | R-01, R-03, R-04 | 0002 | Simulacro mensual; antigüedad del WAL < 2 min |
| Elasticidad | Escalar de 2 a 6 nodos en ≤ 5 min; SLO-02 | R-02, R-11 | 0004 | Prueba de carga 3× con k6 |
| Desplegabilidad y testeabilidad | Despliegue semanal; pipeline ≤ 15 min | R-14 | 0001 | ArchUnit; métricas DORA del pipeline |
| Rendimiento | p95 < 400 ms (SLO-01) | R-10 | 0004 | Umbral k6 en el pipeline |
| Seguridad | 100 % cifrado; 0 críticas > 7 días | R-06 a R-09 | 0003 | Política sobre el `plan` de OpenTofu |
| Interoperabilidad | SLO-04 | R-13 | 0004 | Prueba de idempotencia con el SRI de pruebas |
| Costo | ≤ USD 600/mes | R-12, R-13 | 0002, 0003 | Alertas de AWS Budgets |

*Fuente:* elaboración propia.

**Riesgos que permanecen.** Al cierre de esta versión quedan siete riesgos altos abiertos y tres puntos únicos de falla aceptados de forma temporal (base de rastreo, puerta NAT y observabilidad), además de la dependencia de una sola región. Se abordarán en este orden: la Tarea 2 construirá con OpenTofu la red y el cómputo redundantes y elásticos; la Tarea 3 implementará la capa de datos replicada, respaldada y cifrada; la Tarea 4 demostrará con simulacros medidos que los RTO y RPO se cumplen; y el Proyecto Final repetirá la revisión Well-Architected sobre la versión actualizada de este documento.

## Referencias

Amazon Web Services. (2024). *AWS Well-Architected Framework*. https://docs.aws.amazon.com/wellarchitected/latest/framework/welcome.html

Amazon Web Services. (s.f.). *AWS service level agreements*. Recuperado el 28 de noviembre de 2026, de https://aws.amazon.com/legal/service-level-agreements/

Beyer, B., Murphy, N. R., Rensin, D. K., Kawahara, K., y Thorne, S. (Eds.). (2018). *The site reliability workbook: Practical ways to implement SRE*. O'Reilly Media.

Brikman, Y. (2024). *Terraform: Up and running* (3.ª ed., edición en español). O'Reilly Media. https://www.oreilly.com/library/view/terraform-up-and/9781098182021/

Brown, S. (s.f.). *The C4 model for visualising software architecture*. Recuperado el 28 de noviembre de 2026, de https://c4model.com

Kleppmann, M. (2024). *Diseño de aplicaciones intensivas en datos*. O'Reilly Media. https://www.oreilly.com/library/view/diseno-de-aplicaciones/9781098180034/

Microsoft. (2024). *Pilares del marco de buena arquitectura de Azure*. https://learn.microsoft.com/es-es/azure/well-architected/pillars

Nygard, M. (2011, 15 de noviembre). *Documenting architecture decisions*. Cognitect. https://cognitect.com/blog/2011/11/15/documenting-architecture-decisions

Richards, M., y Ford, N. (2025). *Fundamentos de la arquitectura de software* (2.ª ed.). O'Reilly Media. https://www.oreilly.com/library/view/-/9798341630505/
