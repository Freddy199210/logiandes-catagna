"""Modelo C4 de LogiAndes como código.

Una sola fuente genera:
  * workspace.dsl            -> Structurizr DSL (abrir con Structurizr Lite o structurizr.com/dsl)
  * c4-contexto.png          -> diagrama de contexto (nivel 1)
  * c4-contenedores.png      -> diagrama de contenedores (nivel 2)

Uso:  python c4_modelo.py        (requiere matplotlib)
"""
from __future__ import annotations

import textwrap
from dataclasses import dataclass, field
from pathlib import Path

import matplotlib

matplotlib.use("Agg")
import matplotlib.pyplot as plt
from matplotlib.patches import Circle, Ellipse, FancyArrowPatch, FancyBboxPatch, Rectangle

AQUI = Path(__file__).resolve().parent

COLORES = {
    "persona": "#08427B",
    "sistema": "#1168BD",
    "externo": "#8C8C8C",
    "contenedor": "#438DD5",
    "bd": "#438DD5",
    "cola": "#5A9BD8",
}
VERDE, ROJO = "#2E9E44", "#D62728"
TIPOS = {
    "persona": "Persona",
    "sistema": "Sistema de software",
    "externo": "Sistema externo",
    "contenedor": "Contenedor",
    "bd": "Contenedor: base de datos",
    "cola": "Contenedor: cola",
}


@dataclass
class Elemento:
    id: str
    tipo: str  # persona | sistema | externo | contenedor | bd | cola
    nombre: str
    descripcion: str
    tecnologia: str = ""
    marca: str = ""  # "redundante" | "spof" | ""
    insignia: str = ""


@dataclass
class Relacion:
    origen: str
    destino: str
    proposito: str
    protocolo: str
    t: float = 0.5  # posición de la etiqueta sobre la línea
    dx: float = 0.0
    dy: float = 0.0
    doble: bool = False
    ancho: int = 0  # columnas de la etiqueta (0 = valor por defecto)
    curva: float = 0.0  # curvatura de la flecha (0 = recta)


