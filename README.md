# logiandes-catagna

Documento vivo de la arquitectura en la nube de **LogiAndes**, operador logístico con servicios de pedidos, rastreo de flota, facturación electrónica y portal de clientes. Repositorio del proyecto integrador de la asignatura *Arquitectura de Soluciones en la Nube* (MASC0003). Autor: Freddy Catagña.

| Versión | Fecha | Entregable |
|---|---|---|
| 1.0 | 2026-11-28 | Tarea 1: arquitectura inicial y revisión Well-Architected |

## Cómo navegar el repositorio

```
logiandes-catagna/
├── README.md                          # este archivo
├── docs/
│   ├── arquitectura.md                # fuente del documento de arquitectura (secciones 1 a 7)
│   ├── revision-well-architected.md   # lista de verificación, criterio HRI/MRI y registro de riesgos
│   ├── diagramas/
│   │   ├── c4_modelo.py               # modelo C4 como código (fuente única)
│   │   ├── workspace.dsl              # Structurizr DSL generado desde el modelo
│   │   ├── c4-contexto.png            # nivel 1, exportado
│   │   └── c4-contenedores.png        # nivel 2, exportado (marca la redundancia y los puntos únicos de falla)
│   └── adr/
│       ├── 0001-estilo-arquitectonico.md
│       ├── 0002-estrategia-de-recuperacion.md
│       ├── 0003-modelo-de-despliegue.md
│       └── 0004-integracion-asincrona-con-colas.md
└── tools/
    └── build_docx.py                  # genera el documento Word (y el PDF) a partir de docs/
```

Orden de lectura recomendado: `docs/arquitectura.md`, luego los ADR y, por último, `docs/revision-well-architected.md`.

## Regenerar los diagramas

```bash
cd docs/diagramas
python c4_modelo.py          # requiere matplotlib; actualiza workspace.dsl y las dos imágenes
```

Para ver el DSL con el renderizador oficial de Structurizr:

```bash
docker run -it --rm -p 8080:8080 -v "$PWD":/usr/local/structurizr structurizr/lite
```

## Generar el documento Word y PDF

```bash
python tools/build_docx.py --plantilla <documento_con_caratula.docx> --salida Catagna_Freddy_Tarea1.docx --repo <url-del-repositorio> --pdf
```

El script conserva la carátula de la plantilla, convierte `docs/arquitectura.md` en el cuerpo del documento y añade como anexos los ADR y la lista de verificación Well-Architected. La exportación a PDF usa Microsoft Word (Windows).

## Convenciones

- Los ADR siguen el formato de Nygard ampliado; un ADR aceptado no se edita: se reemplaza por uno nuevo.
- Los identificadores se mantienen estables entre entregas: características (Tabla 1), SLO-0X, R-XX y ADR-000X.
- Cada riesgo alto debe tener una acción y una tarea asignada; la revisión se repetirá en el Proyecto Final.
