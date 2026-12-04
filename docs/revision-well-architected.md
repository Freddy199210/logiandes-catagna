# Revisión Well-Architected de LogiAndes (línea base)

Fecha: 2026-11-28 · Revisor: Freddy Catagña · Alcance: arquitectura inicial descrita en `arquitectura.md` (versión 1.0)

## Método

Se usó la lista de verificación de la Guía de laboratorio 1, alineada con los pilares del AWS Well-Architected Framework: fiabilidad, seguridad, eficiencia del rendimiento, optimización de costos y excelencia operativa. Se evaluó la arquitectura propuesta en su primera versión, junto con las prácticas actuales que aún no cambian. Cada pregunta se respondió con evidencia del diseño: diagramas C4, tablas de SLO y de RTO/RPO y ADR.

**Criterio de clasificación.**

- **Riesgo alto (HRI):** sin mitigación, puede romper un SLO, un RTO o un RPO, o exponer datos personales o el certificado de firma, con probabilidad razonable en los próximos tres meses.
- **Riesgo medio (MRI):** su impacto está acotado por otro control, afecta a un servicio con un SLO menos exigente o es una compensación aceptada y documentada.

<!-- anexo:start -->

### Lista de verificación y respuestas

**Fiabilidad (8 preguntas)**

<!-- tablefont: 8.5 -->
<!-- widths: 0.8,5.2,7.6,2.4 -->
| N.º | Pregunta | Evaluación y evidencia | Resultado |
|---|---|---|---|
| F1 | ¿Los datos se respaldan y los respaldos están fuera del sitio? | Hoy solo hay un respaldo nocturno local; el diseño añade WAL continuo y una copia en us-east-1 (ADR-0002) | R-01 · Alto |
| F2 | ¿La carga se adapta automáticamente a la demanda? | El rastreo escala a mano con un ticket de 2 h; el diseño propone autoescalado por cola (ADR-0004) | R-02 · Alto |
| F3 | ¿Los componentes se despliegan en varias zonas? | Balanceador, servicios y base transaccional en 2 zonas; la base de rastreo, en una sola instancia | R-03 · Medio |
| F4 | ¿Se prueban la restauración y la recuperación ante desastres? | Nunca se ha ejecutado una restauración ni un simulacro | R-04 · Alto |
| F5 | ¿La conmutación ante fallos es automática? | En la base transaccional es manual, con un RTO de 30 min | R-05 · Medio |
| F6 | ¿Se aíslan las dependencias externas para que su fallo no se propague? | La facturación usa una cola FIFO con reintentos idempotentes frente al SRI (ADR-0004) | Sin hallazgo |
| F7 | ¿Los objetivos de disponibilidad son coherentes con sus dependencias? | Disponibilidad compuesta verificada en la Tabla 3; todos los SLO quedan por debajo | Sin hallazgo |
| F8 | ¿Se conocen y vigilan las cuotas del proveedor? | Las cuotas de EC2 y SQS de la cuenta superan con holgura el máximo de 6 nodos; se revisarán en la Tarea 2 | Sin hallazgo |

**Seguridad (7 preguntas)**

<!-- tablefont: 8.5 -->
<!-- widths: 0.8,5.2,7.6,2.4 -->
| N.º | Pregunta | Evaluación y evidencia | Resultado |
|---|---|---|---|
| S1 | ¿El acceso administrativo a los servidores está protegido? | SSH abierto a Internet con contraseña en el entorno actual | R-06 · Alto |
| S2 | ¿Los secretos se gestionan fuera del código y del estado de IaC? | Credenciales y certificado de firma en archivos; estado de IaC sin backend remoto | R-07 · Alto |
| S3 | ¿Los datos se cifran en reposo y en tránsito? | Previsto en el diseño, pero no verificado ni impuesto por una política | R-08 · Medio |
| S4 | ¿Las interfaces públicas tienen protección frente a abusos? | Sin WAF ni limitación de tasa en la API | R-09 · Medio |
| S5 | ¿Las identidades siguen el mínimo privilegio? | Roles de IAM por servicio y roles de base por esquema (ADR-0001) | Sin hallazgo |
| S6 | ¿La red está segmentada por capas? | Subredes públicas, de aplicación y de datos en cada zona (ADR-0003) | Sin hallazgo |
| S7 | ¿Los buckets bloquean el acceso público? | Bloqueo de acceso público y acceso al portal solo mediante CloudFront | Sin hallazgo |

**Eficiencia del rendimiento (4 preguntas)**

