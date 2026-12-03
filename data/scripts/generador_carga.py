#!/usr/bin/env python3
"""Generador de carga para el experimento de conmutación por error (LogiAndes, Tarea 3).

Inserta filas con un identificador secuencial asignado por el cliente en prueba_failover, cada una
en su propia transacción (autocommit), y registra cada confirmación (ACK) que la base devuelve:

  acks.csv        id, t_envio, t_ack (epoch s), latencia_ms   -> una línea por COMMIT confirmado
  ultimo_ack.txt  último identificador confirmado (lo exige la Guía 3)
  en_duda.csv     ids cuya transacción se envió pero la conexión cayó antes del ACK (resultado incierto)
  eventos.csv     t, hilo, evento, detalle  (errores, reconexiones, primera escritura tras la caída)
  resumen.json    totales de la corrida

Varios hilos comparten el contador, así que los ACK no son contiguos: la pérdida (RPO) se mide
comparando la lista exacta de ids confirmados con los que existen en el nuevo primario (medir_rpo.py).

Uso (en un nodo de aplicación, contra el HAProxy local de lectura-escritura):
  python3 generador_carga.py --corrida async-1 --duracion 180 --hilos 4 --salida ~/corridas/async-1
"""
import argparse
import csv
import json
import os
import queue
import threading
import time

import psycopg

DSN = ("host=127.0.0.1 port=5000 dbname=pedidos user=app sslmode=verify-full "
       "sslrootcert=/etc/logiandes/ca.crt connect_timeout=2 tcp_user_timeout=4000 "
       "keepalives=1 keepalives_idle=2 keepalives_interval=1 keepalives_count=2 application_name=generador")


class Contador:
    def __init__(self, inicio: int):
        self._v = inicio
        self._l = threading.Lock()

    def siguiente(self) -> int:
        with self._l:
            self._v += 1
            return self._v


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--dsn", default=DSN)
    ap.add_argument("--corrida", required=True)
    ap.add_argument("--duracion", type=float, default=180)
    ap.add_argument("--hilos", type=int, default=4)
    ap.add_argument("--pausa", type=float, default=0.0, help="pausa entre inserciones por hilo (s)")
    ap.add_argument("--salida", required=True)
    a = ap.parse_args()

    os.makedirs(a.salida, exist_ok=True)
    # El primer id continúa después del máximo existente para que las corridas no choquen
    inicio = 0
    for _ in range(60):
        try:
            with psycopg.connect(a.dsn, autocommit=True) as c:
                inicio = c.execute("SELECT coalesce(max(id), 0) FROM prueba_failover").fetchone()[0]
            break
        except psycopg.Error:
            time.sleep(1)
    inicio = (inicio // 1_000_000 + 1) * 1_000_000
    contador = Contador(inicio)

    cola_acks: "queue.Queue" = queue.Queue()
    cola_eventos: "queue.Queue" = queue.Queue()
    cola_duda: "queue.Queue" = queue.Queue()
    fin = time.time() + a.duracion
    stats = {"acks": 0, "errores": 0, "en_duda": 0, "ultimo_ack": 0}
    lock_stats = threading.Lock()

    def evento(hilo, tipo, detalle=""):
        cola_eventos.put((f"{time.time():.6f}", hilo, tipo, detalle.replace("\n", " ")[:200]))

    def trabajador(n: int):
        conn = None
        caido_desde = None
        while time.time() < fin:
            if conn is None:
                try:
                    conn = psycopg.connect(a.dsn, autocommit=True)
                    if caido_desde is not None:
                        evento(n, "reconectado", f"{time.time() - caido_desde:.3f}s sin conexion")
                except psycopg.Error as e:
                    if caido_desde is None:
                        caido_desde = time.time()
                    evento(n, "error_conexion", str(e))
                    time.sleep(0.2)
                    continue
            i = contador.siguiente()
            t0 = time.time()
            try:
                conn.execute("INSERT INTO prueba_failover (id, corrida) VALUES (%s, %s)", (i, a.corrida))
                t1 = time.time()
                cola_acks.put((i, f"{t0:.6f}", f"{t1:.6f}", f"{(t1 - t0) * 1000:.3f}"))
                with lock_stats:
                    stats["acks"] += 1
                    stats["ultimo_ack"] = max(stats["ultimo_ack"], i)
                if caido_desde is not None:
                    evento(n, "primera_escritura_tras_falla", f"id={i} {t1 - caido_desde:.3f}s desde el primer error")
                    caido_desde = None
            except psycopg.Error as e:
                # La sentencia se envió y no hubo ACK: el resultado es incierto
                cola_duda.put((i, f"{t0:.6f}", type(e).__name__))
                with lock_stats:
                    stats["errores"] += 1
                    stats["en_duda"] += 1
                if caido_desde is None:
                    caido_desde = time.time()
                evento(n, "error_escritura", f"id={i} {type(e).__name__}: {e}")
                try:
                    conn.close()
                except Exception:
                    pass
                conn = None
                time.sleep(0.1)
            if a.pausa:
                time.sleep(a.pausa)
        if conn is not None:
            conn.close()

    def escritor():
        rutas = {k: os.path.join(a.salida, f) for k, f in
                 (("a", "acks.csv"), ("e", "eventos.csv"), ("d", "en_duda.csv"))}
        with open(rutas["a"], "w", newline="") as fa, open(rutas["e"], "w", newline="") as fe, \
                open(rutas["d"], "w", newline="") as fd:
            wa, we, wd = csv.writer(fa), csv.writer(fe), csv.writer(fd)
            wa.writerow(["id", "t_envio", "t_ack", "latencia_ms"])
            we.writerow(["t", "hilo", "evento", "detalle"])
            wd.writerow(["id", "t_envio", "error"])
            ultimo_escrito = -1
            while True:
                vivos = any(t.is_alive() for t in hilos)
                for q, w in ((cola_acks, wa), (cola_eventos, we), (cola_duda, wd)):
                    while True:
                        try:
                            w.writerow(q.get_nowait())
                        except queue.Empty:
                            break
                fa.flush(); fe.flush(); fd.flush()
                if stats["ultimo_ack"] != ultimo_escrito:
                    ultimo_escrito = stats["ultimo_ack"]
                    with open(os.path.join(a.salida, "ultimo_ack.txt"), "w") as f:
                        f.write(f"{ultimo_escrito}\n")
                if not vivos and cola_acks.empty() and cola_eventos.empty() and cola_duda.empty():
                    break
                time.sleep(0.2)

    hilos = [threading.Thread(target=trabajador, args=(n,), daemon=True) for n in range(a.hilos)]
    t_inicio = time.time()
    for t in hilos:
        t.start()
    esc = threading.Thread(target=escritor)
    esc.start()
    for t in hilos:
        t.join()
    esc.join()
    resumen = dict(stats, corrida=a.corrida, hilos=a.hilos, primer_id=inicio + 1,
                   t_inicio=t_inicio, t_fin=time.time())
    with open(os.path.join(a.salida, "resumen.json"), "w") as f:
        json.dump(resumen, f, indent=2)
    print(json.dumps(resumen))


if __name__ == "__main__":
    main()
