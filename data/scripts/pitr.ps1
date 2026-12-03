<#
  Prueba de borrado accidental y restauración a un punto en el tiempo (Tarea 3, Paso 4):
    1. carga 50 000 pedidos y deja corriendo una carga ligera de fondo (actividad legítima);
    2. toma las consultas de control y registra el instante objetivo T (reloj de la base);
    3. ejecuta un DELETE sin la condición correcta (borra todos los pedidos en vez de los cancelados);
    4. fuerza el cambio de segmento WAL y espera a que esté archivado en el repositorio;
    5. restaura en el nodo AISLADO pg-restauracion hasta T con pgbackrest restore --type=time,
       midiendo el tiempo total, y compara las consultas de control.
  Uso:  .\pitr.ps1
#>
param([int] $Pedidos = 50000, [string] $Cliente = "nodo-a-1")
. "$PSScriptRoot\comun.ps1"
$o = New-SshConfig
$sello = Get-Date -Format "yyyyMMdd-HHmmss"
$dir = Join-Path $Evidencias "pitr-$sello"
New-Item -ItemType Directory -Force $dir | Out-Null
$ev = Join-Path $dir "eventos.log"
$psqlApp = "psql 'host=127.0.0.1 port=5000 dbname=pedidos user=app sslmode=verify-full sslrootcert=/etc/logiandes/ca.crt' -X -v ON_ERROR_STOP=1"
$lider = Get-Lider
Copy-ANodo $Cliente @("$Repo\data\sql\control-pedidos.sql") "/home/deploy/logiandes/"

# 1. Datos de negocio y carga de fondo
Invoke-Nodo $Cliente "$psqlApp -c `"TRUNCATE pedidos; INSERT INTO pedidos (cliente_id, estado, total) SELECT 1 + (random()*499)::int, (ARRAY['registrado','en_ruta','entregado','cancelado'])[1 + floor(random()*4)::int], round((random()*500)::numeric, 2) FROM generate_series(1, $Pedidos);`"" |
  Out-File (Join-Path $dir "carga.txt") -Encoding utf8
Invoke-Nodo $Cliente "cd ~/logiandes; rm -rf ~/corridas/pitr-$sello; setsid nohup python3 generador_carga.py --corrida pitr-$sello --duracion 150 --hilos 1 --pausa 0.05 --salida ~/corridas/pitr-$sello < /dev/null > /dev/null 2>&1 &" -Silencioso | Out-Null
Write-Marca $ev "Cargados $Pedidos pedidos en el primario $lider; carga de fondo activa"
Start-Sleep 20

# 2. Control y punto objetivo
$control = Invoke-Nodo $Cliente "$psqlApp -At -F ' | ' -f ~/logiandes/control-pedidos.sql" -Silencioso
$control | Out-File (Join-Path $dir "control-antes.txt") -Encoding utf8
$T = (Invoke-Nodo $Cliente "$psqlApp -Atc `"select to_char(clock_timestamp() at time zone 'UTC', 'YYYY-MM-DD HH24:MI:SS.US') || '+00'`"" -Silencioso).Trim()
Write-Marca $ev "Control antes del error: $($control -replace "`n", ' / ')"
Write-Marca $ev "Instante objetivo T = $T"
Start-Sleep 2

# 3. Error humano controlado: faltó "AND estado = 'cancelado'"
$borrado = Invoke-Nodo $Cliente "$psqlApp -At -c `"select 'inicio', to_char(clock_timestamp() at time zone 'UTC', 'HH24:MI:SS.US')`" -c `"DELETE FROM pedidos WHERE creado < now()`" -c `"select 'fin', to_char(clock_timestamp() at time zone 'UTC', 'HH24:MI:SS.US')`"" -Silencioso
Write-Marca $ev "Borrado accidental ejecutado: $($borrado -replace "`n", ' / ')"
$borrado | Out-File (Join-Path $dir "borrado.txt") -Encoding utf8
Start-Sleep 20

