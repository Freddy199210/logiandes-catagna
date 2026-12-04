"""Diagrama del almacenamiento de objetos y la gestión de claves (Tarea 4) en la red del proyecto.

Uso: python almacenamiento.py   -> almacenamiento.png
"""
from pathlib import Path

import matplotlib

matplotlib.use("Agg")
import matplotlib.pyplot as plt
from matplotlib.patches import FancyArrowPatch, FancyBboxPatch, Rectangle

AQUI = Path(__file__).resolve().parent
AZUL, VERDE, NARANJA, GRIS, MORADO, ROJO = "#1F3A5F", "#2E9E44", "#B85C00", "#8C8C8C", "#5B2C83", "#C62828"
MINIO, KMS = "#9C2F4C", "#3B4A8C"


def caja(ax, x, y, w, h, texto, color, sub="", txt="white", fs=8.0):
    ax.add_patch(FancyBboxPatch((x, y), w, h, boxstyle="round,pad=0,rounding_size=0.8",
                                facecolor=color, edgecolor="#222", lw=0.8, zorder=3))
    ax.text(x + w / 2, y + h / 2 + (1.2 if sub else 0), texto, ha="center", va="center", color=txt,
            fontsize=fs, fontweight="bold", zorder=4)
    if sub:
        ax.text(x + w / 2, y + h / 2 - 1.35, sub, ha="center", va="center", color=txt, fontsize=6.1, zorder=4,
                linespacing=1.1)


def zona(ax, x, y, w, h, titulo, color, borde):
    ax.add_patch(Rectangle((x, y), w, h, facecolor=color, edgecolor=borde, lw=1.0, ls=(0, (5, 2)), zorder=1))
    ax.text(x + 0.7, y + h - 0.7, titulo, fontsize=6.5, va="top", color="#222", fontweight="bold", zorder=2)


def flecha(ax, p1, p2, etiqueta, color="#444", dx=0, dy=0, rad=0.0, estilo="-|>"):
    ax.add_patch(FancyArrowPatch(p1, p2, arrowstyle=estilo, mutation_scale=8, color=color, lw=1.0,
                                 connectionstyle=f"arc3,rad={rad}", zorder=5, shrinkA=2, shrinkB=2))
    if etiqueta:
        mx, my = (p1[0] + p2[0]) / 2 + dx, (p1[1] + p2[1]) / 2 + dy
        ax.text(mx, my, etiqueta, fontsize=5.9, ha="center", va="center", color=color, zorder=6,
                bbox=dict(boxstyle="round,pad=0.15", facecolor="white", edgecolor="none", alpha=0.95))


