"""Analiza las corridas de conmutación por error (data/evidencias/failover-*) y genera:
  data/evidencias/resumen-failover.json y .md   (RTO, RPO, latencias, reincorporación)
  docs/diagramas/failover-<corrida>.png         (escrituras por segundo y eventos)
  docs/diagramas/latencia-async-sync.png        (distribución de la latencia de COMMIT por modo)

Definiciones (método reproducible):
  t_caida        instante del apagado/SIGKILL del primario (reloj del nodo, sincronizado por chrony).
  RTO medido     primera escritura confirmada tras la caída - t_caida (visto por el cliente).
  Ventana        hueco más largo entre ACK consecutivos alrededor de la caída.
  Detección      primera muestra del monitor con otro líder en estado running - t_caida.
  RPO medido     escrituras confirmadas al cliente que no existen en el nuevo primario (medir_rpo.py),
                 expresado también en segundos: t_caida - t_ack de la más antigua perdida.
  Latencia       COMMIT de un INSERT de una fila en autocommit, medida en el cliente, en régimen
                 estable antes de la caída (se descartan los 5 s iniciales).
Uso: python data/scripts/analizar.py
"""
import csv
import gzip
import json
import re
from pathlib import Path

import matplotlib

matplotlib.use("Agg")
import matplotlib.pyplot as plt
import numpy as np

RAIZ = Path(__file__).resolve().parents[2]
EV = RAIZ / "data" / "evidencias"
DIAG = RAIZ / "docs" / "diagramas"
COLOR = {"async": "#257de0", "sync": "#f47230"}  # paleta categórica validada (slots 1 y 2)
TEXTO, TEXTO2, REJILLA = "#191919", "#666666", "#e6e6e6"
plt.rcParams.update({"font.family": "DejaVu Sans", "font.size": 9, "axes.edgecolor": TEXTO2,
                     "axes.labelcolor": TEXTO, "xtick.color": TEXTO2, "ytick.color": TEXTO2})


def cargar(d: Path) -> dict:
    meta = json.loads((d / "meta.json").read_text(encoding="utf-8-sig"))
    rpo = json.loads((d / "rpo.json").read_text())
    res = json.loads((d / "resumen.json").read_text())
    ruta = d / "acks.csv"
    abrir = (lambda: open(ruta)) if ruta.exists() else (lambda: gzip.open(d / "acks.csv.gz", "rt"))
    with abrir() as f:
        acks = np.array([(float(r["t_ack"]), float(r["latencia_ms"])) for r in csv.DictReader(f)])
    acks = acks[np.argsort(acks[:, 0])]
    # monitor: bloques "== <epoch>" seguidos del JSON de patronictl list
    prom = None
    mon = next(d.glob("monitor-*.log"), None)
    if mon:
        bloques = re.split(r"^== ([\d.]+)\s*$", mon.read_text(errors="ignore"), flags=re.M)
        for i in range(1, len(bloques) - 1, 2):
            t = float(bloques[i])
            try:
                lista = json.loads(bloques[i + 1].strip() or "[]")
            except json.JSONDecodeError:
                continue
            lid = [m for m in lista if m.get("Role") == "Leader" and m.get("State") == "running"]
            if t > meta["t_caida"] and lid and lid[0]["Member"] != meta["lider_inicial"]:
                prom = t
                break
    return {"dir": d, "meta": meta, "rpo": rpo, "res": res, "acks": acks, "t_promocion": prom}


