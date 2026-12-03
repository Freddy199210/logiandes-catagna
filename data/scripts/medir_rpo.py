#!/usr/bin/env python3
"""Mide la pérdida de escrituras confirmadas (RPO) después de una conmutación por error.

Compara la lista exacta de ids confirmados al cliente (acks.csv del generador) con las filas que
existen en el nuevo primario. También calcula la fórmula de la Guía 3 (ULTIMO_ACK - count(*)),
que solo es exacta con un único hilo, y revisa qué transacciones "en duda" llegaron a confirmarse.

Uso: python3 medir_rpo.py --dir ~/corridas/async-1   -> rpo.json
"""
import argparse
import csv
import json
import os

import psycopg

from generador_carga import DSN


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--dir", required=True)
    ap.add_argument("--dsn", default=DSN)
    a = ap.parse_args()

    with open(os.path.join(a.dir, "acks.csv")) as f:
        acks = [(int(r["id"]), float(r["t_ack"])) for r in csv.DictReader(f)]
    with open(os.path.join(a.dir, "en_duda.csv")) as f:
        duda = [int(r["id"]) for r in csv.DictReader(f)]
    with open(os.path.join(a.dir, "resumen.json")) as f:
        resumen = json.load(f)
    ids = [i for i, _ in acks]
    ultimo_ack = max(ids) if ids else 0
    primer_id = resumen["primer_id"]

    with psycopg.connect(a.dsn, autocommit=True) as c:
        servidor = c.execute("SELECT inet_server_addr()::text, pg_is_in_recovery(), "
                             "(SELECT timeline_id FROM pg_control_checkpoint())").fetchone()
        perdidos = [r[0] for r in c.execute(
            "SELECT a.id FROM unnest(%s::bigint[]) AS a(id) "
            "WHERE NOT EXISTS (SELECT 1 FROM prueba_failover p WHERE p.id = a.id) ORDER BY a.id", (ids,))]
        duda_presentes = c.execute(
            "SELECT count(*) FROM prueba_failover WHERE id = ANY(%s::bigint[])", (duda,)).fetchone()[0]
        formula_guia = c.execute(
            "SELECT %s::bigint - %s::bigint + 1 - count(*) FROM prueba_failover WHERE id BETWEEN %s AND %s",
            (ultimo_ack, primer_id, primer_id, ultimo_ack)).fetchone()[0]

    t_por_id = dict(acks)
    out = {
        "servidor_nuevo_primario": servidor[0],
        "en_recuperacion": servidor[1],
        "timeline": servidor[2],
        "acks": len(ids),
        "ultimo_ack": ultimo_ack,
        "escrituras_confirmadas_perdidas": len(perdidos),
        "ids_perdidos": perdidos[:50],
        "t_ack_perdidos": [t_por_id[i] for i in perdidos[:50]],
        "en_duda": len(duda),
        "en_duda_que_si_se_confirmaron": duda_presentes,
        "formula_guia_ultimo_ack_menos_count": formula_guia,
        "nota_formula": "con varios hilos incluye los ids en duda que no se confirmaron; la medida exacta es escrituras_confirmadas_perdidas",
    }
    with open(os.path.join(a.dir, "rpo.json"), "w") as f:
        json.dump(out, f, indent=2)
    print(json.dumps(out, indent=2))


if __name__ == "__main__":
    main()