def main():
    fig = plt.figure(figsize=(13.5, 8.0))
    ax = fig.add_axes([0, 0, 1, 1])
    ax.set_xlim(0, 141)
    ax.set_ylim(0, 80)
    ax.axis("off")
    ax.text(1, 79, "LogiAndes · Almacenamiento de objetos y gestión de claves (Tarea 4) en la red del proyecto "
            "(dev, AWS us-east-2)", fontsize=11, fontweight="bold", va="top")

    ax.add_patch(Rectangle((1.5, 1.5), 98, 72, facecolor="#F4F8FC", edgecolor="#555", lw=1.2, zorder=0))
    ax.text(2.5, 72.8, "VPC 10.0.0.0/16 (red de la Tarea 2)", fontsize=8, va="top", fontweight="bold")
    for i, (x, nombre) in enumerate([(3.5, "us-east-2a"), (51.5, "us-east-2b")]):
        ax.add_patch(Rectangle((x, 3), 46, 67, facecolor="none", edgecolor="#7a7a7a", lw=1, ls=(0, (8, 3)), zorder=1))
        ax.text(x + 23, 69.3, f"Zona {nombre}", fontsize=8, ha="center", va="top", fontweight="bold", color="#333")
        zona(ax, x + 1, 56, 44, 10.5, f"Pública 10.0.{i}.0/24", "#E3F2E6", VERDE)
        zona(ax, x + 1, 40, 44, 14, f"Aplicación 10.0.1{i}.0/24 (sin Internet)", "#E6EEF8", AZUL)
        zona(ax, x + 1, 4, 44, 34, f"Datos 10.0.2{i}.0/24 (sin Internet; endpoint S3)", "#FCEFE3", NARANJA)
        caja(ax, x + 6, 42, 34, 8.5, f"nodo-{'ab'[i]}-1", AZUL,
             "HAProxy 127.0.0.1:9000 -> MinIO (TLS extremo a extremo)\nmc: svc-pedidos · svc-evidencias · svc-auditoria")
    caja(ax, 5, 58, 13, 6, "Bastión", MORADO, "SSH · NAT temporal", fs=7.2)

    caja(ax, 6, 24, 38, 11, "minio1 · 10.0.20.30", MINIO,
         "MinIO 2025-09-07 · :9000 TLS\n/data1 + /data2 (EBS cifrado 10 GiB c/u)", fs=7.8)
    caja(ax, 54, 24, 38, 11, "minio2 · 10.0.21.30", MINIO,
         "MinIO 2025-09-07 · :9000 TLS\n/data1 + /data2 (EBS cifrado 10 GiB c/u)", fs=7.8)
    ax.text(33, 18.5, "1 conjunto de borrado de 4 unidades · EC:2\n1 unidad fuera: lee y escribe\n1 nodo fuera: solo lee",
            fontsize=6.2, ha="center", color=MINIO, fontweight="bold")
    caja(ax, 66, 12, 28, 10, "kms · 10.0.21.40", KMS, "KES :7373 (mTLS por identidad)\n"
         "Vault 127.0.0.1:8200 (TLS, raft,\nShamir 2 de 3)", fs=7.6)
    caja(ax, 6, 6, 18, 8.5, "pg-a (Patroni)", "#B85C00", "pgBackRest repo1 (S3)\n+ repo2 (MinIO)", fs=7.2)
    caja(ax, 53, 5, 12, 8, "pg-restauracion", "#7a4a00", "repo2\nsolo lectura", fs=6.6)

    flecha(ax, (23, 42), (23, 35.2), "9000 TLS", AZUL)
    flecha(ax, (71, 42), (71, 35.2), "9000 TLS", AZUL)
    flecha(ax, (44.2, 29.5), (53.8, 29.5), "", MINIO, estilo="<|-|>")
    flecha(ax, (80, 24), (80, 22.2), "", KMS)
    ax.text(82, 23.1, "7373 mTLS", fontsize=5.9, color=KMS)
    flecha(ax, (40, 24), (66, 19), "7373 mTLS", KMS, dx=-4, dy=2.2, rad=0.08)
    flecha(ax, (15, 14.6), (15, 23.8), "9000 TLS (repo2)", "#B85C00", dx=7)
    flecha(ax, (59, 13.1), (59, 23.8), "9000", "#7a4a00", dx=-3)

    # jerarquía de claves
    ax.add_patch(FancyBboxPatch((102, 22), 37, 51, boxstyle="round,pad=0,rounding_size=1", facecolor="#F7F4FB",
                                edgecolor=KMS, lw=1.1, zorder=1))
    ax.text(120.5, 72, "Jerarquía de claves", ha="center", va="top", fontsize=9, fontweight="bold", color=KMS)
    niveles = [
        ("Fragmentos de desellado", "Shamir 3 · umbral 2 · custodios distintos", "#2B2B2B"),
        ("Clave raíz y keyring de Vault", "cifrado de barrera del almacenamiento raft", "#3B3B6B"),
        ("transit/kes-raiz", "AES-256-GCM · no exportable · rotable", KMS),
        ("Claves KMS por dominio (KES)", "clave-documentos(-2) · clave-evidencias\nclave-respaldos · clave-minio", "#5A5FA8"),
        ("Clave de datos por objeto", "generada por KES, sellada en metadatos", "#7C80C4"),
        ("Objeto cifrado (SSE-KMS)", "+ cifrado de pgBackRest en pg-backups", MINIO),
    ]
    y = 63
    for i, (t, s, c) in enumerate(niveles):
        caja(ax, 104, y, 33, 6.4, t, c, s, fs=7.0)
        if i < len(niveles) - 1:
            flecha(ax, (120.5, y), (120.5, y - 1.6), "", "#555")
        y -= 8.0
    caja(ax, 104, 6, 33, 10, "Parameter Store (SecureString)", "#555",
         "contraseñas, claves TLS, cuentas de servicio,\nclave del repo2 · lectura por rol de IAM")
    ax.text(70, 0.5, "Todo flujo no dibujado está denegado (sg-almacen, sg-kms). Vault no es alcanzable desde la red; "
            "KES solo acepta la identidad mTLS de MinIO.", fontsize=6.6, ha="center", color=ROJO)
    fig.savefig(AQUI / "almacenamiento.png", dpi=220, bbox_inches="tight", facecolor="white")
    print("Generado: almacenamiento.png")


if __name__ == "__main__":
    main()
