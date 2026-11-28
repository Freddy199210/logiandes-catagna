# ADR-0003: Desplegar en nube pública AWS (sa-east-1) en dos zonas de disponibilidad

Estado: Aceptado      Fecha: 2026-11-28

## Contexto

Las características prioritarias (disponibilidad, recuperabilidad y elasticidad) requieren redundancia en al menos dos dominios de fallo y capacidad bajo demanda. Los datos incluyen información personal de los destinatarios, sujeta a la LOPDP, que admite transferencias internacionales con garantías adecuadas, y comprobantes que deben conservarse. No existe una región de AWS en Ecuador. El presupuesto es limitado (≤ USD 600/mes) y la infraestructura debe construirse con OpenTofu en las Tareas 2 y 3. La API de pedidos tiene un objetivo de p95 < 400 ms medido en el balanceador.

## Alternativas consideradas

1. **Centro de datos local en Quito** (colocación o servidores propios). Ventajas: los datos permanecen en el país; menor latencia. Desventajas: capacidad fija comprada para el pico; redundancia de sitio costosa; reproduce el modelo que causó el incidente y el escalado por ticket.
2. **Nube híbrida** (datos en Quito y cómputo en la nube). Ventajas: residencia de datos local y elasticidad del cómputo. Desventajas: cada consulta cruza un enlace VPN o dedicado, que se convierte en dependencia crítica; dos entornos que operar; mayor complejidad para un equipo pequeño.
3. **Nube pública AWS en us-east-1.** Ventajas: menor precio y mayor catálogo de servicios. Desventajas: los datos se trasladan a una jurisdicción sin ley federal de protección de datos comparable, lo que dificulta justificar la transferencia ante la LOPDP.
4. **Nube pública AWS en sa-east-1 (São Paulo)**, con dos zonas y respaldos en us-east-1 (la elegida).

## Decisión

Desplegaremos en la región **sa-east-1** de AWS, en dos zonas de disponibilidad (sa-east-1a y sa-east-1b). La red será una VPC 10.20.0.0/16 con subredes públicas (balanceador y NAT), privadas de aplicación y privadas de datos en cada zona. Habrá una sola puerta NAT por costo (R-13). El acceso administrativo se hará por SSM Session Manager, sin SSH público. Los respaldos cifrados con claves KMS de LogiAndes se replicarán en **us-east-1**, solo para la recuperación ante un desastre regional. La infraestructura se definirá con **OpenTofu**: carpetas separadas por entorno y componente (`live/staging`, `live/prod`), cada una con su propio backend S3 cifrado y con bloqueo, y módulos reutilizables de red, cómputo y datos.

## Consecuencias

(+) Redundancia multizona y escalado automático sin comprar capacidad para el pico.
(+) Los datos vivos permanecen en una jurisdicción con una ley de protección de datos comparable (LGPD), lo que facilita la evaluación de transferencia internacional.
(+) Entornos reproducibles y auditables; el aislamiento por carpeta evita aplicar cambios en producción por error (Brikman, 2024).
(−) sa-east-1 es más cara que us-east-1; se compensa con instancias pequeñas, autoescalado y una sola NAT.
(−) La latencia de red desde Quito es de ≈ 150 ms, que se suma a la del servidor; por eso el SLI de latencia se mide en el balanceador y el portal usa CDN.
(−) Las copias en us-east-1 constituyen una transferencia internacional de datos personales; requieren cláusulas contractuales y la validación del delegado de protección de datos.
(−) Dependencia de un proveedor; se limita usando PostgreSQL, Docker y OpenTofu, que son portables.

## Cumplimiento

- Política como código sobre el `plan` de OpenTofu (checkov o conftest) en cada *pull request*: solo se permiten las regiones sa-east-1 y us-east-1, el cifrado debe estar activo en EBS, S3 y respaldos, y ningún grupo de seguridad puede abrir el puerto 22 a 0.0.0.0/0.
- Prueba de caos de zona: detener todas las instancias de una zona y comprobar que SLO-01 se mantiene.
- Revisión anual con el delegado de protección de datos del registro de transferencias internacionales.
