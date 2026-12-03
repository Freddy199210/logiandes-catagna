"""Diagrama de la capa de datos desplegada en la Tarea 3 sobre la red de la Tarea 2 (dev, us-east-2).

Uso: python capa_datos.py   -> capa-datos.png
"""
from pathlib import Path

import matplotlib

matplotlib.use("Agg")
import matplotlib.pyplot as plt
from matplotlib.patches import FancyArrowPatch, FancyBboxPatch, Rectangle

AQUI = Path(__file__).resolve().parent
AZUL, VERDE, NARANJA, GRIS, MORADO, ROJO = "#1F3A5F", "#2E9E44", "#B85C00", "#8C8C8C", "#5B2C83", "#C62828"


def caja(ax, x, y, w, h, texto, color, sub="", txt="white", fs=8.2):
    ax.add_patch(FancyBboxPatch((x, y), w, h, boxstyle="round,pad=0,rounding_size=0.8",
                                facecolor=color, edgecolor="#222", lw=0.8, zorder=3))
    ax.text(x + w / 2, y + h / 2 + (1.15 if sub else 0), texto, ha="center", va="center", color=txt,
            fontsize=fs, fontweight="bold", zorder=4)
    if sub:
        ax.text(x + w / 2, y + h / 2 - 1.35, sub, ha="center", va="center", color=txt, fontsize=6.3, zorder=4,
                linespacing=1.1)


def zona(ax, x, y, w, h, titulo, color, borde):
    ax.add_patch(Rectangle((x, y), w, h, facecolor=color, edgecolor=borde, lw=1.0, ls=(0, (5, 2)), zorder=1))
    ax.text(x + 0.7, y + h - 0.7, titulo, fontsize=6.6, va="top", color="#222", fontweight="bold", zorder=2)


def flecha(ax, p1, p2, etiqueta, color="#444", dx=0, dy=0, rad=0.0, estilo="-|>", ls="-"):
    ax.add_patch(FancyArrowPatch(p1, p2, arrowstyle=estilo, mutation_scale=8, color=color, lw=1.0, ls=ls,
                                 connectionstyle=f"arc3,rad={rad}", zorder=5, shrinkA=2, shrinkB=2))
    if etiqueta:
        mx, my = (p1[0] + p2[0]) / 2 + dx, (p1[1] + p2[1]) / 2 + dy
        ax.text(mx, my, etiqueta, fontsize=6.0, ha="center", va="center", color=color, zorder=6,
                bbox=dict(boxstyle="round,pad=0.15", facecolor="white", edgecolor="none", alpha=0.95))


