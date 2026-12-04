<#
  Integración de los respaldos de la Tarea 3 con MinIO (Tarea 4, Paso 4):
    1. añade repo2 (bucket pg-backups vía el HAProxy s3 local, TLS verificado) a pgBackRest en los
       tres miembros, con la cuenta svc-pgbackrest (sin permiso de borrado) y una clave de cifrado
       propia del repo2; desactiva la expiración automática (expire-auto=n);
    2. la expiración corre aparte con svc-pgbackrest-expira (unidad systemd con credenciales 0600);
    3. stanza-create y respaldo completo en repo2; pgbackrest verify; el WAL se archiva en ambos repos;
    4. demuestra que la cuenta de respaldos NO puede borrar y que la de expiración sí;
    5. restauración de prueba en el nodo aislado con svc-restauracion (solo lectura) y consultas de
       control; evidencia de las dos capas de cifrado (pgBackRest + SSE-KMS de MinIO).
  Uso:  .\storage\scripts\migrar-pgbackrest.ps1
#>
param([string] $Cliente = "nodo-a-1")
. "$PSScriptRoot\..\..\data\scripts\comun.ps1"
$o = New-SshConfig
$EvAlm = Join-Path $Repo "storage\evidencias"
$log = Join-Path $EvAlm "08-pgbackrest-repo2.log"
"# pgBackRest con repo2 en MinIO - $(Get-Date -Format s)" | Out-File $log -Encoding utf8
$pa = $o.prefijo_ssm_almacen.value
function Ssm([string] $n) { aws ssm get-parameter --name "$pa/$n" --with-decryption --query Parameter.Value --output text }
function Paso([string] $Titulo, [string] $Nodo, [string] $Cmd) {
  $r = Invoke-Nodo $Nodo $Cmd -Silencioso
  $t = "`n## $Titulo  [$Nodo]`n$r"
  Write-Host $t; Add-Content -LiteralPath $log -Value $t -Encoding utf8
  return $r
}
function Copy-Secreto([string] $Nodo, [string] $Contenido, [string] $Destino, [string] $Permisos) {
  $tmp = Join-Path $Local ("tmp-" + [guid]::NewGuid().ToString("N"))
  [IO.File]::WriteAllText($tmp, $Contenido.Replace("`r`n", "`n"))
  try { Copy-ANodo $Nodo @($tmp) "/home/deploy/.tmp-secreto"; Invoke-Nodo $Nodo "sudo install $Permisos /home/deploy/.tmp-secreto $Destino; shred -u /home/deploy/.tmp-secreto" -Silencioso | Out-Null }
  finally { Remove-Item -Force $tmp }
}

$comunRepo2 = @"
[global]
repo2-type=s3
repo2-s3-endpoint=localhost
repo2-storage-port=9000
repo2-storage-ca-file=/etc/logiandes/ca.crt
repo2-s3-bucket=pg-backups
repo2-s3-region=us-east-1
repo2-s3-uri-style=path
repo2-s3-key-type=shared
repo2-path=/pgbackrest/pg-pedidos
repo2-cipher-type=aes-256-cbc
repo2-retention-full=2
repo2-retention-diff=7
repo2-bundle=y
repo2-block=y

"@
$cifrado2 = Ssm "pgbackrest/cifrado-repo2"
$miembros = @($o.datos_miembros.value.PSObject.Properties.Name)

# 1-2. configuración en los miembros: repo2 con la cuenta sin borrado + unidad de expiración aparte
$conf = $comunRepo2 + "repo2-s3-key=svc-pgbackrest`nrepo2-s3-key-secret=$(Ssm 'servicios/svc-pgbackrest')`nrepo2-cipher-pass=$cifrado2`n`n[global:backup]`nexpire-auto=n`n"
$expira = "PGBACKREST_REPO2_S3_KEY=svc-pgbackrest-expira`nPGBACKREST_REPO2_S3_KEY_SECRET=$(Ssm 'servicios/svc-pgbackrest-expira')`n"
foreach ($n in $miembros) {
  Copy-Secreto $n $conf "/etc/pgbackrest/conf.d/repo2.conf" "-o root -g postgres -m 0640"
  Copy-Secreto $n $expira "/etc/pgbackrest/expira.env" "-o root -g root -m 0600"
  Copy-ANodo $n @("$Repo\storage\systemd\logiandes-expira.service", "$Repo\storage\systemd\logiandes-expira.timer") "/home/deploy/"
  Invoke-Nodo $n "sudo install -m 0644 ~/logiandes-expira.service ~/logiandes-expira.timer /etc/systemd/system/; sudo systemctl daemon-reload; sudo systemctl enable --now logiandes-expira.timer" -Silencioso | Out-Null
}
$conf = $null; $expira = $null
Write-Marca $log "repo2 configurado en $($miembros -join ', ') (svc-pgbackrest sin borrado; expiración con svc-pgbackrest-expira)"