<!-- tablefont: 8.5 -->
<!-- widths: 0.8,5.2,7.6,2.4 -->
| N.º | Pregunta | Evaluación y evidencia | Resultado |
|---|---|---|---|
| P1 | ¿Existe una línea base de rendimiento medida con percentiles? | No hay pruebas de carga ni medición del p95 | R-10 · Medio |
| P2 | ¿El diseño absorbe ráfagas de carga? | La reconexión masiva genera ≈ 170 mensajes/s; se mitiga con cola y lotes | R-11 · Medio |
| P3 | ¿Los almacenes se ajustan al patrón de acceso? | Serie temporal en TimescaleDB, datos transaccionales en PostgreSQL y documentos en S3 | Sin hallazgo |
| P4 | ¿El contenido estático se sirve cerca del usuario? | Portal en CloudFront; reduce el efecto de los ≈ 150 ms de latencia hasta sa-east-1 | Sin hallazgo |

**Optimización de costos (4 preguntas)**

<!-- tablefont: 8.5 -->
<!-- widths: 0.8,5.2,7.6,2.4 -->
| N.º | Pregunta | Evaluación y evidencia | Resultado |
|---|---|---|---|
| C1 | ¿Se asigna y controla el gasto por proyecto y servicio? | Sin etiquetas, presupuesto ni alertas | R-12 · Medio |
| C2 | ¿Las decisiones de ahorro están documentadas con su riesgo? | La NAT única ahorra costo, pero crea un punto único de falla en la salida | R-13 · Medio |
| C3 | ¿Los recursos se dimensionan según la demanda? | Autoescalado de 2 a 6 nodos e instancias pequeñas; sin cómputo activo en la segunda región | Sin hallazgo |
| C4 | ¿Se elige el modelo de precios adecuado? | Servicios administrados de pago por uso (SQS, S3) y uso de la capa gratuita en los entornos del curso | Sin hallazgo |

**Excelencia operativa (6 preguntas)**

<!-- tablefont: 8.5 -->
<!-- widths: 0.8,5.2,7.6,2.4 -->
| N.º | Pregunta | Evaluación y evidencia | Resultado |
|---|---|---|---|
| O1 | ¿La infraestructura se define como código y los cambios se revisan? | Infraestructura creada desde la consola | R-14 · Alto |
| O2 | ¿Se miden los SLI y se alerta por consumo del presupuesto de error? | No hay métricas de SLI ni alertas | R-15 · Alto |
| O3 | ¿Hay runbooks y aprendizaje después de los incidentes? | Sin runbooks ni post mortem | R-16 · Medio |
| O4 | ¿Las prioridades del negocio están traducidas en objetivos? | Características, SLO y RTO/RPO documentados y trazados (Tablas 1 a 4 y 9) | Sin hallazgo |
| O5 | ¿Los despliegues son pequeños, frecuentes y reversibles? | Canalización por servicio con despliegue gradual y reversión por imagen (ADR-0001) | Sin hallazgo |
| O6 | ¿Los entornos están aislados entre sí? | Carpetas y backends separados por entorno en OpenTofu (ADR-0003) | Sin hallazgo |

<!-- anexo:end -->

## Resumen

| Pilar | Preguntas | HRI | MRI |
|---|---|---|---|
| Fiabilidad | 8 | 3 | 2 |
| Seguridad | 7 | 2 | 2 |
| Eficiencia del rendimiento | 4 | 0 | 2 |
| Optimización de costos | 4 | 0 | 2 |
| Excelencia operativa | 6 | 2 | 1 |
| **Total** | **29** | **7** | **9** |

## Registro de riesgos y plan de mejora

| ID | Pilar | Hallazgo | Riesgo | Acción de mejora | Tarea en que se aborda |
|---|---|---|---|---|---|
| R-01 | Fiabilidad | Respaldo nocturno sin réplica ni copia fuera del sitio (RPO real de 6 h) | Alto | Réplica en otra zona + WAL-G continuo a un bucket en us-east-1 | Tareas 3 y 4 |
| R-02 | Fiabilidad | Escalado manual del rastreo mediante un ticket de 2 h | Alto | Autoescalado de 2 a 6 nodos por la profundidad de la cola | Tarea 2 |
| R-03 | Fiabilidad | Base de rastreo de instancia única | Medio | Réplica en otra zona | Tarea 3 |
| R-04 | Fiabilidad | Sin pruebas de restauración ni simulacros | Alto | Simulacro mensual y prueba de caos | Tarea 4 y PF |
| R-05 | Fiabilidad | Conmutación manual de la base transaccional | Medio | Runbook y luego Patroni | Tarea 3 |
| R-06 | Seguridad | SSH público con contraseña | Alto | SSM Session Manager, sin puerto 22 público | Tarea 2 |
| R-07 | Seguridad | Secretos en archivos; estado de IaC local | Alto | Secrets Manager + backend S3 cifrado con bloqueo | Tarea 2 |
| R-08 | Seguridad | Cifrado no verificado | Medio | KMS y TLS impuestos por una política | Tarea 3 |
| R-09 | Seguridad | Sin WAF ni límite de tasa | Medio | AWS WAF | PF |
| R-10 | Rendimiento | Sin línea base de carga | Medio | k6 en el pipeline (p95 < 400 ms) | Tarea 2 y PF |
| R-11 | Rendimiento | Ráfagas por reconexión masiva | Medio | Cola, lotes, espera exponencial y jitter | Tarea 2 |
| R-12 | Costos | Sin etiquetas ni presupuesto | Medio | Etiquetas obligatorias y AWS Budgets | Tarea 2 |
| R-13 | Costos | Una sola NAT (punto único de falla en la salida) | Medio | Compensación aceptada; reevaluar según SLO-04 | Tarea 2 |
| R-14 | Excelencia operativa | Infraestructura manual | Alto | OpenTofu con `plan` revisado y `apply` desde el pipeline | Tarea 2 |
| R-15 | Excelencia operativa | SLI no medidos | Alto | Prometheus/Grafana y alertas por tasa de consumo | Tarea 4 |
| R-16 | Excelencia operativa | Sin runbooks ni post mortem | Medio | Runbooks y post mortem sin culpables | PF |