def metricas(c: dict) -> dict:
    m, a = c["meta"], c["acks"]
    t0 = m["t_caida"]
    t = a[:, 0]
    # Hueco más largo entre ACK consecutivos que empieza alrededor de la caída: su inicio es la
    # última escritura confirmada por el primario caído y su fin la primera del nuevo primario
    # (los ACK de los milisegundos siguientes a t_caida son transacciones ya en vuelo).
    huecos = np.diff(t)
    cerca = (t[:-1] >= t0 - 2) & (t[:-1] <= t0 + 5)
    k = int(np.argmax(np.where(cerca, huecos, -1)))
    t_ultimo, t_primero = t[k], t[k + 1]
    estable = a[(t > c["res"]["t_inicio"] + 5) & (t < t0 - 1)]
    lat = estable[:, 1]
    rec = a[t > (t_primero or t0) + 10]
    perdidos_t = c["rpo"].get("t_ack_perdidos") or []
    txt_log = (c["dir"] / "patroni-antiguo-primario.log")
    log = txt_log.read_text(encoding="utf-8-sig", errors="ignore") if txt_log.exists() else ""
    return {
        "corrida": m["corrida"], "modo": m["modo"], "metodo": m["metodo"],
        "lider_inicial": m["lider_inicial"], "nuevo_lider": m["nuevo_lider"],
        "rto_s": round(t_primero - t0, 2) if t_primero else None,
        "ventana_sin_escrituras_s": round(t_primero - t_ultimo, 2) if t_primero and t_ultimo else None,
        "deteccion_promocion_s": round(c["t_promocion"] - t0, 2) if c["t_promocion"] else None,
        "acks": int(c["rpo"]["acks"]),
        "escrituras_perdidas": int(c["rpo"]["escrituras_confirmadas_perdidas"]),
        "rpo_s": round(t0 - min(perdidos_t), 3) if perdidos_t else 0.0,
        "en_duda": int(c["rpo"]["en_duda"]),
        "en_duda_confirmadas": int(c["rpo"]["en_duda_que_si_se_confirmaron"]),
        "formula_guia": int(c["rpo"]["formula_guia_ultimo_ack_menos_count"]),
        "tps_estable": round(len(estable) / max(1e-9, (estable[-1, 0] - estable[0, 0])), 1) if len(estable) > 1 else None,
        "lat_p50_ms": round(float(np.percentile(lat, 50)), 2),
        "lat_p95_ms": round(float(np.percentile(lat, 95)), 2),
        "lat_p99_ms": round(float(np.percentile(lat, 99)), 2),
        "lat_p95_tras_recuperacion_ms": round(float(np.percentile(rec[:, 1], 95)), 2) if len(rec) else None,
        "reincorporacion_s": round(m["t_reincorporado"] - m["t_reinicio_antiguo"], 0),
        "estado_reincorporado": m["estado_reincorporado"],
        "pg_rewind": bool(re.search(r"rewind", log, re.I)) and not re.search(r"(?i)no rewind|not need", log),
        "lineas_rewind": [l.strip()[:160] for l in log.splitlines() if re.search(r"rewind", l, re.I)][:4],
    }


def grafica_corrida(c: dict, mt: dict):
    m, a = c["meta"], c["acks"]
    t0 = m["t_caida"]
    rel = a[:, 0] - t0
    ini, fin = max(rel.min(), -30), min(rel.max(), 75)
    bins = np.arange(np.floor(ini), np.ceil(fin) + 1, 1.0)
    h, _ = np.histogram(rel, bins=bins)
    if h.size == 0 or h.max() == 0:
        print(f"{m['corrida']}: sin ACK alrededor de la caída; no se grafica")
        return
    fig, ax = plt.subplots(figsize=(7.2, 2.7), dpi=200)
    ax.bar(bins[:-1] + 0.5, h, width=0.8, color=COLOR[m["modo"]], linewidth=0)
    ax.grid(axis="y", color=REJILLA, lw=0.6)
    ax.set_axisbelow(True)
    for s in ("top", "right"):
        ax.spines[s].set_visible(False)
    ymax = h.max() * 1.55
    ax.set_ylim(0, ymax)
    # etiquetas en la franja superior, sobre fondo blanco, sin tapar las barras
    eventos = [(0, "caída del primario", "left")]
    if c["t_promocion"]:
        eventos.append((c["t_promocion"] - t0, "nuevo líder", "right"))
    if mt["rto_s"] is not None:
        eventos.append((mt["rto_s"], f"1.ª escritura (RTO {mt['rto_s']:.1f} s)", "left"))
    caja = dict(boxstyle="round,pad=0.15", facecolor="white", edgecolor="none")
    for i, (x, et, lado) in enumerate(eventos):
        ax.axvline(x, color=TEXTO, lw=1, ls=(0, (3, 2)))
        dx = 0.6 if lado == "left" else -0.6
        ax.text(x + dx, ymax * (0.97 - 0.1 * (i % 2)), et, fontsize=7.2, color=TEXTO, va="top", ha=lado, bbox=caja)
    ax.set_xlabel("segundos desde la caída del primario")
    ax.set_ylabel("COMMIT confirmados / s")
    modo = "asíncrono" if m["modo"] == "async" else "síncrono (quórum ANY 1)"
    ax.set_title(f"Corrida {m['corrida']} · modo {modo} · {mt['escrituras_perdidas']} escrituras confirmadas perdidas",
                 fontsize=9, loc="left", color=TEXTO)
    fig.tight_layout()
    fig.savefig(DIAG / f"failover-{m['corrida']}.png", facecolor="white")
    plt.close(fig)