# 3. stanza, respaldo completo, verify y archivado en ambos repositorios
$lider = Get-Lider
Copy-ANodo $Cliente @("$Repo\data\sql\control-pedidos.sql") "/home/deploy/logiandes/"
Paso "Línea base de control antes del respaldo" $Cliente "psql 'host=127.0.0.1 port=5000 dbname=pedidos user=app sslmode=verify-full sslrootcert=/etc/logiandes/ca.crt' -X -At -c ""INSERT INTO pedidos (cliente_id, estado, total) SELECT 1 + (random()*499)::int, (ARRAY['registrado','en_ruta','entregado','cancelado'])[1 + floor(random()*4)::int], round((random()*500)::numeric, 2) FROM generate_series(1, 30000)"" -f ~/logiandes/control-pedidos.sql" | Out-Null
$control = (Invoke-Nodo $Cliente "psql 'host=127.0.0.1 port=5000 dbname=pedidos user=app sslmode=verify-full sslrootcert=/etc/logiandes/ca.crt' -X -At -F ' | ' -f ~/logiandes/control-pedidos.sql" -Silencioso).Trim()
$control | Out-File (Join-Path $EvAlm "08-control-antes.txt") -Encoding utf8
Paso "stanza-create y check en repo2 (primario $lider)" $lider "sudo -u postgres pgbackrest --stanza=logiandes stanza-create 2>&1 | grep -E 'INFO: stanza-create|completed|ERROR'; sudo -u postgres pgbackrest --stanza=logiandes check 2>&1 | grep -E 'check repo|archived|completed|ERROR'" | Out-Null
$tb = Get-Date
Paso "Respaldo completo en repo2" $lider "sudo -u postgres pgbackrest --stanza=logiandes --repo=2 --type=full backup 2>&1 | grep -E 'new backup label|backup size|completed|ERROR|WARN'" | Out-Null
Write-Marca $log ("respaldo completo en repo2 en {0:N1} s" -f ((Get-Date) - $tb).TotalSeconds)
Paso "pgbackrest verify en repo2 (sumas de comprobación de respaldos y WAL)" $lider "sudo -u postgres pgbackrest --stanza=logiandes --repo=2 verify --verbose 2>&1 | grep -vE '^\s*$' | tail -n 12" | Out-Null
Paso "pgbackrest info: ambos repositorios" $lider "sudo -u postgres pgbackrest --stanza=logiandes info" | Out-Null

# 4. borrado denegado para la cuenta de respaldos; permitido para la de expiración
Paso "Segundo respaldo completo en repo2 (para tener algo que expirar)" $lider "sudo -u postgres pgbackrest --stanza=logiandes --repo=2 --type=full backup 2>&1 | grep -E 'new backup label|completed|ERROR'" | Out-Null
Paso "expire con la cuenta de respaldos (svc-pgbackrest, sin s3:DeleteObject): debe fallar" $lider "sudo -u postgres pgbackrest --stanza=logiandes --repo=2 --repo2-retention-full=1 expire 2>&1 | grep -E 'INFO: repo2: expire|ERROR|AccessDenied|completed' | cut -c1-220" | Out-Null
Paso "expire con la unidad de expiración (svc-pgbackrest-expira): debe funcionar" $lider "sudo systemctl set-environment PGBACKREST_REPO2_RETENTION_FULL=1; sudo systemctl start logiandes-expira.service; sudo systemctl unset-environment PGBACKREST_REPO2_RETENTION_FULL; sudo journalctl -u logiandes-expira.service --no-pager -o cat -n 12 | grep -E 'expire|remove|completed|ERROR' | cut -c1-220; sudo -u postgres pgbackrest --stanza=logiandes --repo=2 info | grep -E 'full backup|status'" | Out-Null

# 5. dos capas de cifrado y restauración de prueba aislada
Paso "Capa 1 (MinIO SSE-KMS clave-respaldos) y capa 2 (pgBackRest aes-256-cbc): el objeto está cifrado aun para quien puede leerlo" $Cliente "k=`$(mc ls --recursive svc-auditoria/pg-backups/pgbackrest/ | awk '{print `$NF}' | grep backup.info | head -1); mc stat svc-auditoria/pg-backups/pgbackrest/`$k | grep -iE 'Name|Encrypt|X-Amz-Server-Side'; echo 'primeros bytes (texto cifrado por pgBackRest):'; mc cat svc-auditoria/pg-backups/pgbackrest/`$k | head -c 48 | od -An -c | head -3" | Out-Null

$confR = $comunRepo2 + "repo2-s3-key=svc-restauracion`nrepo2-s3-key-secret=$(Ssm 'servicios/svc-restauracion')`nrepo2-cipher-pass=$cifrado2`n"
Copy-Secreto "pg-restauracion" $confR "/etc/pgbackrest/conf.d/repo2.conf" "-o root -g postgres -m 0640"
$confR = $null; $cifrado2 = $null
Copy-ANodo "pg-restauracion" @("$PSScriptRoot\nodo\restaurar-repo2.sh", "$Repo\data\sql\control-pedidos.sql") "/tmp/"
$sal = Paso "Restauración de prueba desde repo2 en el nodo aislado (svc-restauracion, solo lectura)" "pg-restauracion" "sed -i 's/\r$//' /tmp/restaurar-repo2.sh; sudo bash /tmp/restaurar-repo2.sh 2>&1 | grep -vE '^\s*$' | tail -n 14"
$restaurado = (Invoke-Nodo "pg-restauracion" "cd /tmp && sudo -u postgres psql -d pedidos -At -F ' | ' -f /tmp/control-pedidos.sql" -Silencioso).Trim()
$restaurado | Out-File (Join-Path $EvAlm "08-control-restaurado.txt") -Encoding utf8
Write-Marca $log "Control antes del respaldo:  $($control -replace "`n", ' / ')"
Write-Marca $log "Control en la restauración: $($restaurado -replace "`n", ' / ')"
Write-Marca $log "¿Coinciden? $($control -eq $restaurado)"
Paso "La cuenta de restauración no puede escribir ni borrar en pg-backups" "pg-restauracion" "sudo -u postgres pgbackrest --stanza=logiandes --repo=2 --type=full backup 2>&1 | grep -E 'ERROR' | head -2 | cut -c1-200" | Out-Null
