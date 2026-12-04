# logiandes-catagna

Documento vivo de la arquitectura en la nube de **LogiAndes**, operador logístico con servicios de pedidos, rastreo de flota, facturación electrónica y portal de clientes. Repositorio del proyecto integrador de la asignatura *Arquitectura de Soluciones en la Nube* (MASC0003). Autor: Freddy Catagña.

| Versión | Fecha | Entregable | Etiqueta |
|---|---|---|---|
| 1.0 | 2026-11-28 | Tarea 1: arquitectura inicial y revisión Well-Architected | — |
| 2.0 | 2026-11-30 | Tarea 2: infraestructura base como código (red, cómputo redundante, acceso endurecido) | `entregable-2` |
| 3.0 | 2026-12-03 | Tarea 3: capa de datos replicada (Patroni + etcd), respaldo continuo con pgBackRest, conmutación y PITR medidos | `entregable-3` |
| 4.0 | 2026-12-03 | Tarea 4: MinIO distribuido con TLS, SSE-KMS con claves en Vault (KES), rotación, mínimo privilegio y respaldos migrados | `entregable-4` |

## Cómo navegar el repositorio

```
logiandes-catagna/
├── README.md
├── docs/
│   ├── arquitectura.md                # documento de arquitectura (Tarea 1)
│   ├── revision-well-architected.md   # revisión Well-Architected y registro de riesgos
│   ├── informe-tarea2.md              # fuente del informe técnico de la Tarea 2
│   ├── informe-tarea3.md              # fuente del informe técnico de la Tarea 3
│   ├── informe-tarea4.md              # fuente del informe técnico de la Tarea 4
│   ├── diagramas/                     # C4 como código (c4_modelo.py -> workspace.dsl) y red de la Tarea 2 (red_dev.py)
│   └── adr/                           # ADR 0001 a 0006 (0005: replicación, T3; 0006: residencia de datos, T4)
├── data/                              # Tarea 3: Patroni, etcd, pgBackRest, HAProxy, pruebas y evidencias
├── storage/                           # Tarea 4: MinIO, KES, Vault, políticas IAM, scripts y evidencias (ver storage/README.md)
├── infra/
│   ├── bootstrap/                     # bucket del estado remoto y alerta de presupuesto (se ejecuta una vez)
│   ├── modules/
│   │   ├── network/                   # VPC, subredes pública/aplicación/datos por zona, rutas y grupos de seguridad
│   │   ├── compute/                   # nodos de aplicación (for_each por zona), bastión (y NAT temporal) y balanceador
│   │   ├── datos/                     # Tarea 3: miembros Patroni/etcd, nodo de restauración, bucket, IAM y secretos
│   │   ├── pki/                       # Tarea 4: CA del laboratorio (compartida por datos y almacenamiento)
│   │   └── almacen/                   # Tarea 4: MinIO distribuido, nodo de claves (Vault + KES), unidades EBS, IAM y secretos
│   ├── envs/dev/                      # backend.tf, main.tf, variables, salidas, cloud-init.yaml, terraform.tfvars.example
│   ├── scripts/                       # sesion.ps1, monitor.ps1/.sh, prueba-falla.ps1, pruebas-acceso.ps1
│   └── evidencias/                    # salidas de validate, tflint, gitleaks, plan, apply y pruebas
└── tools/build_docx.py                # genera los documentos Word/PDF con la carátula
```

## Infraestructura (Tarea 2)

Requisitos: OpenTofu ≥ 1.8, AWS CLI v2, tflint y gitleaks. La cuenta del curso solo permite la región **us-east-2**.

```powershell
aws login --region us-east-2                 # sesión temporal; no se crean claves de acceso
. .\infra\scripts\sesion.ps1                 # carga la región y TF_VAR_state_passphrase (desde fuera del repo)

# Una sola vez: bucket del estado remoto (versionado, cifrado, solo TLS) y presupuesto con alertas
cd infra\bootstrap; tofu init; tofu apply -var-file=bootstrap.tfvars

# Entorno dev
cd ..\envs\dev
copy terraform.tfvars.example terraform.tfvars   # completar bucket, IP /32 y ruta de la clave pública
tofu init
tofu fmt -check -recursive ..\..; tofu validate; tflint --chdir ..\.. --recursive
tofu plan -out=tfplan; tofu apply tfplan

# Pruebas y limpieza
..\..\scripts\pruebas-acceso.ps1
..\..\scripts\prueba-falla.ps1 -Modo destruir -Nodo nodo-b-1
tofu destroy
```

El estado se guarda en S3 con bloqueo nativo (`use_lockfile`) y cifrado por OpenTofu (AES-GCM, frase en `TF_VAR_state_passphrase`). Ningún secreto, estado ni `*.tfvars` real se versiona (ver `.gitignore`; verificado con `gitleaks`).

## Capa de datos (Tarea 3)

Ver [data/README.md](data/README.md): ruta elegida (Patroni + etcd en VM), despliegue, pruebas de acceso, experimentos de conmutación, PITR y análisis.

## Almacenamiento de objetos (Tarea 4)

Ver [storage/README.md](storage/README.md): topología, jerarquía de claves, procedimientos de desellado, rotación y regeneración del root, y cómo reproducir las pruebas.

## Regenerar diagramas y documentos

```bash
cd docs/diagramas && python c4_modelo.py && python red_dev.py
python tools/build_docx.py --plantilla <caratula.docx> --salida Catagna_Freddy_Tarea1.docx --repo <url> --pdf
python tools/build_docx.py --entregable 2 --plantilla <caratula.docx> --salida Catagna_Freddy_Tarea2.docx --repo <url> --pdf
python docs/diagramas/capa_datos.py && python data/scripts/analizar.py
python tools/build_docx.py --entregable 3 --plantilla <caratula.docx> --salida Catagna_Freddy_Tarea3.docx --repo <url> --pdf
python docs/diagramas/almacenamiento.py
python tools/build_docx.py --entregable 4 --plantilla <caratula.docx> --salida Catagna_Freddy_Tarea4.docx --repo <url> --pdf
```

## Convenciones

- Los ADR siguen el formato de Nygard ampliado. Un ADR aceptado no se reescribe: se reemplaza por uno nuevo o se le añade una sección de actualización fechada.
- Los identificadores se mantienen estables entre entregas: características (Tabla 1), SLO-0X, R-XX y ADR-000X.
- Cada riesgo alto debe tener una acción y una tarea asignada; la revisión se repetirá en el Proyecto Final.