# ----------------------------------------------------------------------------
# Modelo
# ----------------------------------------------------------------------------
E = {
    e.id: e
    for e in [
        # Personas
        Elemento("cliente", "persona", "Cliente corporativo", "Registra pedidos y sigue sus envíos."),
        Elemento("operador", "persona", "Operador de despacho", "Asigna rutas y vigila la flota."),
        Elemento("conductor", "persona", "Conductor", "Reporta posiciones y pruebas de entrega."),
        Elemento("analista", "persona", "Analista de facturación", "Resuelve comprobantes rechazados."),
        # Sistemas externos
        Elemento("erp", "externo", "ERP del cliente", "Sistema del cliente que crea pedidos por API.", "REST"),
        Elemento("sri", "externo", "Servicio web del SRI", "Recibe y autoriza comprobantes electrónicos.", "SOAP"),
        Elemento("correo", "externo", "Servicio de correo", "Envía notificaciones y comprobantes.", "Amazon SES"),
        Elemento("mapas", "externo", "Proveedor de mapas", "Teselas y geocodificación.", "OpenStreetMap"),
        # Sistema
        Elemento("logiandes", "sistema", "Plataforma LogiAndes",
                 "Pedidos, rastreo de flota, facturación electrónica y portal para clientes y operadores.",
                 "AWS sa-east-1"),
        # Contenedores
        Elemento("app", "contenedor", "App móvil del conductor",
                 "Envía posiciones cada 30 s; guarda 24 h sin cobertura.", "Android, Kotlin"),
        Elemento("portal", "contenedor", "Portal web",
                 "SPA para clientes, operadores y analistas.", "React, CloudFront + S3",
                 "redundante", "CDN multizona"),
        Elemento("idp", "contenedor", "Proveedor de identidad",
                 "Usuarios, roles y tokens JWT.", "Amazon Cognito, OIDC", "redundante", "Administrado"),
        Elemento("alb", "contenedor", "Balanceador de aplicaciones",
                 "TLS 1.2+ y enrutamiento por ruta: /api/pedidos, /api/rastreo, /api/facturacion.",
                 "AWS ALB", "redundante", "2 zonas"),
        Elemento("pedidos", "contenedor", "Servicio de Pedidos",
                 "Alta, consulta y estados de pedidos; prueba de entrega con URL prefirmada.",
                 "Java 21, Spring Boot, Docker", "redundante", "2 zonas"),
        Elemento("rastreo", "contenedor", "Servicio de Rastreo",
                 "API de ingesta (HTTP 202), consumidor por lotes y consulta de posiciones.",
                 "Java 21, Spring Boot, Docker", "redundante", "Elástico 2-6"),
        Elemento("facturacion", "contenedor", "Servicio de Facturación",
                 "Genera, firma y envía comprobantes; reintentos idempotentes.",
                 "Java 21, Spring Boot, Docker", "redundante", "2 zonas"),
        Elemento("cola_gps", "cola", "Cola de posiciones",
                 "posiciones-gps; retención 4 días; DLQ.", "Amazon SQS estándar", "redundante", "Administrado"),
        Elemento("cola_fact", "cola", "Cola de comprobantes",
                 "comprobantes.fifo: evento «pedido entregado», deduplicación y DLQ.", "Amazon SQS FIFO", "redundante", "Administrado"),
        Elemento("bd_trans", "bd", "Base transaccional",
                 "Esquemas pedidos y facturacion. Primaria + réplica.",
                 "PostgreSQL 16, EC2", "redundante", "Réplica 2 zonas"),
        Elemento("bd_rastreo", "bd", "Base de rastreo",
                 "Serie temporal de posiciones. WAL cada 5 min a us-east-1.",
                 "PostgreSQL 16 + TimescaleDB", "spof", "SPOF"),
        Elemento("objetos", "bd", "Almacén de objetos",
                 "XML/PDF de comprobantes y fotos de entrega. Versionado + Object Lock.",
                 "Amazon S3", "redundante", "≥ 3 zonas"),
        Elemento("observabilidad", "contenedor", "Observabilidad",
                 "Métricas de SLI, registros y alertas por tasa de consumo.",
                 "Prometheus, Grafana, Loki", "spof", "SPOF (fuera de ruta crítica)"),
        Elemento("respaldo", "bd", "Bucket de respaldos (DR)",
                 "WAL y respaldos de ambas bases y réplica de objetos para desastre regional.",
                 "Amazon S3, us-east-1", "redundante", "Otra región"),
    ]
}

R_CONTEXTO = [
    Relacion("cliente", "logiandes", "Registra y consulta pedidos", "HTTPS", t=0.45),
    Relacion("operador", "logiandes", "Asigna rutas y vigila la flota", "HTTPS", t=0.45),
    Relacion("conductor", "logiandes", "Envía posiciones y entregas", "HTTPS/JSON", t=0.45),
    Relacion("analista", "logiandes", "Gestiona comprobantes rechazados", "HTTPS", t=0.45),
    Relacion("erp", "logiandes", "Crea pedidos por API", "REST/HTTPS, OAuth 2.0", t=0.5),
    Relacion("logiandes", "sri", "Envía y consulta comprobantes", "SOAP/HTTPS", t=0.55),
    Relacion("logiandes", "correo", "Envía notificaciones", "HTTPS (API SES)", t=0.55),
    Relacion("logiandes", "mapas", "Obtiene teselas y geocodifica", "HTTPS", t=0.55),
]