# 4. Asegurar que el WAL con el error (y lo anterior) esté en el repositorio
$archivo = Invoke-Nodo $lider "sudo -u postgres psql -Atc 'select pg_walfile_name(pg_switch_wal())'" -Silencioso
do {
  Start-Sleep 2
  $ult = Invoke-Nodo $lider "sudo -u postgres psql -Atc 'select last_archived_wal from pg_stat_archiver'" -Silencioso
} until ($ult.Trim() -ge $archivo.Trim())
Write-Marca $ev "WAL $($archivo.Trim()) archivado (último archivado: $($ult.Trim()))"
Invoke-Nodo $lider "sudo -u postgres pgbackrest --stanza=logiandes info" -Silencioso | Out-File (Join-Path $dir "pgbackrest-info.txt") -Encoding utf8
$posterior = Invoke-Nodo $Cliente "$psqlApp -At -c `"select count(*) from pedidos`" -c `"select count(*) from prueba_failover where corrida = 'pitr-$sello' and creado >= '$T'`"" -Silencioso
Write-Marca $ev "En producción tras el error: pedidos=$(($posterior -split "`n")[0]); escrituras legítimas posteriores a T=$(($posterior -split "`n")[1])"

# 5. Restauración aislada
Copy-ANodo "pg-restauracion" @("$PSScriptRoot\nodo\pitr-restaurar.sh", "$Repo\data\sql\control-pedidos.sql") "/tmp/"
Write-Marca $ev "Inicio de la restauración en pg-restauracion"
$sal = Invoke-Nodo "pg-restauracion" "sed -i 's/\r$//' /tmp/pitr-restaurar.sh; sudo bash /tmp/pitr-restaurar.sh '$T' 2>&1" -Silencioso
$sal | Out-File (Join-Path $dir "restauracion.log") -Encoding utf8
$ti = [double]([regex]::Match($sal, "T_INICIO=([\d.]+)").Groups[1].Value)
$tc = [double]([regex]::Match($sal, "T_COPIA=([\d.]+)").Groups[1].Value)
$tf = [double]([regex]::Match($sal, "T_FIN=([\d.]+)").Groups[1].Value)
Write-Marca $ev ("Restauración terminada: copia {0:F1} s + recuperación {1:F1} s = {2:F1} s" -f ($tc - $ti), ($tf - $tc), ($tf - $ti))

$restaurado = Invoke-Nodo "pg-restauracion" "cd /tmp && sudo -u postgres psql -d pedidos -At -F ' | ' -f /tmp/control-pedidos.sql" -Silencioso
$restaurado | Out-File (Join-Path $dir "control-restaurado.txt") -Encoding utf8
$extra = Invoke-Nodo "pg-restauracion" "cd /tmp && sudo -u postgres psql -d pedidos -At -c `"select count(*), max(creado) at time zone 'UTC' from prueba_failover where corrida = 'pitr-$sello'`" -c `"select count(*) from prueba_failover where corrida = 'pitr-$sello' and creado >= '$T'`"" -Silencioso
$coincide = ($control.Trim() -eq $restaurado.Trim())
Write-Marca $ev "Control en la base restaurada: $($restaurado -replace "`n", ' / ')"
Write-Marca $ev "¿Coincide con el estado previo al error? $coincide"
Write-Marca $ev "Carga de fondo en la restaurada (filas, última hora UTC): $($extra -replace "`n", ' / ')"
@{ objetivo = $T; lider = $lider; pedidos = $Pedidos; t_inicio = $ti; t_copia = $tc; t_fin = $tf
   segundos_copia = [math]::Round($tc - $ti, 2); segundos_recuperacion = [math]::Round($tf - $tc, 2)
   segundos_total = [math]::Round($tf - $ti, 2); control_coincide = $coincide
   tamano_bytes = [int64]([regex]::Match($sal, "TAMANO_DATOS=(\d+)").Groups[1].Value)
   borrado = "$borrado"; posterior_produccion = "$posterior"; carga_fondo_restaurada = "$extra" } |
  ConvertTo-Json | Out-File (Join-Path $dir "resumen.json") -Encoding utf8
Copy-DesdeNodo $Cliente "~/corridas/pitr-$sello/*" (Join-Path $dir "carga-fondo")
