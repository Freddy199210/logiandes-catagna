"""Analiza una carpeta de evidencias de prueba-falla.ps1 y escribe resumen.md.

Uso: python analizar-falla.py <carpeta-evidencias> [--nodo nodo-b-1]

Métricas:
  - solicitudes totales y fallidas (código distinto de 200 o sin respuesta);
  - última respuesta del nodo afectado tras la falla y primera respuesta tras la recuperación;
  - cambios de estado del destino en el balanceador (healthy, unhealthy, draining, unused...).
"""
import argparse
import re
import sys
from datetime import datetime, timedelta
from pathlib import Path


def hora(s):
    return datetime.strptime(s, "%H:%M:%S")


def leer(p):
    return Path(p).read_text(encoding="utf-8-sig", errors="replace").splitlines()


def main():
    sys.stdout.reconfigure(encoding="utf-8")
    ap = argparse.ArgumentParser()
    ap.add_argument("carpeta")
    ap.add_argument("--nodo", default="nodo-b-1")
    a = ap.parse_args()
    d = Path(a.carpeta)

    eventos = []
    for l in leer(d / "eventos.log"):
        m = re.match(r"(\d\d:\d\d:\d\d) (.*)", l)
        if m:
            eventos.append((hora(m.group(1)), m.group(2)))
    t_falla = next(t for t, e in eventos if e.startswith("FALLA"))
    t_recup = next(t for t, e in eventos if e.startswith("RECUPERACI"))
    t_fin_recup = next((t for t, e in eventos if e.startswith("Fin de tofu apply")), t_recup)
    id_nodo_ini = re.search(r"id=(i-[0-9a-f]+)", eventos[0][1]).group(1)

    # Monitor: hora código tiempo nodo
    filas = []
    for l in leer(d / "monitor.log")[1:]:
        p = l.split()
        if len(p) >= 4 and re.match(r"\d\d:\d\d:\d\d", p[0]):
            filas.append((hora(p[0]), p[1], p[2], p[3]))
    total = len(filas)
    fallidas = [f for f in filas if f[1] != "200" or f[3] == "sin-respuesta"]
    durante = [f for f in filas if f[0] >= t_falla]
    ult_nodo = max((f[0] for f in filas if f[3] == a.nodo and t_falla <= f[0] < t_recup), default=None)
    prim_vuelta = min((f[0] for f in filas if f[3] == a.nodo and f[0] >= t_recup), default=None)
    tiempos = [float(f[2].rstrip("s")) for f in filas if f[1] == "200"]

    # Salud de destinos: hora id estado [motivo]
    salud = []
    for l in leer(d / "salud-destinos.log"):
        p = l.split()
        if len(p) >= 3 and p[1].startswith("i-"):
            salud.append((hora(p[0]), p[1], p[2], " ".join(p[3:])))
    cambios, previo = [], {}
    for t, i, est, motivo in salud:
        if previo.get(i) != est:
            cambios.append((t, i, est, motivo))
            previo[i] = est
    t_retiro = next((t for t, i, est, _ in cambios if i == id_nodo_ini and t >= t_falla and est != "healthy"), None)
    nuevos = [c for c in cambios if c[1] != id_nodo_ini and c[0] >= t_recup]
    t_sano = next((t for t, i, est, _ in nuevos if est == "healthy"), None)

    def seg(a_, b_):
        return "n/d" if a_ is None or b_ is None else f"{int((b_ - a_).total_seconds())} s"

    out = [
        f"# Resumen de la prueba de falla ({d.name})",
        "",
        f"- Solicitudes registradas: {total} (una por segundo); durante y después de la falla: {len(durante)}",
        f"- Solicitudes fallidas: **{len(fallidas)}** ({100 * len(fallidas) / max(total, 1):.2f} %)",
        f"- Inicio de la falla: {t_falla:%H:%M:%S}; inicio de la recuperación: {t_recup:%H:%M:%S}; fin del comando de recuperación: {t_fin_recup:%H:%M:%S}",
        f"- Última respuesta de {a.nodo} tras la falla: {ult_nodo:%H:%M:%S} ({seg(t_falla, ult_nodo)} después)" if ult_nodo else f"- {a.nodo} no respondió después del inicio de la falla",
        f"- Primer cambio de estado del destino original en el balanceador: {t_retiro:%H:%M:%S} ({seg(t_falla, t_retiro)} después)" if t_retiro else "- Sin cambio de estado registrado",
        f"- Nuevo destino sano: {t_sano:%H:%M:%S} ({seg(t_recup, t_sano)} desde el inicio de la recuperación; {seg(t_fin_recup, t_sano)} desde el fin del comando)" if t_sano else "- Nuevo destino sano: n/d",
        f"- Primera respuesta de {a.nodo} tras la recuperación: {prim_vuelta:%H:%M:%S} ({seg(t_recup, prim_vuelta)} desde el inicio de la recuperación)" if prim_vuelta else f"- {a.nodo} no volvió a responder en la ventana observada",
        f"- Tiempo de respuesta (solicitudes exitosas): mediana {sorted(tiempos)[len(tiempos) // 2]:.3f} s; máximo {max(tiempos):.3f} s" if tiempos else "",
        "",
        "## Solicitudes fallidas",
        "",
    ]
    out += [f"    {f[0]:%H:%M:%S} {f[1]} {f[2]} {f[3]}" for f in fallidas] or ["    (ninguna)"]
    out += ["", "## Cambios de estado de los destinos", ""]
    out += [f"    {t:%H:%M:%S} {i} {est} {m}" for t, i, est, m in cambios]
    (d / "resumen.md").write_text("\n".join(out) + "\n", encoding="utf-8")
    print("\n".join(out))


if __name__ == "__main__":
    main()