R_CONTENEDORES = [
    Relacion("conductor", "app", "Usa", "", t=0.22, dx=2),
    Relacion("cliente", "portal", "Usa", "HTTPS", t=0.45),
    Relacion("operador", "portal", "Usa", "HTTPS", t=0.45),
    Relacion("analista", "portal", "Usa", "HTTPS", t=0.35),
    Relacion("portal", "idp", "Autentica", "OIDC/HTTPS", t=0.5, dy=1.6),
    Relacion("portal", "mapas", "Carga teselas", "HTTPS", t=0.62),
    Relacion("portal", "alb", "Llama a la API", "HTTPS/JSON", t=0.5),
    Relacion("app", "alb", "Envía posiciones y entregas", "HTTPS/JSON, JWT", t=0.5, dx=-3),
    Relacion("erp", "alb", "Crea pedidos", "REST/HTTPS, OAuth 2.0", t=0.5, dy=1.7),
    Relacion("alb", "rastreo", "/api/rastreo", "HTTP", t=0.5, dx=-2.5),
    Relacion("alb", "pedidos", "/api/pedidos", "HTTP", t=0.5, dx=2.5),
    Relacion("alb", "facturacion", "/api/facturacion", "HTTP", t=0.5, dx=3.5),
    Relacion("rastreo", "cola_gps", "Publica y consume", "SQS/HTTPS", t=0.5, dx=-3.5, doble=True),
    Relacion("rastreo", "bd_rastreo", "Escribe por lotes y consulta", "JDBC/TLS", t=0.5, dx=4.5),
    Relacion("pedidos", "cola_fact", "Publica", "SQS", t=0.5, dy=2.2),
    Relacion("cola_fact", "facturacion", "Consume", "SQS", t=0.5, dy=2.2),
    Relacion("pedidos", "bd_trans", "Lee y escribe", "JDBC/TLS", t=0.5, dx=-3.5),
    Relacion("facturacion", "bd_trans", "Lee y escribe", "JDBC/TLS", t=0.5, dx=3.5),
    Relacion("facturacion", "objetos", "Guarda XML/PDF", "HTTPS", t=0.5, dx=4.5),
    Relacion("facturacion", "sri", "Autoriza comprobantes", "SOAP/HTTPS vía NAT", t=0.5, dy=-3.2, ancho=12),
    Relacion("facturacion", "correo", "Envía comprobantes", "API SES/HTTPS", t=0.45, dx=-1.5, dy=1.2, ancho=12),
    Relacion("bd_trans", "respaldo", "Archiva WAL cada 60 s y respaldos (WAL-G)", "HTTPS", t=0.5, dy=-1.0, curva=0.32, ancho=22),
    Relacion("objetos", "respaldo", "Replica objetos (CRR + RTC)", "HTTPS", t=0.5, dy=2.2, ancho=14),
]

# Posiciones (centro x, centro y, ancho, alto) en unidades del lienzo
POS_CONTEXTO = {
    "cliente": (14, 64, 20, 8), "operador": (42, 64, 20, 8),
    "conductor": (70, 64, 20, 8), "analista": (98, 64, 20, 8),
    "logiandes": (56, 39, 36, 13),
    "erp": (14, 15, 20, 9), "sri": (42, 15, 20, 9),
    "correo": (70, 15, 20, 9), "mapas": (98, 15, 20, 9),
}
POS_CONTENEDORES = {
    "conductor": (34, 82, 17, 6.5), "cliente": (62, 82, 17, 6.5),
    "operador": (86, 82, 17, 6.5), "analista": (110, 82, 17, 6.5),
    "mapas": (133.5, 80, 17, 8),
    "erp": (10, 47, 18, 9),
    "correo": (133.5, 47, 17, 9), "sri": (133.5, 33, 17, 9),
    "app": (34, 61, 20, 9), "portal": (74, 61, 22, 9), "idp": (104, 61, 18, 9),
    "alb": (70, 47, 54, 6.5),
    "rastreo": (34, 33, 21, 10), "pedidos": (61, 33, 18, 10),
    "cola_fact": (83, 33, 15, 10), "facturacion": (105.5, 33, 18, 10),
    "cola_gps": (30, 17, 16, 9.5), "bd_rastreo": (50, 17, 17, 9.5),
    "bd_trans": (78, 17, 18, 9.5), "objetos": (106, 17, 19, 9.5),
    "observabilidad": (36, 6.5, 26, 6.5),
    "respaldo": (133.5, 15, 17, 10),
}


# ----------------------------------------------------------------------------
# Dibujo
# ----------------------------------------------------------------------------
def _ancho_datos(ax, t) -> float:
    r = ax.figure.canvas.get_renderer()
    bb = t.get_window_extent(renderer=r).transformed(ax.transData.inverted())
    return bb.width


def alto_datos(ax, t) -> float:
    r = ax.figure.canvas.get_renderer()
    bb = t.get_window_extent(renderer=r).transformed(ax.transData.inverted())
    return bb.height


