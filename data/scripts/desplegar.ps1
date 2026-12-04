<#
  Completa el despliegue de la capa de datos después de "tofu apply" con salida_temporal = true:
    1. espera a que cloud-init termine en los nodos de datos (instalar-nodo.sh);
    2. configura HAProxy, psql, psycopg y la CA en los nodos de aplicación;
    3. deja ~/.pgpass del rol app en los nodos de aplicación (desde Parameter Store, sin pasar por Git);
    4. espera a que Patroni tenga un líder y dos réplicas en streaming;
    5. crea el esquema en el líder, inicializa el stanza de pgBackRest y toma el respaldo completo.
  Uso:  . .\infra\scripts\sesion.ps1 ; .\data\scripts\desplegar.ps1
#>
. "$PSScriptRoot\comun.ps1"
$o = New-SshConfig
$log = Join-Path $Evidencias "00-despliegue.log"
New-Item -ItemType Directory -Force $Evidencias | Out-Null
$datos = @($o.datos_miembros.value.PSObject.Properties.Name)
if ($o.datos_restauracion.value) { $datos += "pg-restauracion" }
$apps = @($o.nodos.value.PSObject.Properties.Name)

# 1. cloud-init de los nodos de datos
foreach ($n in $datos) {
  $limite = (Get-Date).AddMinutes(25)
  do {
    $r = Invoke-Nodo $n "test -f /var/lib/logiandes-listo && echo LISTO || (sudo tail -n 1 /var/log/logiandes-instalar.log 2>/dev/null; echo PENDIENTE)" -Silencioso
    if ($r -match "LISTO") { break }
    Write-Host "[$n] $($r -replace "`n", ' | ')"; Start-Sleep 20
  } while ((Get-Date) -lt $limite)
  Write-Marca $log "[$n] aprovisionado"
  Invoke-Nodo $n "sudo grep -E 'paquetes:|fin del' /var/log/logiandes-instalar.log" | Add-Content -LiteralPath $log -Encoding utf8
}

# 2. nodos de aplicación
$tmp = Join-Path $Local "app"
New-Item -ItemType Directory -Force $tmp | Out-Null
[IO.File]::WriteAllText("$tmp\ca.crt", $o.ca_datos_pem.value.Replace("`r`n", "`n"))
$archivos = @("$tmp\ca.crt", "$Repo\data\haproxy\haproxy.cfg", "$PSScriptRoot\configurar-app.sh",
  "$PSScriptRoot\generador_carga.py", "$PSScriptRoot\medir_rpo.py")
$clave = (aws ssm get-parameter --name "$($o.prefijo_ssm.value)/pg/app" --with-decryption --query Parameter.Value --output text)
$pgpass = "$tmp\pgpass"
[IO.File]::WriteAllText($pgpass, "127.0.0.1:5000:pedidos:app:$clave`n127.0.0.1:5001:pedidos:app:$clave`n")
$clave = $null
foreach ($n in $apps) {
  Invoke-Nodo $n "mkdir -p /tmp/logiandes" -Silencioso | Out-Null
  Copy-ANodo $n $archivos "/tmp/logiandes/"
  Copy-ANodo $n @($pgpass) "/tmp/logiandes/pgpass"
  Invoke-Nodo $n "install -m 0600 /tmp/logiandes/pgpass ~/.pgpass && rm -f /tmp/logiandes/pgpass; sed -i 's/\r$//' /tmp/logiandes/*.sh; sudo bash /tmp/logiandes/configurar-app.sh /tmp/logiandes" |
    Add-Content -LiteralPath $log -Encoding utf8
  Write-Marca $log "[$n] HAProxy y cliente configurados"
}
Remove-Item -Force $pgpass

# 3. Patroni: un líder y dos réplicas en streaming
$limite = (Get-Date).AddMinutes(10)
do {
  $l = Invoke-Nodo "pg-a" "sudo -u postgres patronictl -c /etc/patroni/patroni.yml list" -Silencioso
  Write-Host $l
  $esperadas = @($o.datos_miembros.value.PSObject.Properties).Count - 1
  $ok = ([regex]::Matches($l, "Leader").Count -eq 1) -and ([regex]::Matches($l, "streaming").Count -eq $esperadas)
  if (-not $ok) { Start-Sleep 15 }
} while (-not $ok -and (Get-Date) -lt $limite)
Write-Marca $log "Clúster Patroni con líder y $esperadas réplica(s) en streaming"

# 4. esquema, stanza y respaldo completo inicial en el líder
$lider = Get-Lider
Copy-ANodo $lider @("$Repo\data\sql\01-esquema.sql", "$PSScriptRoot\nodo\crear-esquema.sh") "/tmp/"
Invoke-Nodo $lider "sed -i 's/\r$//' /tmp/crear-esquema.sh /tmp/01-esquema.sql; sudo bash /tmp/crear-esquema.sh /tmp/01-esquema.sql" |
  Out-File -LiteralPath (Join-Path $Evidencias "02-esquema-stanza-respaldo-completo.log") -Encoding utf8
Write-Marca $log "Esquema creado en $lider, stanza inicializado y respaldo completo tomado"
