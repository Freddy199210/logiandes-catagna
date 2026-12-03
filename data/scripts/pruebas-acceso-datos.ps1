<#
  Pruebas del acceso seguro a la capa de datos (Tarea 3, Paso 1) y del aislamiento de la red.
  Guarda la salida en data/evidencias/03-acceso-seguro.log.
  Uso:  .\pruebas-acceso-datos.ps1
#>
param([string] $Cliente = "nodo-a-1")
. "$PSScriptRoot\comun.ps1"
$o = New-SshConfig
$log = Join-Path $Evidencias "03-acceso-seguro.log"
"# Pruebas de acceso a la capa de datos - $(Get-Date -Format s)" | Out-File -LiteralPath $log -Encoding utf8
$lider = Get-Lider
$ipLider = $o.datos_miembros.value.$lider.ip_privada
$ca = "sslrootcert=/etc/logiandes/ca.crt"

function Prueba([string] $Titulo, [string] $Nodo, [string] $Cmd) {
  $r = Invoke-Nodo $Nodo "$Cmd 2>&1; echo `"[codigo `$?]`"" -Silencioso
  $t = "`n## $Titulo`n[$Nodo] `$ $Cmd`n$r"
  Write-Host $t
  Add-Content -LiteralPath $log -Value $t -Encoding utf8
}

Prueba "Lectura-escritura por HAProxy (127.0.0.1:5000) con TLS verify-full y SCRAM" $Cliente `
  "psql 'host=127.0.0.1 port=5000 dbname=pedidos user=app sslmode=verify-full $ca' -Atc `"select inet_server_addr(), pg_is_in_recovery(), system_user, (select version||' '||cipher from pg_stat_ssl where pid = pg_backend_pid())`""
Prueba "Solo lectura por HAProxy (127.0.0.1:5001): debe llegar a una réplica" $Cliente `
  "for i in 1 2; do psql 'host=127.0.0.1 port=5001 dbname=pedidos user=app sslmode=verify-full $ca' -Atc 'select inet_server_addr(), pg_is_in_recovery()'; done"
Prueba "Escritura en el punto de solo lectura: debe fallar" $Cliente `
  "psql 'host=127.0.0.1 port=5001 dbname=pedidos user=app sslmode=verify-full $ca' -c `"insert into prueba_failover(id, corrida) values (-1, 'x')`""
Prueba "Conexión SIN TLS (sslmode=disable): debe rechazarse por pg_hba" $Cliente `
  "psql 'host=127.0.0.1 port=5000 dbname=pedidos user=app sslmode=disable' -c 'select 1'"
Prueba "Superusuario postgres desde la red de aplicación: sin entrada en pg_hba" $Cliente `
  "PGPASSWORD=cualquiera psql 'host=$ipLider port=5432 dbname=postgres user=postgres sslmode=require' -c 'select 1'"
Prueba "Rol app hacia otra base (postgres): sin entrada en pg_hba" $Cliente `
  "psql 'host=127.0.0.1 port=5000 dbname=postgres user=app sslmode=verify-full $ca' -c 'select 1'"
Prueba "Contraseña incorrecta: SCRAM la rechaza" $Cliente `
  "PGPASSFILE=/dev/null PGPASSWORD=incorrecta psql 'host=127.0.0.1 port=5000 dbname=pedidos user=app sslmode=verify-full $ca' -c 'select 1'"
Prueba "Desde el bastión (fuera de la red de aplicación) al 5432: bloqueado por grupos de seguridad" "bastion" `
  "timeout 5 bash -c 'echo > /dev/tcp/$ipLider/5432' && echo ABIERTO || echo 'sin conexión (filtrado)'"
Prueba "Reglas pg_hba efectivas en el primario $lider" $lider `
  "sudo -u postgres psql -Atc `"select line_number, type, database, user_name, address, netmask, auth_method from pg_hba_file_rules order by line_number`""
Prueba "Parámetros de TLS y autenticación en el primario" $lider `
  "sudo -u postgres psql -Atc `"select name, setting from pg_settings where name in ('ssl','ssl_min_protocol_version','password_encryption','listen_addresses')`""
Prueba "Sin salida a Internet desde la subred de datos (tras retirar la salida temporal)" $lider `
  "curl -sS -m 5 -o /dev/null https://apt.postgresql.org && echo CON-INTERNET || echo 'sin salida a Internet'"
Prueba "S3 sí es accesible por el endpoint de la VPC (pgbackrest check)" $lider `
  "sudo -u postgres pgbackrest --stanza=logiandes check"

$t = aws ec2 describe-security-groups --filters "Name=group-name,Values=logiandes-dev-sg-datos" `
  --query "SecurityGroups[0].IpPermissions[].{puerto:FromPort,hasta:ToPort,cidr:IpRanges[].CidrIp,sg:UserIdGroupPairs[].GroupId}" --output table
Add-Content -LiteralPath $log -Value "`n## Reglas de entrada de sg-datos (AWS)`n$($t -join "`n")" -Encoding utf8
$rt = aws ec2 describe-route-tables --filters "Name=tag:Name,Values=logiandes-dev-rt-datos" `
  --query "RouteTables[0].Routes[].{destino:DestinationCidrBlock,prefijos:DestinationPrefixListId,via:GatewayId}" --output table
Add-Content -LiteralPath $log -Value "`n## Rutas de la subred de datos (AWS)`n$($rt -join "`n")" -Encoding utf8
Write-Host "Evidencia: $log"