PF: Proyecto Final. La revisión se repetirá en el Proyecto Final con el objetivo de no tener ningún HRI abierto.

## Actualización de la Tarea 3 (2026-12-03)

Mediciones de la capa de datos desplegada (Patroni + etcd en tres zonas, pgBackRest en S3): conmutación automática con RTO de 27,5 a 38,5 s y 0 escrituras confirmadas perdidas; restauración PITR verificada en 16,5 s (ver `informe-tarea3.md` y ADR-0005).

| ID | Riesgo | Estado anterior → nuevo | Evidencia o acción pendiente | Tarea |
|---|---|---|---|---|
| R-01 | Sin réplica ni copia fuera del sitio | Alto → Medio | Réplicas en 3 zonas, WAL continuo y respaldos cifrados en S3; falta la copia en otro dominio de fallo (la SCP impide us-east-1) | Tarea 4 |
| R-04 | Restauración nunca probada | Alto → Medio | PITR medido y verificado con consultas de control; falta automatizar el simulacro mensual | PF |
| R-05 | Conmutación manual | Medio → Cerrado | Patroni conmuta en 27-38 s y reincorpora con pg_rewind | — |
| R-08 | Cifrado no verificado | Medio → Bajo | TLS verify-full + SCRAM, EBS cifrado, repositorio cifrado en cliente y en S3; falta política como código | PF |
| R-17 | etcd y API REST de Patroni sin TLS dentro de sg-datos (nuevo) | Medio | Habilitar TLS en etcd y en la API de Patroni con certificados emitidos por Vault | Tarea 4 |
| R-18 | Repositorio de respaldos en la misma región que la base (nuevo) | Medio | Migrar el repositorio a MinIO en otro dominio de fallo y verificar su integridad | Tarea 4 |

Resumen tras la Tarea 3: R-01 y R-04 dejan de ser riesgos altos, R-05 se cierra y se registran dos riesgos medios nuevos (R-17 y R-18).

## Actualización de la Tarea 4 (2026-12-03)

Almacenamiento de objetos MinIO (4 unidades EC:2, TLS) con SSE-KMS y claves en Vault mediante KES; cuentas de servicio con mínimo privilegio verificadas en 56 pruebas; rotación de claves sin pérdida de acceso; desellado probado; respaldos de la Tarea 3 migrados y restaurados (ver `informe-tarea4.md` y ADR-0006).

| ID | Riesgo | Estado anterior → nuevo | Evidencia o acción pendiente | Tarea |
|---|---|---|---|---|
| R-08 | Cifrado no verificado | Bajo → Cerrado en el almacenamiento | SSE-KMS por defecto en los tres buckets con clave por dominio; TLS en S3, KES (mTLS) y Vault; falta la política como código | PF |
| R-18 | Repositorio de respaldos en la misma región | Medio → Medio (mitigado en diseño) | repo2 en MinIO con claves propias; la copia en Quito (ADR-0006) queda por construir | PF |
| R-17 | etcd y API de Patroni sin TLS | Medio (sin cambio) | La Tarea 4 se centró en el almacenamiento; se aplicará la PKI del módulo `pki` | PF |
| R-19 | La edición comunitaria de MinIO dejó de distribuir binarios (410 en dl.min.io) (nuevo) | Medio | Versión fijada y verificada por SHA-256; evaluar compilación desde el código fuente o Ceph RGW | PF |
| R-20 | Perder 2 de los 3 fragmentos de desellado hace ilegibles todos los objetos (nuevo) | Medio | Custodios separados, revisión trimestral, fragmentos cifrados con PGP en producción | PF |
| R-21 | La cuota de 16 vCPU de la cuenta limita la topología de laboratorio (nuevo) | Bajo | 2 nodos × 2 unidades en lugar de 4 × 1; módulo parametrizable | — |
