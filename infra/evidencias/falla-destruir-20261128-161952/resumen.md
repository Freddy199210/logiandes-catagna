# Resumen de la prueba de falla (falla-destruir-20261128-161952)

- Solicitudes registradas: 509 (una por segundo); durante y después de la falla: 480
- Solicitudes fallidas: **1** (0.20 %)
- Inicio de la falla: 16:20:39; inicio de la recuperación: 16:25:44; fin del comando de recuperación: 16:27:12
- Última respuesta de nodo-b-1 tras la falla: 16:22:01 (82 s después)
- Primer cambio de estado del destino original en el balanceador: 16:22:02 (83 s después)
- Nuevo destino sano: 16:28:11 (147 s desde el inicio de la recuperación; 59 s desde el fin del comando)
- Primera respuesta de nodo-b-1 tras la recuperación: 16:28:14 (150 s desde el inicio de la recuperación)
- Tiempo de respuesta (solicitudes exitosas): mediana 0.258 s; máximo 0.924 s

## Solicitudes fallidas

    16:22:03 502 0.270380s sin-respuesta

## Cambios de estado de los destinos

    16:20:09 i-04340039188d9218e healthy None
    16:20:09 i-0995b238bf59cdb93 healthy None
    16:22:02 i-0995b238bf59cdb93 draining Target.DeregistrationInProgress
    16:27:10 i-02fed9b951ce90281 initial Elb.RegistrationInProgress
    16:27:23 i-02fed9b951ce90281 unhealthy Target.FailedHealthChecks
    16:28:11 i-02fed9b951ce90281 healthy None