def texto_ajustado(ax, x, y, texto, ancho_max, tam, negrita=False):
    """Dibuja texto centrado envolviéndolo (o reduciendo la fuente) hasta que quepa en ancho_max."""
    parrafos = texto if isinstance(texto, list) else [texto]
    peso = "bold" if negrita else "normal"

    def probar(contenido, tam_):
        t = ax.text(x, y, contenido, ha="center", va="top", color="white", fontsize=tam_,
                    fontweight=peso, linespacing=1.12, zorder=4)
        if _ancho_datos(ax, t) <= ancho_max:
            return t
        t.remove()
        return None

    if negrita:  # nombres: una línea, reduciendo la fuente hasta un 20 %
        tam_actual = tam
        while tam_actual >= tam * 0.8:
            t = probar(parrafos[0], tam_actual)
            if t:
                return t
            tam_actual -= 0.2
    for cols in range(70, 7, -1):
        contenido = "\n".join("\n".join(textwrap.wrap(p, cols)) for p in parrafos)
        t = probar(contenido, tam)
        if t:
            return t
    return ax.text(x, y, contenido, ha="center", va="top", color="white", fontsize=tam * 0.8, zorder=4)


def _borde(e: Elemento, ax_marcas: bool):
    if ax_marcas and e.marca == "redundante":
        return VERDE, 2.2, "-"
    if ax_marcas and e.marca == "spof":
        return ROJO, 2.4, (0, (4, 2))
    return "#2b2b2b", 0.8, "-"


def dibujar_elemento(ax, e: Elemento, pos, esc: dict, marcas: bool):
    cx, cy, w, h = pos
    x0, y0 = cx - w / 2, cy - h / 2
    color = COLORES[e.tipo]
    ec, lw, ls = _borde(e, marcas)
    if e.tipo == "bd":
        ry = 1.1
        ax.add_patch(Rectangle((x0, y0), w, h - ry, facecolor=color, edgecolor="none", zorder=3))
        ax.add_patch(Ellipse((cx, y0), w, 2 * ry, facecolor=color, edgecolor=ec, lw=lw, ls=ls, zorder=3))
        ax.add_patch(Rectangle((x0, y0), w, h - ry, facecolor=color, edgecolor="none", zorder=3.1))
        ax.plot([x0, x0], [y0, y0 + h - ry], color=ec, lw=lw, ls=ls, zorder=3.2)
        ax.plot([x0 + w, x0 + w], [y0, y0 + h - ry], color=ec, lw=lw, ls=ls, zorder=3.2)
        ax.add_patch(Ellipse((cx, y0 + h - ry), w, 2 * ry, facecolor="#6FAAE3", edgecolor=ec, lw=lw, ls=ls, zorder=3.3))
    else:
        ax.add_patch(FancyBboxPatch((x0, y0), w, h, boxstyle="round,pad=0,rounding_size=1.0",
                                    facecolor=color, edgecolor=ec, lw=lw, ls=ls, zorder=3))
    if e.tipo == "persona":
        r = esc["cabeza"]
        ax.add_patch(Circle((cx, y0 + h + r * 0.85), r, facecolor=color, edgecolor="#2b2b2b", lw=0.8, zorder=3))

    tipo = TIPOS[e.tipo] + (f": {e.tecnologia}" if e.tecnologia else "")
    top = y0 + h - (2.5 if e.tipo == "bd" else 0.9)
    util = w - 1.4
    t_nombre = texto_ajustado(ax, cx, top, e.nombre, util, esc["nombre"], negrita=True)
    alto_nombre = alto_datos(ax, t_nombre)
    cuerpo = [f"[{tipo}]", e.descripcion]
    texto_ajustado(ax, cx, top - alto_nombre - 0.5, cuerpo, util, esc["texto"])
    if marcas and e.insignia:
        bg = VERDE if e.marca == "redundante" else ROJO
        ax.text(x0 + w - 0.3, y0 + h + 0.15, e.insignia, ha="right", va="bottom", fontsize=esc["insignia"],
                color="white", fontweight="bold", zorder=6,
                bbox=dict(boxstyle="round,pad=0.18", facecolor=bg, edgecolor="none"))