def grafica_latencias(corridas: list):
    fig, ax = plt.subplots(figsize=(7.2, 2.8), dpi=200)
    vistos = set()
    for c in corridas:
        m = c["meta"]
        t = c["acks"][:, 0]
        lat = np.sort(c["acks"][(t > c["res"]["t_inicio"] + 5) & (t < m["t_caida"] - 1), 1])
        y = np.arange(1, len(lat) + 1) / len(lat)
        etiqueta = None if m["modo"] in vistos else ("asíncrono" if m["modo"] == "async" else "síncrono ANY 1")
        vistos.add(m["modo"])
        ax.plot(lat, y, color=COLOR[m["modo"]], lw=2, label=etiqueta, alpha=0.9)
        p95 = np.percentile(lat, 95)
        ax.plot([p95], [0.95], "o", ms=5, color=COLOR[m["modo"]], mec="white", mew=1.5)
    ax.axhline(0.95, color=TEXTO2, lw=0.8, ls=(0, (3, 2)))
    ax.text(ax.get_xlim()[0], 0.965, " p95", fontsize=7.5, color=TEXTO2)
    ax.set_xscale("log")
    marcas = [1, 2, 3, 5, 10, 20, 50, 100, 200]
    ax.set_xticks(marcas)
    ax.set_xticklabels([str(m) for m in marcas])
    ax.minorticks_off()
    ax.set_xlabel("latencia del COMMIT en el cliente (ms, escala log)")
    ax.set_ylabel("fracción acumulada")
    ax.grid(color=REJILLA, lw=0.6)
    for s in ("top", "right"):
        ax.spines[s].set_visible(False)
    ax.legend(frameon=False, loc="lower right")
    ax.set_title("Latencia de escritura en régimen estable, por modo de replicación", fontsize=9, loc="left")
    fig.tight_layout()
    fig.savefig(DIAG / "latencia-async-sync.png", facecolor="white")
    plt.close(fig)


def main():
    corridas = [cargar(d) for d in sorted(EV.glob("failover-*")) if (d / "rpo.json").exists() and (d / "meta.json").exists()]
    filas = []
    for c in corridas:
        mt = metricas(c)
        filas.append(mt)
        grafica_corrida(c, mt)
    if corridas:
        grafica_latencias(corridas)
    (EV / "resumen-failover.json").write_text(json.dumps(filas, indent=2, ensure_ascii=False), encoding="utf-8")
    cab = ["corrida", "modo", "rto_s", "ventana_sin_escrituras_s", "deteccion_promocion_s", "acks",
           "escrituras_perdidas", "rpo_s", "en_duda", "lat_p50_ms", "lat_p95_ms", "lat_p99_ms", "tps_estable",
           "reincorporacion_s", "pg_rewind"]
    md = ["| " + " | ".join(cab) + " |", "|" + "---|" * len(cab)]
    md += ["| " + " | ".join(str(f[k]) for k in cab) + " |" for f in filas]
    (EV / "resumen-failover.md").write_text("\n".join(md) + "\n", encoding="utf-8")
    print("\n".join(md))


if __name__ == "__main__":
    main()
