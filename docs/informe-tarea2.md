# Informe técnico · Tarea 2

Infraestructura base de LogiAndes como código · Entregable 2 del proyecto integrador · Autor: Freddy Catagña · Repositorio: https://github.com/Freddy199210/logiandes-catagna (etiqueta `entregable-2`)

<!-- docx:start -->

## 1. Ruta elegida y red desplegada

Se eligió la **Ruta A (nube pública AWS)**, coherente con el ADR-0003 de la Tarea 1. Toda la infraestructura se crea y se destruye solo con OpenTofu 1.13 y el proveedor `hashicorp/aws` 6.74, sin pasos manuales. La cuenta del curso pertenece a una organización de AWS cuya política de control de servicios (SCP) deniega cualquier acción fuera de **us-east-2 (Ohio)**; por eso el entorno se desplegó en las zonas **us-east-2a** y **us-east-2b** y no en São Paulo (ver Sección 6). La Figura 1 muestra la red desplegada.

**Figura 1.** Red desplegada en el entorno dev (AWS us-east-2)

![Red desplegada](diagramas/red-dev.png){width=16}

*Fuente:* elaboración propia, generada con `docs/diagramas/red_dev.py` a partir de las salidas de `tofu apply`.

**Tabla 1.** Diferencias respecto de la red objetivo descrita en el enunciado

<!-- widths: 3.2,4.6,8.2 -->
| Elemento | Red objetivo | Implementación y justificación |
|---|---|---|
| Subred pública | Una | **Dos** (10.0.0.0/24 y 10.0.1.0/24), una por zona: el balanceador de aplicaciones de AWS exige subredes en al menos dos zonas. El bastión usa la de la zona a. |
| Subredes de aplicación | Dos privadas | Dos (10.0.10.0/24 y 10.0.11.0/24), una por zona, sin ruta a Internet. |
| Subred de datos | Una, sin salida a Internet | **Dos** (10.0.20.0/24 y 10.0.21.0/24) con solo la ruta local: la base replicada de la Tarea 3 necesita una subred de datos por zona. |
| Salida a Internet de los nodos | No se exige en el texto | **Sin NAT** en dev (variable `habilitar_nat = false`): el servicio de prueba solo usa Python 3 de la imagen, se ahorra el costo por hora de la NAT y se reduce la superficie de ataque. |
| Región | — | us-east-2, impuesta por la SCP de la cuenta; la región es una variable, de modo que el entorno puede recrearse en sa-east-1 sin cambiar los módulos. |

*Fuente:* elaboración propia.

## 2. Módulos, variables, salidas y flujo de trabajo

El código está en `infra/`, separado por módulos y por entorno (Brikman, 2024). Los módulos reciben todos sus parámetros como variables con tipo, descripción y validaciones, y exponen salidas que el entorno compone. Los nodos se crean con `for_each` sobre un mapa calculado (`nodo-a-1`, `nodo-b-1`, …), nunca con bloques duplicados; con `nodos_por_zona = 1` y dos zonas resultan dos nodos. Cada nodo es una instancia del submódulo `compute/nodo`, que agrupa la máquina y su registro en el balanceador (ver Sección 5).

**Tabla 2.** Variables y salidas principales de los módulos

<!-- tablefont: 8.5 -->
<!-- widths: 1.9,7.6,6.5 -->
| Módulo | Variables (tipo) | Salidas |
|---|---|---|
| `network` | `nombre` (string); `cidr` (string, valida /20 o mayor); `zonas` (list(string), ≥ 2); `admin_cidr` (string, valida /32); `puerto_app` (number, 8080); `puerto_datos` (number, 5432); `habilitar_nat` (bool); `etiquetas` (map) | `vpc_id`, `zonas`, `subredes_publicas`, `subred_publica`, `subredes_app`, `subredes_datos`, `cidrs`, `grupos_seguridad`, `nat_habilitada` |
| `compute` | `nombre`; `vpc_id`; `zonas`; `subredes_app` y `subredes_publicas` (list(string), ≥ 2); `grupos_seguridad` (object); `nodos_por_zona` (number, 1 a 3); `tipo_instancia` (t3.micro); `ssh_public_key` (valida formato OpenSSH); `cloud_init_ruta`; `health_check` (object: path, interval, unhealthy_threshold, healthy_threshold, timeout; valida interval × umbral < 30 s); `retiro_conexiones` (number, 5 s) | `lb_dns`, `lb_url`, `target_group_arn`, `nodos` (zona, IP privada e ID), `bastion_ip_publica`, `tiempo_retiro_esperado_s` |

