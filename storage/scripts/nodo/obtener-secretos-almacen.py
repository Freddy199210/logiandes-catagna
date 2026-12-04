#!/usr/bin/env python3
"""Lee de Parameter Store los secretos y certificados de un nodo de almacenamiento y los escribe con
dueño y permisos mínimos. Usa las credenciales temporales del rol de la instancia. Nunca los imprime.

Uso: obtener-secretos-almacen.py <prefijo_ssm> <nodo> <minio|kms> <parametro_ca>
"""
import grp
import os
import pwd
import sys

import boto3

prefijo, nodo, rol, param_ca = sys.argv[1:5]
ssm = boto3.client("ssm", region_name=os.environ.get("AWS_REGION", "us-east-2"))


def leer(nombre: str) -> str:
    ruta = nombre if nombre.startswith("/") else f"{prefijo}/{nombre}"
    return ssm.get_parameter(Name=ruta, WithDecryption=True)["Parameter"]["Value"]


def escribir(ruta: str, contenido: str, modo: int, usuario: str, grupo: str) -> None:
    os.makedirs(os.path.dirname(ruta), exist_ok=True)
    tmp = ruta + ".tmp"
    fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, modo)
    with os.fdopen(fd, "w") as f:
        f.write(contenido)
    os.chown(tmp, pwd.getpwnam(usuario).pw_uid, grp.getgrnam(grupo).gr_gid)
    os.chmod(tmp, modo)
    os.replace(tmp, ruta)
    print(f"escrito {ruta} ({oct(modo)} {usuario}:{grupo})")


ca = leer(param_ca)
escribir("/etc/logiandes/ca.crt", ca, 0o644, "root", "root")

if rol == "minio":
    u = "minio-user"
    escribir("/etc/minio/secretos.env",
             f"MINIO_ROOT_USER={leer('minio/root-usuario')}\nMINIO_ROOT_PASSWORD={leer('minio/root-clave')}\n",
             0o600, u, u)
    escribir("/etc/minio/certs/public.crt", leer(f"minio/tls/{nodo}/crt"), 0o644, u, u)
    escribir("/etc/minio/certs/private.key", leer(f"minio/tls/{nodo}/key"), 0o600, u, u)
    escribir("/etc/minio/certs/CAs/ca.crt", ca, 0o644, u, u)
    escribir("/etc/minio/kes/cliente.crt", leer("minio/kes-cliente/crt"), 0o644, u, u)
    escribir("/etc/minio/kes/cliente.key", leer("minio/kes-cliente/key"), 0o600, u, u)
else:
    escribir("/opt/vault/tls/vault.crt", leer("kms/tls/vault/crt"), 0o644, "vault", "vault")
    escribir("/opt/vault/tls/vault.key", leer("kms/tls/vault/key"), 0o600, "vault", "vault")
    escribir("/etc/kes/tls/servidor.crt", leer("kms/tls/kes/crt"), 0o644, "kes", "kes")
    escribir("/etc/kes/tls/servidor.key", leer("kms/tls/kes/key"), 0o600, "kes", "kes")
    escribir("/etc/kes/tls/ca.crt", ca, 0o644, "kes", "kes")
    escribir("/etc/kes/tls/minio-cliente.crt", leer("kms/minio-cliente-crt"), 0o644, "kes", "kes")