def _borde_punto(pos, hacia):
    cx, cy, w, h = pos
    dx, dy = hacia[0] - cx, hacia[1] - cy
    if dx == 0 and dy == 0:
        return cx, cy
    sx = (w / 2) / abs(dx) if dx else float("inf")
    sy = (h / 2) / abs(dy) if dy else float("inf")
    s = min(sx, sy)
    return cx + dx * s, cy + dy * s


def dibujar_relacion(ax, r: Relacion, pos: dict, esc: dict):
    a, b = pos[r.origen], pos[r.destino]
    p1 = _borde_punto(a, (b[0], b[1]))
    p2 = _borde_punto(b, (a[0], a[1]))
    estilo = "<|-|>" if r.doble else "-|>"
    if r.curva:  # sale por abajo y entra por la izquierda, rodeando los elementos intermedios
        p1 = (a[0] + a[2] * 0.25, a[1] - a[3] / 2)
        p2 = (b[0] - b[2] / 2, b[1] - b[3] * 0.3)
    ax.add_patch(FancyArrowPatch(p1, p2, arrowstyle=estilo, mutation_scale=esc["flecha"], color="#555555",
                                 lw=0.9, ls=(0, (5, 2)), zorder=2, shrinkA=1, shrinkB=1,
                                 connectionstyle=f"arc3,rad={r.curva}"))
    mx = p1[0] + (p2[0] - p1[0]) * r.t + r.dx
    my = p1[1] + (p2[1] - p1[1]) * r.t + r.dy
    if r.curva:  # punto medio de la curva cuadrática
        dxl, dyl = p2[0] - p1[0], p2[1] - p1[1]
        mx = (p1[0] + p2[0]) / 2 + r.curva * dyl / 2 + r.dx
        my = (p1[1] + p2[1]) / 2 - r.curva * dxl / 2 + r.dy
    etiqueta = "\n".join(textwrap.wrap(r.proposito, r.ancho or esc["etq"]))
    if r.protocolo:
        etiqueta += f"\n[{r.protocolo}]"
    ax.text(mx, my, etiqueta, ha="center", va="center", fontsize=esc["rel"], color="#333333", zorder=5,
            linespacing=1.1, bbox=dict(boxstyle="round,pad=0.15", facecolor="white", edgecolor="none", alpha=0.92))


def leyenda(ax, x, y, esc, marcas, vertical):
    items = [("persona", "Persona"), ("sistema", "Sistema propio"), ("externo", "Sistema externo")]
    if marcas:
        items = [("persona", "Persona"), ("contenedor", "Contenedor"), ("bd", "Base de datos / almacén"),
                 ("cola", "Cola de mensajes"), ("externo", "Sistema externo")]
    ax.text(x, y, "Leyenda", fontsize=esc["texto"] + 1, fontweight="bold", va="top", color="#222")
    paso = 3.0 if vertical else 0
    cx, cy = x, y - 3.2
    for tipo, txt in items:
        ax.add_patch(Rectangle((cx, cy - 0.9), 3, 1.8, facecolor=COLORES[tipo], edgecolor="#2b2b2b", lw=0.6))
        ax.text(cx + 3.8, cy, txt, fontsize=esc["texto"], va="center", color="#222")
        if vertical:
            cy -= paso
        else:
            cx += 4.5 + len(txt) * 0.85
    extras = [("linea", "Relación: propósito [protocolo]")]
    if marcas:
        extras = [("verde", "Borde verde: redundante"), ("rojo", "Rojo discontinuo: punto único de falla")] + extras
    for clave, txt in extras:
        if clave == "verde":
            ax.add_patch(Rectangle((cx, cy - 0.9), 3, 1.8, facecolor="white", edgecolor=VERDE, lw=2))
        elif clave == "rojo":
            ax.add_patch(Rectangle((cx, cy - 0.9), 3, 1.8, facecolor="white", edgecolor=ROJO, lw=2, ls=(0, (3, 1.5))))
        else:
            ax.add_patch(FancyArrowPatch((cx, cy), (cx + 3, cy), arrowstyle="-|>", mutation_scale=7,
                                         color="#555", lw=0.9, ls=(0, (4, 2))))
        ax.text(cx + 3.8, cy, txt, fontsize=esc["texto"], va="center", color="#222")
        if vertical:
            cy -= paso
        else:
            cx += 4.5 + len(txt) * 0.85