*Fuente:* `infra/modules/*/variables.tf` y `outputs.tf`.

El entorno `envs/dev` invoca ambos módulos, lee la clave **pública** con `file()` y entrega el `cloud-init.yaml`, que crea el usuario `deploy` con la llave, aplica el endurecimiento de SSH y levanta el servicio HTTP de prueba en el puerto 8080 (`/healthz` y `/`, que responde el nombre y la zona del nodo). Las instancias usan IMDSv2 obligatorio y discos cifrados.

**Flujo de trabajo con estado remoto.** (1) `infra/bootstrap` crea una sola vez el bucket S3 del estado (versionado, cifrado SSE, sin acceso público y solo TLS) y la alerta de presupuesto de USD 10 con avisos al 50, 80 y 100 %. (2) `aws login` abre una sesión temporal, sin claves de acceso permanentes, y `sesion.ps1` carga la frase de cifrado en `TF_VAR_state_passphrase` desde fuera del repositorio. (3) `tofu init` configura el backend S3 con `use_lockfile = true`. (4) `tofu fmt -check`, `tofu validate`, `tflint` y `gitleaks`. (5) `tofu plan -out=tfplan` y `tofu apply tfplan`. (6) `tofu destroy` al terminar cada sesión. El plan creó **40 recursos** y el `apply` tardó 162 s (Anexo A).

## 3. Firewall de mínimo privilegio y endurecimiento de SSH

Cada rol tiene su grupo de seguridad. El proveedor elimina la regla de salida «permitir todo» que AWS crea por defecto, de modo que solo existen las reglas de la Tabla 3 y todo lo demás queda denegado, tanto de entrada como de salida.

**Tabla 3.** Matriz de reglas implementada

<!-- tablefont: 8.5 -->
<!-- widths: 3.0,3.2,2.4,3.6,3.8 -->
| Origen | Destino | Puerto / protocolo | Regla OpenTofu | Propósito |
|---|---|---|---|---|
| Internet (0.0.0.0/0) | Balanceador (`sg-alb`) | 80, 443 / TCP | `alb_web` (for_each) | Tráfico de usuarios (443 reservado para TLS) |
| IP del administrador (/32) | Bastión (`sg-bastion`) | 22 / TCP | `bastion_ssh` | Acceso administrativo |
| `sg-alb` | Nodos (`sg-app`) | 8080 / TCP | `alb_a_app` (salida) + `app_desde_alb` (entrada) | Tráfico de aplicación y health checks |
| `sg-bastion` | Nodos (`sg-app`) | 22 / TCP | `bastion_a_app` (salida) + `app_ssh_desde_bastion` (entrada) | Administración por ProxyJump |
| Subredes de aplicación (10.0.10.0/24 y 10.0.11.0/24) | Datos (`sg-datos`) | 5432 / TCP | `app_a_datos` (salida) + `datos_desde_app` (entrada, for_each) | Reservado para PostgreSQL (Tarea 3) |
| Cualquier otro | Cualquier destino | — | Sin regla | Denegado por defecto |

*Fuente:* `infra/modules/network/main.tf`.

El endurecimiento se aplica en todos los nodos y en el bastión mediante `cloud-init`, en `/etc/ssh/sshd_config.d/99-logiandes.conf` (`PasswordAuthentication no`, `KbdInteractiveAuthentication no`, `PermitRootLogin no`, `PubkeyAuthentication yes`, `AllowUsers deploy`). El script `pruebas-acceso.ps1` lo verificó desde Internet (Tabla 4); la configuración efectiva leída con `sshd -T` en `nodo-a-1` coincide con la declarada (Anexo C).

**Tabla 4.** Pruebas de acceso y de puertos

<!-- tablefont: 8.5 -->
<!-- widths: 7.0,5.6,3.4 -->
| Prueba | Resultado observado | ¿Esperado? |
|---|---|---|
| SSH con llave al bastión como `deploy` | Sesión abierta (`ip-10-0-0-25`) | Sí |
| SSH por contraseña al bastión | `Permission denied (publickey)` | Sí, rechazado |
| SSH como `root` al bastión, con llave | `Permission denied (publickey)` | Sí, rechazado |
| SSH a `nodo-a-1` con `ProxyJump` por el bastión | Sesión abierta (`ip-10-0-10-152`) | Sí |
| SSH por contraseña y como `root` al nodo | `Permission denied (publickey)` en ambos | Sí, rechazado |
| Bastión: puertos 80, 8080 y 3389; balanceador: 22, 8080 y 5432 | Cerrados o filtrados | Sí |
| Balanceador: puerto 80; bastión: 22 desde la IP autorizada | Abiertos | Sí |

