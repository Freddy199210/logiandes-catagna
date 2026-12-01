# Resumen de la prueba de falla (falla-servicio-20261130-211207)

- Solicitudes registradas: 144 (una por segundo); durante y después de la falla: 114
- Solicitudes fallidas: **13** (9.03 %)
- Inicio de la falla: 21:12:54; inicio de la recuperación: 21:13:58; fin del comando de recuperación: 21:13:58
- nodo-a-1 no respondió después del inicio de la falla
- Primer cambio de estado del destino original en el balanceador: 21:13:15 (21 s después)
- Nuevo destino sano: n/d
- Primera respuesta de nodo-a-1 tras la recuperación: 21:14:18 (20 s desde el inicio de la recuperación)
- Tiempo de respuesta (solicitudes exitosas): mediana 0.259 s; máximo 0.733 s

## Solicitudes fallidas

    21:12:57 200 0.263261s sin-respuesta
    21:12:59 502 0.259772s sin-respuesta
    21:13:00 200 0.262359s sin-respuesta
    21:13:02 502 0.245126s nodo-b-1
    21:13:03 502 0.281895s nodo-b-1
    21:13:04 502 0.255158s nodo-b-1
    21:13:05 502 0.260800s sin-respuesta
    21:13:06 200 0.267976s sin-respuesta
    21:13:08 502 0.269856s nodo-b-1
    21:13:09 502 0.257744s nodo-b-1
    21:13:10 502 0.253174s nodo-b-1
    21:13:11 502 0.250632s nodo-b-1
    21:13:12 502 0.260364s sin-respuesta

## Cambios de estado de los destinos

    21:12:24 i-04340039188d9218e healthy None
    21:12:24 i-02fed9b951ce90281 healthy None
    21:13:15 i-04340039188d9218e unhealthy Target.FailedHealthChecks
    21:14:17 i-04340039188d9218e healthy None
