#!/bin/bash
# Prueba cada cuenta de servicio contra cada bucket (listar, escribir, leer, borrar) desde un nodo
# de aplicación, a través del HAProxy local (TLS verificado contra la CA). Salida: una línea TSV por
# prueba: cuenta, bucket, operación, PERMITIDO|DENEGADO, detalle.
#   ./matriz-acceso.sh   (como deploy; usa los alias de mc creados por configurar-cliente-s3.sh)
set -u
CUENTAS="svc-pedidos svc-evidencias svc-auditoria svc-pgbackrest"
BUCKETS="documentos evidencias pg-backups"
echo "prueba de acceso $(date -u +%FT%TZ)" > /tmp/prueba-acceso.txt
# objeto semilla en cada bucket (lo escribe la cuenta dueña) para las pruebas de lectura y borrado
mc cp -q /tmp/prueba-acceso.txt svc-pedidos/documentos/pruebas/semilla.txt >/dev/null 2>&1
mc cp -q /tmp/prueba-acceso.txt svc-evidencias/evidencias/pruebas/semilla.txt >/dev/null 2>&1
mc cp -q /tmp/prueba-acceso.txt svc-pgbackrest/pg-backups/pruebas/semilla.txt >/dev/null 2>&1

resultado() { if [ "$1" -eq 0 ]; then echo "PERMITIDO"; else echo "DENEGADO"; fi; }
for c in $CUENTAS; do
  for b in $BUCKETS; do
    out=$(mc ls "$c/$b/pruebas/" 2>&1); r=$?
    printf '%s\t%s\tlistar\t%s\t%s\n' "$c" "$b" "$(resultado $r)" "$(echo "$out" | tail -1 | cut -c1-90)"
    out=$(mc cp -q /tmp/prueba-acceso.txt "$c/$b/pruebas/de-$c.txt" 2>&1); r=$?
    printf '%s\t%s\tescribir\t%s\t%s\n' "$c" "$b" "$(resultado $r)" "$(echo "$out" | tail -1 | cut -c1-90)"
    out=$(mc cat "$c/$b/pruebas/semilla.txt" 2>&1); r=$?
    printf '%s\t%s\tleer\t%s\t%s\n' "$c" "$b" "$(resultado $r)" "$(echo "$out" | tail -1 | cut -c1-90)"
    out=$(mc rm "$c/$b/pruebas/semilla.txt" 2>&1); r=$?
    printf '%s\t%s\tborrar\t%s\t%s\n' "$c" "$b" "$(resultado $r)" "$(echo "$out" | tail -1 | cut -c1-90)"
    # si el borrado se permitió, se repone la semilla para las cuentas siguientes
    [ $r -eq 0 ] && mc cp -q /tmp/prueba-acceso.txt "$c/$b/pruebas/semilla.txt" >/dev/null 2>&1
  done
done