*Fuente:* `infra/evidencias/07-acceso-ssh-firewall.log`.

**Un hallazgo sobre la regla /32.** En la primera prueba el SSH al bastión agotaba el tiempo de espera aunque la regla contenía la IP que informaba el servicio web de consulta. Los VPC Flow Logs mostraron que el proveedor de Internet usa NAT compartido y sacaba el SSH por **otra** dirección. Se corrigió `admin_cidr` y se aplicó con OpenTofu, sin ampliar la regla a `0.0.0.0/0`. Los mismos registros muestran un escáner externo rechazado en el puerto 22 (`09-flowlogs-ssh-rechazado.log`). Los recursos de diagnóstico se eliminaron después.

## 4. Estado remoto con bloqueo y repositorio sin secretos

El estado vive en `s3://logiandes-catagna-tfstate-<cuenta>/dev/infra.tfstate`. Para demostrar el **bloqueo** se lanzaron dos `tofu plan` simultáneos: mientras el primero trabajaba apareció el objeto `dev/infra.tfstate.tflock` en el bucket, y el segundo falló con «Error acquiring the state lock» y la información del bloqueo (ID, operación, usuario y hora). Al terminar el primero, el `.tflock` desapareció. El **cifrado** de OpenTofu (PBKDF2 + AES-GCM, con `enforced = true` para estado y planes) se verificó descargando el objeto: solo contiene los campos `meta` y `encrypted_data`, y ninguna cadena de recurso en texto plano (Anexo B).

`.gitignore` excluye `*.tfstate*`, `*.tflock`, `.terraform/`, `*.tfvars` (salvo los `.example`), planes, claves privadas y archivos `.env`. **gitleaks 8.30** se ejecutó sobre el historial (`gitleaks git`: 2 commits previos) y sobre todos los archivos en disco, incluidos los no versionados (`gitleaks dir`), con el resultado **«no leaks found»** en ambos casos (Anexo B).

## 5. Prueba de falla de un nodo

**Método.** Antes de la prueba se verificaron `tofu fmt -check`, `tofu validate` y `tflint` sin hallazgos, y se guardaron `plan` y `apply`. El script `prueba-falla.ps1` ejecuta en paralelo el monitor (una muestra por segundo: código de `/healthz`, tiempo y nodo que responde a `/`) y un registro de la salud de los destinos cada 2 s. Una muestra se cuenta como fallida si el código no es 200 o si ningún nodo responde. Se hicieron dos pruebas con la configuración final: **destruir** un nodo con OpenTofu y recrearlo, y **detener el servicio** de un nodo sin avisar al balanceador, para medir la detección por health checks.

**Tabla 5.** Resultados de las pruebas de falla

<!-- tablefont: 8.5 -->
<!-- widths: 5.6,5.2,5.2 -->
| Métrica | Destrucción de `nodo-b-1` | Servicio detenido en `nodo-a-1` |
|---|---|---|
| Muestras registradas | 509 | 144 |
| Duración de la falla antes de recuperar | 5 min 5 s | 64 s |
| Muestras fallidas | **1** (0,20 %) | **13** (9,03 %), todas entre 21:12:57 y 21:13:12 |
| Retiro del nodo por el balanceador | `draining` a las 16:22:02 (baja voluntaria del registro) | `unhealthy` a los **21 s** de la orden (esperado ≈ 20 s) |
| Reincorporación | Nodo nuevo sano 147 s después de iniciar `tofu apply` (59 s después de que terminó) | Sano **19 s** después de reiniciar el servicio; primera respuesta a los 20 s |
| Tiempo de respuesta (mediana) | 0,258 s | 0,259 s |

*Fuente:* `infra/evidencias/falla-destruir-20261128-161952/` y `falla-servicio-20261130-211207/`.

**Análisis.** Los dos casos muestran el comportamiento distinto de una baja **ordenada** y de una falla **abrupta**. Al destruir con OpenTofu, primero se elimina el registro del nodo y el balanceador deja de enviarle tráfico antes de que se apague: solo falló una solicitud (un 502 a las 16:22:03). Cuando el servicio se detiene sin aviso, el balanceador sigue repartiendo solicitudes al nodo caído hasta acumular dos health checks fallidos. Durante esa ventana de unos 16 s falló aproximadamente la mitad de las peticiones, que es la proporción que le tocaba a ese nodo. El tiempo medido coincide con el teórico: intervalo × umbral = 10 s × 2 = 20 s, menor que los 30 s exigidos.