def diagrama_contexto(salida: Path):
    esc = dict(nombre=9, texto=7.2, rel=6.8, etq=26, cpu=1.95, salto=2.3, cabeza=2.2, flecha=9, insignia=6)
    fig = plt.figure(figsize=(10.5, 7.4))
    ax = fig.add_axes([0, 0, 1, 1])
    ax.set_xlim(0, 112)
    ax.set_ylim(0, 79)
    ax.axis("off")
    ax.text(1, 78, "LogiAndes · Diagrama de contexto (C4 nivel 1)", fontsize=11, fontweight="bold", va="top")
    ax.text(1, 74.6, "Alcance: plataforma LogiAndes, sus usuarios y los sistemas externos de los que depende",
            fontsize=7.5, va="top", color="#444")
    for r in R_CONTEXTO:
        dibujar_relacion(ax, r, POS_CONTEXTO, esc)
    for k, p in POS_CONTEXTO.items():
        dibujar_elemento(ax, E[k], p, esc, marcas=False)
    leyenda(ax, 1, 6.5, esc, marcas=False, vertical=False)
    fig.savefig(salida, dpi=220, bbox_inches="tight", facecolor="white")
    plt.close(fig)


def diagrama_contenedores(salida: Path):
    esc = dict(nombre=7.4, texto=5.9, rel=5.6, etq=24, cpu=2.15, salto=1.8, cabeza=1.6, flecha=7, insignia=5.4)
    fig = plt.figure(figsize=(13.2, 8.6))
    ax = fig.add_axes([0, 0, 1, 1])
    ax.set_xlim(0, 143.5)
    ax.set_ylim(0, 93)
    ax.axis("off")
    ax.text(0.5, 92.5, "LogiAndes · Diagrama de contenedores (C4 nivel 2)", fontsize=11, fontweight="bold", va="top")
    # Límite del sistema
    ax.add_patch(Rectangle((19.5, 2), 100.5, 71.5, facecolor="#F4F8FC", edgecolor="#7a7a7a", lw=1, ls=(0, (6, 3)), zorder=0))
    ax.text(20.5, 72.6, "Plataforma LogiAndes  [Sistema de software · AWS sa-east-1 · zonas a y b]", fontsize=6.8,
            fontweight="bold", va="top", color="#333")
    ax.add_patch(Rectangle((123.8, 8.5), 19.4, 16.5, facecolor="none", edgecolor="#7a7a7a", lw=0.9, ls=(0, (6, 3)), zorder=0))
    ax.text(124.3, 24.6, "Región us-east-1 (solo DR)", fontsize=5.6, va="top", color="#333")
    # Nota de la NAT
    ax.text(66, 6.5, "Puerta NAT única para la salida a Internet (llamada al SRI):\npunto único de falla aceptado por costo (R-13, ADR-0003);\nla cola FIFO y los reintentos absorben el corte.",
            ha="center", va="center", fontsize=5.6, color="#222", zorder=5,
            bbox=dict(boxstyle="round,pad=0.4", facecolor="#FFF4F4", edgecolor=ROJO, lw=1.6, ls=(0, (4, 2))))
    for r in R_CONTENEDORES:
        dibujar_relacion(ax, r, POS_CONTENEDORES, esc)
    for k, p in POS_CONTENEDORES.items():
        dibujar_elemento(ax, E[k], p, esc, marcas=True)
    leyenda(ax, 0.5, 38, esc, marcas=True, vertical=True)
    fig.savefig(salida, dpi=220, bbox_inches="tight", facecolor="white")
    plt.close(fig)


# ----------------------------------------------------------------------------
# Structurizr DSL
# ----------------------------------------------------------------------------
def _q(s: str) -> str:
    return '"' + s.replace('"', "'") + '"'


