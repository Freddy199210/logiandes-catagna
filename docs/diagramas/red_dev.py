"""Diagrama de la red desplegada en la Tarea 2 (entorno dev, us-east-2).

Uso: python red_dev.py   -> red-dev.png
"""
from pathlib import Path

import matplotlib

matplotlib.use("Agg")
import matplotlib.pyplot as plt
from matplotlib.patches import FancyArrowPatch, FancyBboxPatch, Rectangle

AQUI = Path(__file__).resolve().parent
AZUL, VERDE, NARANJA, GRIS, ROJO = "#1F3A5F", "#2E9E44", "#E07B00", "#8C8C8C", "#C62828"


def caja(ax, x, y, w, h, texto, color, sub="", txt="white", fs=8.5):
    ax.add_patch(FancyBboxPatch((x, y), w, h, boxstyle="round,pad=0,rounding_size=0.8",
                                facecolor=color, edgecolor="#222", lw=0.8, zorder=3))
    ax.text(x + w / 2, y + h / 2 + (1.1 if sub else 0), texto, ha="center", va="center", color=txt,
            fontsize=fs, fontweight="bold", zorder=4)
    if sub:
        ax.text(x + w / 2, y + h / 2 - 1.5, sub, ha="center", va="center", color=txt, fontsize=6.6, zorder=4,
                linespacing=1.1)


def zona(ax, x, y, w, h, titulo, color, borde):
    ax.add_patch(Rectangle((x, y), w, h, facecolor=color, edgecolor=borde, lw=1.1, ls=(0, (5, 2)), zorder=1))
    ax.text(x + 0.8, y + h - 0.8, titulo, fontsize=7, va="top", color="#222", fontweight="bold", zorder=2)


def flecha(ax, p1, p2, etiqueta, color="#444", dx=0, dy=0, rad=0.0):
    ax.add_patch(FancyArrowPatch(p1, p2, arrowstyle="-|>", mutation_scale=9, color=color, lw=1.1,
                                 connectionstyle=f"arc3,rad={rad}", zorder=5, shrinkA=2, shrinkB=2))
    mx, my = (p1[0] + p2[0]) / 2 + dx, (p1[1] + p2[1]) / 2 + dy
    ax.text(mx, my, etiqueta, fontsize=6.4, ha="center", va="center", color=color, zorder=6,
            bbox=dict(boxstyle="round,pad=0.15", facecolor="white", edgecolor="none", alpha=0.95))


def main():
    fig = plt.figure(figsize=(11, 7.6))
    ax = fig.add_axes([0, 0, 1, 1])
    ax.set_xlim(0, 110)
    ax.set_ylim(0, 76)
    ax.axis("off")
    ax.text(1, 75, "LogiAndes · Red desplegada en la Tarea 2 (entorno dev, AWS us-east-2)", fontsize=11,
            fontweight="bold", va="top")

    # Externos
    caja(ax, 4, 63, 18, 6.5, "Usuarios", GRIS, "Internet 0.0.0.0/0")
    caja(ax, 84, 63, 22, 6.5, "Administrador", GRIS, "IP pública /32")

    # VPC
    ax.add_patch(Rectangle((2, 2), 106, 57, facecolor="#F4F8FC", edgecolor="#555", lw=1.2, zorder=0))
    ax.text(3, 58.2, "VPC 10.0.0.0/16  ·  Internet Gateway", fontsize=8, va="top", fontweight="bold", color="#222")

    # Zonas
    for i, (x, nombre) in enumerate([(5, "Zona us-east-2a"), (57, "Zona us-east-2b")]):
        ax.add_patch(Rectangle((x, 4), 48, 51, facecolor="none", edgecolor="#7a7a7a", lw=1, ls=(0, (8, 3)), zorder=1))
        ax.text(x + 24, 54.2, nombre, fontsize=8, ha="center", va="top", color="#333", fontweight="bold")
        letra = "ab"[i]
        zona(ax, x + 1.5, 38, 45, 13.5, f"Subred pública 10.0.{i}.0/24", "#E3F2E6", VERDE)
        zona(ax, x + 1.5, 21, 45, 14.5, f"Subred privada de aplicación 10.0.1{i}.0/24 (sin ruta a Internet)", "#E6EEF8", AZUL)
        zona(ax, x + 1.5, 5.5, 45, 13, f"Subred de datos 10.0.2{i}.0/24 (solo ruta local)", "#FCEFE3", NARANJA)
        caja(ax, x + 13, 24, 22, 7.5, f"nodo-{letra}-1", AZUL, "EC2 t3.micro · Ubuntu 24.04\nservicio :8080 /healthz")
        ax.text(x + 24, 12, "Reservada para PostgreSQL (Tarea 3)", fontsize=7, ha="center", color="#7a4a00",
                style="italic")

    # Balanceador abarca ambas subredes públicas
    caja(ax, 22, 42, 66, 6.5, "Application Load Balancer (2 zonas)",
         VERDE, "Escucha :80 · health check GET /healthz cada 10 s · 2 fallos = retiro (≈ 20 s)")
    # Bastión en zona a
    caja(ax, 7, 40.5, 12.5, 5.5, "Bastión", "#5B2C83", "IP pública · SSH :22")

    # Flujos
    flecha(ax, (13, 63), (40, 48.6), "80/443 TCP", VERDE, dx=6, dy=-4)
    flecha(ax, (95, 63), (13.5, 46.2), "22 TCP (solo /32)", "#5B2C83", dx=12, dy=6, rad=0.12)
    flecha(ax, (40, 42), (29, 31.6), "8080 TCP\n(tráfico + health checks)", AZUL, dx=-4, dy=1)
    flecha(ax, (70, 42), (81, 31.6), "8080 TCP", AZUL, dx=4, dy=1)
    flecha(ax, (13, 40.5), (19.5, 31.6), "22 TCP\n(ProxyJump)", "#5B2C83", dx=-5.5, dy=0)
    flecha(ax, (17, 40.8), (71, 30), "22 TCP (ProxyJump)", "#5B2C83", dx=8, dy=3.5, rad=-0.08)
    flecha(ax, (29, 24), (29, 18.6), "5432 TCP", NARANJA, dx=5, dy=0)
    flecha(ax, (81, 24), (81, 18.6), "5432 TCP", NARANJA, dx=5, dy=0)

    # Leyenda
    ax.text(57, 2.6, "Todo flujo no dibujado está denegado (grupos de seguridad sin reglas por defecto). "
            "Sin puerta NAT en dev.", fontsize=6.8, ha="center", color=ROJO)
    fig.savefig(AQUI / "red-dev.png", dpi=220, bbox_inches="tight", facecolor="white")
    print("Generado: red-dev.png")


if __name__ == "__main__":
    main()