**Qué parámetro ajustar y qué riesgo introduce.** Bajar el intervalo de 10 s a 5 s (el mínimo del balanceador de aplicaciones, con umbral 2) reduciría la detección a unos 10 s y, con ello, aproximadamente a la mitad las solicitudes fallidas. El riesgo es retirar nodos sanos por una pausa breve (recolección de basura, pico de CPU, pérdida puntual de red) y provocar oscilaciones: con solo dos nodos, un retiro falso deja toda la carga en uno. El `timeout` (3 s) tendría que seguir siendo menor que el intervalo. Para este servicio se mantiene 10 s × 2 y se complementa con reintentos idempotentes en el cliente, que ocultan las fallas de la ventana de detección sin volver más sensible el health check. Frente a SLO-01 (99,9 %, ≈ 43 min/mes de presupuesto), una ventana de 16 s con la mitad de las solicitudes fallando consume unos 8 s equivalentes por incidente.

**Hallazgo corregido: radio de impacto de destroy -target.** La primera ejecución de la prueba **falló**: 305 de 506 muestras con error y unos 5 minutos sin servicio (16:07:17 a 16:12:26). La causa fue que los registros en el balanceador eran un solo recurso con `for_each`, y `destroy -target` del nodo retiró **ambos** destinos, no solo el del nodo destruido. Se refactorizó el módulo `compute` para que cada nodo sea un submódulo con su instancia y su registro, y los recursos existentes se reubicaron con bloques `moved` sin recrearlos (`Plan: 0 to add, 1 to change, 0 to destroy`; el único cambio fue la regla SSH). La repetición dio el resultado de la Tabla 5. La evidencia de la prueba fallida se conserva en `falla-destruir-20261128-160504/`.

**Limpieza.** Al terminar, `tofu destroy` eliminó los 40 recursos y se comprobó que no quedaran instancias, balanceadores, IP elásticas ni volúmenes. Solo permanecen el bucket del estado y el presupuesto.

## 6. Actualización del ADR-0003 y trazabilidad con la Tarea 1

Se añadió al ADR-0003 una sección de actualización fechada con los cuatro cambios que impuso la implementación: región us-east-2 por la SCP de la cuenta, VPC 10.0.0.0/16 con una subred de cada tipo por zona, bastión con SSH por llave en lugar de SSM Session Manager para el curso, y entorno dev sin NAT. La región de recuperación us-east-1 del ADR-0002 tampoco está permitida, por lo que la copia de respaldos entre regiones se replanteará en la Tarea 3.

**Tabla 6.** Riesgos de la revisión Well-Architected atendidos en esta tarea

<!-- widths: 1.4,5.2,9.4 -->
| ID | Riesgo (Tarea 1) | Cómo se atendió |
|---|---|---|
| R-02 | Escalado manual del cómputo | Nodos definidos por variable (`nodos_por_zona`) y creados con `for_each`; el autoescalado por cola queda para la siguiente iteración. |
| R-06 | SSH público con contraseña | Bastión único con SSH por llave desde una /32; nodos sin IP pública; contraseña y root deshabilitados (Sección 3). |
| R-07 | Secretos en archivos y estado local | Estado remoto cifrado y con bloqueo; frase fuera del repositorio; gitleaks sin hallazgos (Sección 4). |
| R-12 | Sin presupuesto ni etiquetas | AWS Budgets de USD 10 con alertas y etiquetas por defecto (`Proyecto`, `Entorno`, `Gestionado`). |
| R-14 | Infraestructura manual | Todo el entorno se crea y destruye con OpenTofu; validación con `fmt`, `validate` y `tflint`. |
| Punto único de falla del cómputo | Un solo nodo | Dos nodos en zonas distintas detrás de un balanceador con health checks, demostrado en la Sección 5. |

*Fuente:* elaboración propia a partir de la Tabla 7 del documento de arquitectura.

## Referencias

Amazon Web Services. (s.f.). *Health checks for Application Load Balancer target groups*. Recuperado el 28 de noviembre de 2026, de https://docs.aws.amazon.com/elasticloadbalancing/latest/application/target-group-health-checks.html

