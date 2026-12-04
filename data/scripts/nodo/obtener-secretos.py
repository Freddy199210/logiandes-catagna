#!/usr/bin/env python3
"""Lee los secretos del nodo desde AWS Systems Manager Parameter Store y los escribe en disco
con el dueño y los permisos mínimos. Usa las credenciales temporales del rol de la instancia.

Uso: obtener-secretos.py <prefijo_ssm> <nodo> <miembro|restauracion>
Nunca imprime los valores.
"""
import grp
import os
import pwd
import sys

import boto3

prefijo, nodo, rol = sys.argv[1:4]
ssm = boto3.client("ssm", region_name=os.environ.get("AWS_REGION", "us-east-2"))


def leer(nombre: str) -> str:
    return ssm.get_parameter(Name=f"{prefijo}/{nombre}", WithDecryption=True)["Parameter"]["Value"]


def escribir(ruta: str, contenido: str, modo: int, usuario: str = "root", grupo: str = "postgres") -> None:
    os.makedirs(os.path.dirname(ruta), exist_ok=True)
    tmp = ruta + ".tmp"
    fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, modo)
    with os.fdopen(fd, "w") as f:
        f.write(contenido)
    os.chown(tmp, pwd.getpwnam(usuario).pw_uid, grp.getgrnam(grupo).gr_gid)
    os.chmod(tmp, modo)
    os.replace(tmp, ruta)
    print(f"escrito {ruta} ({oct(modo)} {usuario}:{grupo})")


# CA del laboratorio (todos los nodos): verificación TLS de PostgreSQL y de MinIO
escribir("/etc/logiandes/ca.crt", leer("tls/ca"), 0o644, "root", "root")

# Clave de cifrado del repositorio de pgBackRest (todos los nodos)
escribir("/etc/pgbackrest/conf.d/cifrado.conf",
         "[global]\nrepo1-cipher-pass=" + leer("pgbackrest/cifrado") + "\n", 0o640, "root", "postgres")

if rol == "miembro":
    env = {
        "PATRONI_SUPERUSER_USERNAME": "postgres",
        "PATRONI_SUPERUSER_PASSWORD": leer("pg/superusuario"),
        "PATRONI_REPLICATION_USERNAME": "replicador",
        "PATRONI_REPLICATION_PASSWORD": leer("pg/replicacion"),
        "PATRONI_REWIND_USERNAME": "rewind",
        "PATRONI_REWIND_PASSWORD": leer("pg/rewind"),
        "PATRONI_RESTAPI_USERNAME": "patroni",
        "PATRONI_RESTAPI_PASSWORD": leer("pg/restapi"),
    }
    escribir("/etc/patroni/patroni.env", "".join(f"{k}={v}\n" for k, v in env.items()), 0o600, "postgres", "postgres")
    escribir("/etc/patroni/tls/ca.crt", leer("tls/ca"), 0o644, "root", "root")
    escribir("/etc/patroni/tls/servidor.crt", leer(f"tls/{nodo}/crt"), 0o644, "root", "root")
    escribir("/etc/patroni/tls/servidor.key", leer(f"tls/{nodo}/key"), 0o600, "postgres", "postgres")
    # Contraseña del rol de aplicación: la usa crear-esquema.sh en el primario
    escribir("/etc/logiandes/app.pass", leer("pg/app"), 0o600, "postgres", "postgres")
