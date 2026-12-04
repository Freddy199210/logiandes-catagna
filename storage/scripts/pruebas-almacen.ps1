<#
  Evidencias del almacenamiento (Tarea 4, Pasos 1 y 2):
    - modo distribuido (mc admin info), paridad EC:2, versiones;
    - TLS en todas las comunicaciones: S3 (9000), KES (7373, mTLS) y Vault (8200, solo local);
      intentos sin TLS o sin certificado cliente rechazados;
    - versionado, cuotas y cifrado por defecto de cada bucket;
    - matriz de accesos por cuenta de servicio comparada con la esperada.
  Uso:  .\storage\scripts\pruebas-almacen.ps1
#>
param([string] $Cliente = "nodo-a-1")
. "$PSScriptRoot\..\..\data\scripts\comun.ps1"
$o = New-SshConfig
$EvAlm = Join-Path $Repo "storage\evidencias"
$log = Join-Path $EvAlm "03-distribuido-tls.log"
"# Modo distribuido y TLS - $(Get-Date -Format s)" | Out-File $log -Encoding utf8

function Paso([string] $Titulo, [string] $Nodo, [string] $Cmd) {
  $r = Invoke-Nodo $Nodo $Cmd -Silencioso
  $t = "`n## $Titulo  [$Nodo]`n$r"
  Write-Host $t; Add-Content -LiteralPath $log -Value $t -Encoding utf8
}

Paso "Clúster distribuido: 4 nodos, 4 unidades, paridad" "minio1" 'sudo mc-admin "mc admin info local; mc admin info local --json | jq -c .info.backend"'
Paso "Certificado TLS presentado por MinIO (cadena verificada contra la CA)" "minio2" "echo | openssl s_client -connect minio1.datos.logiandes.local:9000 -servername minio1.datos.logiandes.local -CAfile /etc/logiandes/ca.crt 2>/dev/null | grep -E 'subject=|issuer=|Protocol|Cipher is|Verify return code'; echo | openssl s_client -connect minio1.datos.logiandes.local:9000 2>/dev/null | openssl x509 -noout -ext subjectAltName"
Paso "Petición en claro (HTTP) al puerto 9000: rechazada" "minio2" "curl -sS -m 5 http://minio1.datos.logiandes.local:9000/minio/health/live -o /dev/null -w 'http_code=%{http_code}\n' 2>&1 || true"
Paso "KES sin certificado cliente: rechazado; con el certificado de MinIO: aceptado" "minio2" "curl -sS -m 5 --cacert /etc/logiandes/ca.crt https://kms.datos.logiandes.local:7373/v1/status 2>&1 | head -2; echo ---; sudo curl -sS -m 5 --cacert /etc/logiandes/ca.crt --cert /etc/minio/kes/cliente.crt --key /etc/minio/kes/cliente.key https://kms.datos.logiandes.local:7373/v1/status | jq -c '{version, uptime: .uptime, keystore_latency: .keystore.latency}'"
Paso "Vault: TLS solo en 127.0.0.1:8200; inaccesible desde la red" "kms" "sudo ss -ltnp | grep -E ':8200|:8201|:7373'; export VAULT_ADDR=https://127.0.0.1:8200 VAULT_CACERT=/etc/logiandes/ca.crt; vault status | grep -E 'Sealed|Storage|Version|HA'"
Paso "Vault desde un nodo MinIO (sin regla en sg-kms): sin conexión" "minio1" "timeout 5 bash -c 'echo > /dev/tcp/10.0.21.40/8200' && echo ABIERTO || echo 'sin conexión (filtrado)'"
Paso "Buckets: versionado, cuotas, cifrado por defecto y ciclo de vida" "minio1" 'sudo mc-admin "for b in pg-backups documentos evidencias; do echo -- \$b; mc version info local/\$b; mc quota info local/\$b; mc encrypt info local/\$b; done; mc ilm rule ls local/pg-backups"'

# Matriz de accesos
Copy-ANodo $Cliente @("$PSScriptRoot\nodo\matriz-acceso.sh") "/home/deploy/s3cli/"
$tsv = Invoke-Nodo $Cliente "sed -i 's/\r$//' ~/s3cli/matriz-acceso.sh; bash ~/s3cli/matriz-acceso.sh" -Silencioso
$propio = @{ "svc-pedidos" = "documentos"; "svc-evidencias" = "evidencias"; "svc-pgbackrest" = "pg-backups" }
$filas = foreach ($l in ($tsv -split "`n" | Where-Object { $_ -match "`t" })) {
  $c, $b, $op, $res, $det = $l -split "`t"
  $esperado = if ($c -eq "svc-auditoria") { if ($op -in "listar", "leer") { "PERMITIDO" } else { "DENEGADO" } }
              elseif ($propio[$c] -eq $b) { if ($op -eq "borrar") { "DENEGADO" } else { "PERMITIDO" } }
              else { "DENEGADO" }
  [pscustomobject]@{ cuenta = $c; bucket = $b; operacion = $op; resultado = $res; esperado = $esperado; ok = ($res -eq $esperado); detalle = $det }
}
$filas | Export-Csv (Join-Path $EvAlm "04-matriz-acceso.csv") -NoTypeInformation -Encoding UTF8
$filas | Format-Table cuenta, bucket, operacion, resultado, esperado, ok -AutoSize | Out-String -Width 200 |
  Out-File (Join-Path $EvAlm "04-matriz-acceso.txt") -Encoding utf8
"Pruebas: $($filas.Count); coinciden con lo esperado: $(@($filas | Where-Object ok).Count)" | Tee-Object -FilePath (Join-Path $EvAlm "04-matriz-acceso.txt") -Append