Brikman, Y. (2024). *Terraform: Up and running* (3.ª ed., edición en español). O'Reilly Media. https://www.oreilly.com/library/view/terraform-up-and/9781098182021/

OpenTofu. (s.f.). *State and plan encryption*. Recuperado el 28 de noviembre de 2026, de https://opentofu.org/docs/language/state/encryption/

<!-- pagebreak -->

## Anexo A. Plan, aplicación y destrucción

```
tofu plan      ->  Plan: 40 to add, 0 to change, 0 to destroy.
tofu apply     ->  Apply complete! Resources: 40 added, 0 changed, 0 destroyed.   (162 s)
Refactorización->  Plan: 0 to add, 1 to change, 0 to destroy.
tofu destroy   ->  Destroy complete! Resources: 40 destroyed.

tofu fmt -check -recursive   -> código 0
tofu validate                -> Success! The configuration is valid.
tflint --recursive           -> código 0 (sin hallazgos)
```

Balanceo entre zonas (`06-balanceo.log`):

```
15:58:21 {"nodo": "nodo-a-1", "zona": "us-east-2a", "host": "ip-10-0-10-152"}
15:58:21 {"nodo": "nodo-b-1", "zona": "us-east-2b", "host": "ip-10-0-11-223"}
15:58:22 {"nodo": "nodo-a-1", "zona": "us-east-2a", "host": "ip-10-0-10-152"}
15:58:22 {"nodo": "nodo-b-1", "zona": "us-east-2b", "host": "ip-10-0-11-223"}
```

## Anexo B. Estado remoto con bloqueo, cifrado y gitleaks

```
Objetos del bucket mientras la operación A mantiene el bloqueo:
  dev/infra.tfstate          93795 bytes
  dev/infra.tfstate.tflock     249 bytes
Operación B (tofu plan -lock-timeout=0s):
  Error: Error acquiring the state lock
  api error PreconditionFailed
  Operation: OperationTypePlan   Who: <operador>@<equipo>
Operación A: No changes. Your infrastructure matches the configuration.
Después: solo queda dev/infra.tfstate (bloqueo liberado)
Versionado: Enabled    Cifrado del bucket: AES256

Inicio del objeto en S3:  {"serial":2, ... "meta":{"key_provider.pbkdf2.clave":"..."},
                           "encrypted_data":"DMuMOzK7AFry..."}
¿Contiene 'aws_instance' en texto plano?  False
```

```
gitleaks 8.30.1
gitleaks git .  ->  2 commits scanned ... no leaks found   (código 0)
gitleaks dir .  ->  ~608 KB scanned   ... no leaks found   (código 0)
```

## Anexo C. Endurecimiento de SSH

```
> ssh deploy@<bastion> (solo contraseña)      deploy@<bastion>: Permission denied (publickey).
> ssh root@<bastion> (con llave)              root@<bastion>: Permission denied (publickey).
> ssh -J deploy@<bastion> deploy@10.0.10.152  ip-10-0-10-152 / deploy
    permitrootlogin no
    pubkeyauthentication yes
    passwordauthentication no
    kbdinteractiveauthentication no
    allowusers deploy
> ssh -J ... deploy@10.0.10.152 (contraseña)  Permission denied (publickey).
> ssh -J ... root@10.0.10.152                 Permission denied (publickey).
```

## Anexo D. Extractos del monitor (hora, código, tiempo, nodo)

Destrucción de `nodo-b-1` (la única solicitud fallida):

```
16:22:00 200 0.253442s nodo-b-1
16:22:01 200 0.267291s nodo-b-1
16:22:02 200 0.251151s nodo-a-1
16:22:03 502 0.270380s sin-respuesta
16:22:04 200 0.248912s nodo-a-1
16:22:05 200 0.251458s nodo-a-1
```

Servicio detenido en `nodo-a-1` (ventana de detección). El código corresponde a `/healthz` y el nodo a la petición a `/`; son dos solicitudes distintas, por eso aparece `502` junto a `nodo-b-1`.

```
21:12:56 200 0.254017s nodo-b-1
21:12:57 200 0.263261s sin-respuesta
21:12:58 200 0.258529s nodo-b-1
21:12:59 502 0.259772s sin-respuesta
21:13:02 502 0.245126s nodo-b-1
21:13:05 502 0.260800s sin-respuesta
21:13:08 502 0.269856s nodo-b-1
21:13:12 502 0.260364s sin-respuesta
21:13:13 200 0.277557s nodo-b-1
21:13:14 200 0.247218s nodo-b-1
```