def main():
    fig = plt.figure(figsize=(13.5, 8.2))
    ax = fig.add_axes([0, 0, 1, 1])
    ax.set_xlim(0, 141)
    ax.set_ylim(0, 82)
    ax.axis("off")
    ax.text(1, 81, "LogiAndes · Capa de datos de la Tarea 3 sobre la red de la Tarea 2 (dev, AWS us-east-2)",
            fontsize=11, fontweight="bold", va="top")

    caja(ax, 116, 71, 22, 6, "Administrador", GRIS, "SSH solo desde /32")
    ax.add_patch(Rectangle((1.5, 1.5), 112, 66, facecolor="#F4F8FC", edgecolor="#555", lw=1.2, zorder=0))
    ax.text(2.5, 66.8, "VPC 10.0.0.0/16", fontsize=8, va="top", fontweight="bold")

    xs = [(3.5, "us-east-2a", "a"), (40.5, "us-east-2b", "b"), (77.5, "us-east-2c", "c")]
    for i, (x, nombre, letra) in enumerate(xs):
        ax.add_patch(Rectangle((x, 3), 34, 61, facecolor="none", edgecolor="#7a7a7a", lw=1, ls=(0, (8, 3)), zorder=1))
        ax.text(x + 17, 63.3, f"Zona {nombre}", fontsize=8, ha="center", va="top", fontweight="bold", color="#333")
        if i < 2:
            zona(ax, x + 1, 50, 32, 10.5, f"Pública 10.0.{i}.0/24", "#E3F2E6", VERDE)
            zona(ax, x + 1, 32, 32, 16, f"Aplicación 10.0.1{i}.0/24 (sin Internet)", "#E6EEF8", AZUL)
            caja(ax, x + 4, 35, 26, 8.5, f"nodo-{letra}-1", AZUL,
                 "HAProxy 127.0.0.1:5000 rw / :5001 ro\nclientes psql y generador de carga")
        zona(ax, x + 1, 4, 32, 26, f"Datos 10.0.2{i}.0/24 (ruta local + endpoint S3)", "#FCEFE3", NARANJA)
        caja(ax, x + 3, 15, 28, 9.5, f"pg-{letra} · 10.0.2{i}.10", NARANJA,
             "PostgreSQL 17 + Patroni 4.1 :5432/:8008\netcd 3.4 :2379/2380 · pgBackRest", fs=7.8)
    caja(ax, 43.5, 4.6, 28, 8, "pg-restauracion · 10.0.21.20", "#7a4a00",
         "aislado: sg propio, IAM solo lectura\nprueba PITR (pgbackrest restore)", fs=7.4)
    caja(ax, 4.5, 51.5, 12, 5.5, "Bastión", MORADO, "SSH :22 · NAT temporal", fs=7.4)
    caja(ax, 116, 40, 24, 10, "Amazon S3 (regional)", "#3d6b2e",
         "repositorio pgBackRest\naes-256-cbc + SSE-S3 · solo TLS\nretención 2 completos / 7 dif.", fs=7.4)
    caja(ax, 116, 22, 24, 9, "Parameter Store", "#555", "contraseñas, clave del repo,\nclave TLS por nodo (SecureString)", fs=7.4)
    caja(ax, 5, 4.6, 28, 8, "Patroni: líder en etcd (TTL 30 s)", "#444",
         "réplica en flujo async o quórum ANY 1\npg_rewind al reincorporar", fs=7.2)

    # flujos
    flecha(ax, (120, 71), (10.5, 57.2), "22 TCP (/32)", MORADO, dx=8, dy=5, rad=0.08)
    flecha(ax, (17, 35), (17, 24.7), "5432 TLS+SCRAM\n8008 health", AZUL, dx=7, dy=3)
    flecha(ax, (54, 35), (54, 24.7), "5432 / 8008", AZUL)
    ax.text(57, 30.6, "cada HAProxy revisa y alcanza a los tres miembros (5432 y 8008)", fontsize=6.2, ha="center", color=AZUL)
    flecha(ax, (31.5, 19.5), (43.2, 19.5), "", "#7a4a00", estilo="<|-|>")
    flecha(ax, (68.2, 19.5), (80.2, 19.5), "", "#7a4a00", estilo="<|-|>")
    ax.text(37.3, 21.2, "5432 replic.\n2379-80 etcd\n8008", fontsize=5.6, ha="center", color="#7a4a00")
    ax.text(74.3, 21.2, "5432 replic.\n2379-80 etcd\n8008", fontsize=5.6, ha="center", color="#7a4a00")
    flecha(ax, (110.5, 24), (115.8, 44), "443 vía\nendpoint S3", "#3d6b2e", dx=-1.5, dy=4)
    flecha(ax, (71.5, 7), (115.8, 41), "", "#3d6b2e", rad=0.42, ls="--")
    ax.text(100, 4.2, "443 solo lectura (restauración)", fontsize=6.0, color="#3d6b2e", ha="center")
    flecha(ax, (110.5, 20), (115.8, 25), "", "#555")
    ax.text(113, 15.5, "secretos al\narrancar (IAM)", fontsize=5.6, color="#555", ha="center")

    ax.text(57.5, 0.4, "Todo flujo no dibujado está denegado. La subred de datos no tiene ruta a Internet: la salida "
            "por el bastión solo existió durante la instalación de paquetes.", fontsize=6.6, ha="center", color=ROJO)
    fig.savefig(AQUI / "capa-datos.png", dpi=220, bbox_inches="tight", facecolor="white")
    print("Generado: capa-datos.png")


if __name__ == "__main__":
    main()