def generar_dsl(salida: Path):
    contenedores = [e for e in E.values() if e.tipo in ("contenedor", "bd", "cola")]
    lineas = [
        "/*",
        " * LogiAndes - modelo C4 (Structurizr DSL)",
        " * Generado por c4_modelo.py: edite el modelo en ese archivo y vuelva a generarlo.",
        " * Vista previa: docker run -it --rm -p 8080:8080 -v ${PWD}:/usr/local/structurizr structurizr/lite",
        " */",
        'workspace "LogiAndes" "Arquitectura inicial de la plataforma en la nube de LogiAndes" {',
        "",
        "    !identifiers hierarchical",
        "",
        "    model {",
    ]
    for e in E.values():
        if e.tipo == "persona":
            lineas.append(f"        {e.id} = person {_q(e.nombre)} {_q(e.descripcion)}")
    for e in E.values():
        if e.tipo == "externo":
            lineas.append(f"        {e.id} = softwareSystem {_q(e.nombre)} {_q(e.descripcion)} {{")
            lineas.append('            tags "Externo"')
            lineas.append("        }")
    s = E["logiandes"]
    lineas.append(f"        {s.id} = softwareSystem {_q(s.nombre)} {_q(s.descripcion)} {{")
    for c in contenedores:
        tags = []
        if c.tipo == "bd":
            tags.append("Base de datos")
        if c.tipo == "cola":
            tags.append("Cola")
        if c.marca == "redundante":
            tags.append("Redundante")
        if c.marca == "spof":
            tags.append("SPOF")
        lineas.append(f"            {c.id} = container {_q(c.nombre)} {_q(c.descripcion)} {_q(c.tecnologia)} {{")
        if tags:
            lineas.append(f"                tags {' '.join(_q(t) for t in tags)}")
        lineas.append("            }")
    lineas.append("        }")
    lineas.append("")
    lineas.append("        # Relaciones de contenedores (las de contexto se derivan automáticamente)")

    def ref(i):
        return f"logiandes.{i}" if E[i].tipo in ("contenedor", "bd", "cola") else i

    for r in R_CONTENEDORES:
        lineas.append(f"        {ref(r.origen)} -> {ref(r.destino)} {_q(r.proposito)} {_q(r.protocolo)}")
        if r.doble:
            lineas.append(f"        {ref(r.destino)} -> {ref(r.origen)} {_q('Entrega mensajes al consumidor')} {_q(r.protocolo)}")
    lineas += [
        "    }",
        "",
        "    views {",
        '        systemContext logiandes "Contexto" {',
        "            include *",
        "            autoLayout tb",
        '            title "LogiAndes - Diagrama de contexto (C4 nivel 1)"',
        "        }",
        '        container logiandes "Contenedores" {',
        "            include *",
        "            autoLayout tb",
        '            title "LogiAndes - Diagrama de contenedores (C4 nivel 2)"',
        "        }",
        "        styles {",
        '            element "Person" {',
        "                shape Person",
        "                background #08427B",
        "                color #ffffff",
        "            }",
        '            element "Software System" {',
        "                background #1168BD",
        "                color #ffffff",
        "            }",
        '            element "Externo" {',
        "                background #8C8C8C",
        "            }",
        '            element "Container" {',
        "                background #438DD5",
        "                color #ffffff",
        "            }",
        '            element "Base de datos" {',
        "                shape Cylinder",
        "            }",
        '            element "Cola" {',
        "                shape Pipe",
        "            }",
        '            element "Redundante" {',
        "                stroke #2E9E44",
        "                strokeWidth 6",
        "            }",
        '            element "SPOF" {',
        "                stroke #D62728",
        "                strokeWidth 6",
        "                border dashed",
        "            }",
        "        }",
        "    }",
        "}",
        "",
    ]
    salida.write_text("\n".join(lineas), encoding="utf-8")


if __name__ == "__main__":
    generar_dsl(AQUI / "workspace.dsl")
    diagrama_contexto(AQUI / "c4-contexto.png")
    diagrama_contenedores(AQUI / "c4-contenedores.png")
    print("Generados: workspace.dsl, c4-contexto.png, c4-contenedores.png")
